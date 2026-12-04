import {
  BadRequestException,
  GoneException,
  Injectable,
  Logger,
} from '@nestjs/common';
import { UserSessionRevokedReason } from '@prisma/client';
import * as bcrypt from 'bcryptjs';
import * as crypto from 'crypto';
import * as jwt from 'jsonwebtoken';
import { UAParser } from 'ua-parser-js';
import { deriveKey } from '../common/crypto/secret-box';
import { formatEmailTime } from '../common/utils/email-time.util';
import { errorMessage } from '../common/utils/error.util';
import { config } from '../config';
import { APP_ENV } from '../config/env';
import { EmailService } from '../email/email.service';
import { PrismaService } from '../prisma/prisma.service';
import { SupabaseService } from '../supabase/supabase.service';
import { UserSessionService } from './session/user-session.service';

const LINK_TTL_SECONDS = 30 * 60;
const AUDIENCE = `password-reset:${APP_ENV}`;

/**
 * Password reset by an emailed link of our own.
 *
 * The link's token names the account and a fingerprint of its present password
 * hash, so it works once: using it, or changing the password any other way,
 * makes it stop matching. Nothing is stored, and Supabase accepts none of it.
 */
@Injectable()
export class PasswordResetService {
  private readonly logger = new Logger(PasswordResetService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly supabase: SupabaseService,
    private readonly sessions: UserSessionService,
    private readonly email: EmailService,
  ) {}

  /** Always sent to the sign-in address, whichever of the account's was typed. */
  async request(typed: string): Promise<{ exists: boolean; sent: boolean }> {
    const address = { equals: typed.trim(), mode: 'insensitive' as const };
    const user = await this.prisma.user.findFirst({
      where: { OR: [{ email: address }, { collegeEmail: address }] },
      select: { id: true, email: true, displayName: true },
    });
    if (!user) return { exists: false, sent: false };

    try {
      const hash = await this.passwordHash(user.id);
      if (hash === null) return { exists: true, sent: false };
      const token = jwt.sign({ pw: this.fingerprint(hash) }, this.key(), {
        algorithm: 'HS256',
        audience: AUDIENCE,
        subject: user.id,
        expiresIn: LINK_TTL_SECONDS,
      });
      // In the fragment, which browsers never send to a server.
      await this.email.sendResetPasswordEmail(
        user.email,
        user.displayName || 'User',
        `${config.auth.redirects.resetPasswordUrl}#token=${token}`,
      );
      return { exists: true, sent: true };
    } catch (err) {
      this.logger.warn(`password_reset.send_failed ${errorMessage(err)}`);
      return { exists: true, sent: false };
    }
  }

  /** Sets the password, signs the account out everywhere and tells its owner. */
  async reset(
    token: string,
    password: string,
    from: { userAgent?: string; ip: string; timezone?: string },
  ): Promise<{ success: true }> {
    if (password.length < 8) {
      throw new BadRequestException(
        'New password must be at least 8 characters.',
      );
    }
    const link = this.read(token);
    const hash = link && (await this.passwordHash(link.userId));
    if (!link || hash === null || this.fingerprint(hash) !== link.pw) {
      throw new GoneException('This reset link is invalid or has expired.');
    }
    if (hash && (await bcrypt.compare(password, hash))) {
      throw new BadRequestException({
        code: 'same_password',
        message: 'Choose a different password than your old one.',
      });
    }

    const { error } = await this.supabase.client.auth.admin.updateUserById(
      link.userId,
      { password },
    );
    if (error) throw new BadRequestException(error.message);

    await this.sessions.revokeAllForUser(
      link.userId,
      UserSessionRevokedReason.PASSWORD_CHANGED,
    );
    await this.notify(link.userId, from).catch((err: unknown) =>
      this.logger.warn(`password_reset.notice_failed ${errorMessage(err)}`),
    );
    return { success: true };
  }

  private async notify(
    userId: string,
    from: { userAgent?: string; ip: string; timezone?: string },
  ): Promise<void> {
    const user = await this.prisma.user.findUniqueOrThrow({
      where: { id: userId },
      select: { email: true, displayName: true },
    });
    const { browser, os } = new UAParser(from.userAgent || '').getResult();
    await this.email.sendPasswordChangedEmail(
      user.email,
      user.displayName || 'User',
      formatEmailTime(new Date(), from.timezone),
      `${browser.name || 'Unknown Browser'} on ${os.name || 'Unknown OS'}`,
      from.ip,
    );
  }

  private read(token: string): { userId: string; pw: string } | null {
    try {
      const payload = jwt.verify(token, this.key(), {
        algorithms: ['HS256'],
        audience: AUDIENCE,
      });
      if (typeof payload === 'string') return null;
      const pw: unknown = payload.pw;
      return payload.sub && typeof pw === 'string'
        ? { userId: payload.sub, pw }
        : null;
    } catch {
      return null;
    }
  }

  /** Supabase's hash for the account; null when it has no sign-in there. */
  private async passwordHash(userId: string): Promise<string | null> {
    const rows = await this.prisma.$queryRaw<{ hash: string | null }[]>`
      SELECT encrypted_password AS hash FROM auth.users
      WHERE id = ${userId}::uuid`;
    return rows[0] ? (rows[0].hash ?? '') : null;
  }

  private fingerprint(hash: string | null): string {
    return crypto
      .createHmac('sha256', this.key())
      .update(hash ?? '')
      .digest('base64url');
  }

  private key(): Buffer {
    return deriveKey('meetifyy-password-reset', 'password-reset-link-v1');
  }
}
