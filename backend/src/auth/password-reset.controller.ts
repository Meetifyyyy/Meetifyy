import {
  Body,
  Controller,
  HttpCode,
  HttpStatus,
  Post,
  Req,
  UseGuards,
} from '@nestjs/common';
import type { Request } from 'express';
import { AuthRateLimitGuard } from '../common/guards/auth-ratelimit.guard';
import { RateLimitPolicyGuard } from '../common/rate-limit/rate-limit-policy.guard';
import { RateLimit } from '../common/rate-limit/rate-limit.decorator';
import { clientIp } from '../common/rate-limit/client-ip.util';
import { RequestPasswordResetDto, ResetPasswordDto } from './dto/auth.dto';
import { PasswordResetService } from './password-reset.service';

@Controller('api/auth')
export class PasswordResetController {
  constructor(private readonly passwordReset: PasswordResetService) {}

  /**
   * Emails a reset link, and says whether an account was there to send it to:
   * a deliberate disclosure, limited per address and per IP.
   */
  @Post('request-password-reset')
  @UseGuards(AuthRateLimitGuard, RateLimitPolicyGuard)
  @RateLimit('auth.passwordreset.account')
  request(@Body() body: RequestPasswordResetDto) {
    return this.passwordReset.request(body.email);
  }

  /** The link's token is the credential. */
  @Post('password-reset')
  @HttpCode(HttpStatus.OK)
  @UseGuards(RateLimitPolicyGuard)
  @RateLimit('auth.passwordreset.finalize.ip')
  reset(@Body() body: ResetPasswordDto, @Req() req: Request) {
    return this.passwordReset.reset(body.token, body.password, {
      userAgent: req.headers['user-agent'],
      ip: clientIp(req) || 'Unknown',
      timezone: body.timezone,
    });
  }
}
