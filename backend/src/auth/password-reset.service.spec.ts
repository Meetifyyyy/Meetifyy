jest.mock('../email/email.service');
jest.mock('../common/utils/sanitize-html.util', () => ({
  sanitizeUserHtml: jest.fn((str: string) => str),
  sanitizePlainText: jest.fn((str: string) => str),
  htmlToPlainText: jest.fn((str: string) => str),
}));

import { BadRequestException, GoneException } from '@nestjs/common';
import * as bcrypt from 'bcryptjs';
import { stub } from '../common/testing/stub';
import type { EmailService } from '../email/email.service';
import type { PrismaService } from '../prisma/prisma.service';
import type {
  SharedAuthClient,
  SupabaseService,
} from '../supabase/supabase.service';
import { PasswordResetService } from './password-reset.service';
import type { UserSessionService } from './session/user-session.service';

describe('PasswordResetService', () => {
  const user = { id: 'u1', email: 'ada@b.edu', displayName: 'Ada' };
  const from = { ip: '203.0.113.5', userAgent: 'Chrome/126' };
  let hash: string;
  let found: typeof user | null;
  const sendReset = jest.fn<Promise<void>, [string, string, string]>();
  const sendChanged = jest.fn<Promise<void>, [string]>();
  const revokeAllForUser = jest.fn<Promise<number>, [string]>();
  const updateUserById = jest.fn<
    Promise<unknown>,
    [string, { password: string }]
  >();
  let service: PasswordResetService;

  beforeEach(() => {
    jest.resetAllMocks();
    found = user;
    hash = bcrypt.hashSync('old-password', 4);
    sendReset.mockResolvedValue(undefined);
    sendChanged.mockResolvedValue(undefined);
    revokeAllForUser.mockResolvedValue(3);
    updateUserById.mockImplementation((_id, { password }) => {
      hash = bcrypt.hashSync(password, 4);
      return Promise.resolve({ error: null });
    });
    service = new PasswordResetService(
      stub<PrismaService>({
        $queryRaw: () => Promise.resolve([{ hash }]),
        user: {
          findFirst: () => Promise.resolve(found),
          findUniqueOrThrow: () => Promise.resolve(user),
        },
      }),
      stub<SupabaseService>({
        client: {
          auth: { admin: { updateUserById } },
        } as unknown as SharedAuthClient,
      }),
      stub<UserSessionService>({ revokeAllForUser }),
      stub<EmailService>({
        sendResetPasswordEmail: sendReset,
        sendPasswordChangedEmail: sendChanged,
      }),
    );
  });

  const link = async () => {
    await service.request('ada@b.edu');
    return sendReset.mock.calls[0][2].split('#token=')[1];
  };

  it('sends nothing when no account exists, and says so', async () => {
    found = null;
    expect(await service.request('x@y.z')).toEqual({
      exists: false,
      sent: false,
    });
    expect(sendReset).not.toHaveBeenCalled();
  });

  it('reports a failed email without claiming the account is missing', async () => {
    sendReset.mockRejectedValue(new Error('queue down'));
    expect(await service.request('ada@b.edu')).toEqual({
      exists: true,
      sent: false,
    });
  });

  it('sets the password, signs out everywhere and emails the owner', async () => {
    const token = await link();
    await service.reset(token, 'new-password', from);
    expect(updateUserById).toHaveBeenCalledWith('u1', {
      password: 'new-password',
    });
    expect(revokeAllForUser).toHaveBeenCalledWith('u1', 'PASSWORD_CHANGED');
    expect(sendChanged.mock.calls[0][0]).toBe('ada@b.edu');
  });

  it('works once', async () => {
    const token = await link();
    await service.reset(token, 'new-password', from);
    await expect(
      service.reset(token, 'another-password', from),
    ).rejects.toBeInstanceOf(GoneException);
  });

  it('expires', async () => {
    const token = await link();
    jest.useFakeTimers({ now: Date.now() + 31 * 60_000 });
    try {
      await expect(
        service.reset(token, 'new-password', from),
      ).rejects.toBeInstanceOf(GoneException);
    } finally {
      jest.useRealTimers();
    }
  });

  it('refuses a made-up token and the old password', async () => {
    await expect(
      service.reset('x.y.z', 'new-password', from),
    ).rejects.toBeInstanceOf(GoneException);
    await expect(
      service.reset(await link(), 'old-password', from),
    ).rejects.toBeInstanceOf(BadRequestException);
    expect(updateUserById).not.toHaveBeenCalled();
  });
});
