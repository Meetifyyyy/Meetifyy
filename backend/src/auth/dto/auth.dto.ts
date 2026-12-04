import {
  IsString,
  IsNotEmpty,
  IsEmail,
  IsEnum,
  IsOptional,
  Length,
  MaxLength,
  IsIn,
} from 'class-validator';
import { Gender } from '@prisma/client';

export class CheckUsernameDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(30)
  username!: string;
}

export class CheckEmailDto {
  /**
   * Validated as a bounded string, not with `@IsEmail`.
   *
   * This endpoint's job is to answer "can I register this address?", and
   * "that is not an address" is one of the answers. With `@IsEmail` here the
   * pipe rejected malformed input with a 400 before the service ever ran, the
   * client could not tell that apart from the network being down, and it
   * therefore told the user their email could not be verified but they could
   * continue anyway. `checkEmailAvailability` now does the format check itself
   * and replies 200 with `code: 'invalid_email'`.
   *
   * The length bound stays: it is what stops an unbounded string reaching the
   * normaliser and the domain lookup.
   */
  @IsString()
  @IsNotEmpty({ message: 'Email address is required' })
  @MaxLength(254, { message: 'Email address is too long' })
  email!: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  collegeId?: string;
}

/**
 * "Is there an account for this email?", asked by the forgot-password screen so
 * it can say "No account found" instead of claiming an email was sent.
 */
export class AccountExistsDto {
  @IsEmail({}, { message: 'Please provide a valid email address' })
  @IsNotEmpty({ message: 'Email address is required' })
  email!: string;
}

/**
 * The current password, submitted by an already-authenticated caller so the
 * change-password screen can prove they know it.
 *
 * No `@Length` bound beyond the upper one: this is a password being CHECKED,
 * not chosen, and rejecting a short one here would answer "that is not your
 * password" a step earlier than the actual verification does, from a rule
 * rather than from the credential.
 */
export class VerifyPasswordDto {
  @IsString()
  @IsNotEmpty({ message: 'Password is required' })
  @MaxLength(200, { message: 'Password is too long' })
  password!: string;
}

/**
 * The forgot-password screen's single request: look the address up and, if it
 * is real, send the link. Replaces a client-side pair where only the lookup
 * half ever reached this backend.
 */
export class RequestPasswordResetDto {
  @IsEmail({}, { message: 'Please provide a valid email address' })
  @IsNotEmpty({ message: 'Email address is required' })
  @MaxLength(254, { message: 'Email address is too long' })
  email!: string;
}

/**
 * Signup, proxied so it can be rate-limited.
 *
 * The password bound is 200 rather than the 72 the UI enforces: the byte-level
 * bcrypt rule belongs to `passwordRules` on the client and to GoTrue on the
 * far side, and duplicating it here as a character count would produce a third
 * answer that disagrees with both. This bound exists only to stop an unbounded
 * string reaching the hash.
 */
export class SignUpDto {
  @IsEmail({}, { message: 'Please provide a valid email address' })
  @IsNotEmpty({ message: 'Email address is required' })
  @MaxLength(254, { message: 'Email address is too long' })
  email!: string;

  @IsString()
  @IsNotEmpty({ message: 'Password is required' })
  @MaxLength(200, { message: 'Password is too long' })
  password!: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  displayName?: string;

  @IsOptional()
  @IsString()
  @MaxLength(30)
  username?: string;

  @IsOptional()
  @IsString()
  @MaxLength(30)
  birthday?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  firstName?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  lastName?: string;

  /** Required by the new signup UI; optional here because old apps never send it. */
  @IsOptional()
  @IsEnum(Gender)
  gender?: Gender;
}

/** Re-send the signup confirmation code to an address mid-signup. */
export class ResendSignupOtpDto {
  @IsEmail({}, { message: 'Please provide a valid email address' })
  @IsNotEmpty({ message: 'Email address is required' })
  @MaxLength(254, { message: 'Email address is too long' })
  email!: string;
}

export class LoginDto {
  // Username or email — resolved to an email server-side, never echoed back.
  @IsString()
  @IsNotEmpty()
  @MaxLength(254)
  identifier!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(200)
  password!: string;

  /** IANA zone of the device, so the sign-in email shows the user's own time. */
  @IsOptional()
  @IsString()
  @MaxLength(64)
  timezone?: string;
}

export class TriggerWelcomeEmailDto {
  @IsEmail()
  @IsNotEmpty()
  @MaxLength(254)
  email!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(100)
  name!: string;
}

export class TriggerLoginEmailDto {
  @IsEmail()
  @IsNotEmpty()
  @MaxLength(254)
  email!: string;

  @IsString()
  @IsNotEmpty()
  @MaxLength(100)
  name!: string;

  @IsOptional()
  @IsString()
  @MaxLength(200)
  device?: string;

  @IsOptional()
  @IsString()
  @MaxLength(200)
  location?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  time?: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  timezone?: string;

  @IsOptional()
  @IsString()
  @MaxLength(512)
  userAgent?: string;

  @IsOptional()
  @IsString()
  @MaxLength(200)
  browser?: string;

  @IsOptional()
  @IsString()
  @MaxLength(200)
  os?: string;

  /**
   * Accepted so an older client that still sends it is not refused by the
   * whitelist pipe, and IGNORED: the address shown in the email is the
   * request's own, never one the caller wrote.
   */
  @IsOptional()
  @IsString()
  @MaxLength(100)
  ip?: string;
}

export class TriggerPasswordChangedEmailDto {
  /**
   * Optional, because the server does not need the client to tell it who the
   * caller is — `resolveRecipientEmail` falls back to the address on the
   * verified JWT, which is the more trustworthy of the two anyway. Supplying it
   * is still allowed, and still checked against the caller's own address.
   *
   * Required, this blocked the notification for any account whose cached
   * profile had no email (a placeholder address, a sync that had not filled it
   * in yet) — and the client was throwing before it even got here rather than
   * let a password change proceed without one.
   */
  @IsOptional()
  @IsEmail()
  @MaxLength(254)
  email?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  name?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  time?: string;

  /** The browser sends its full user-agent string here. */
  @IsOptional()
  @IsString()
  @MaxLength(512)
  device?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  ip?: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  timezone?: string;
}

export class CreateCollegeRequestDto {
  @IsString({ message: 'Full name must be a string' })
  @IsNotEmpty({ message: 'Full name is required' })
  @Length(2, 80, { message: 'Full name must be between 2 and 80 characters' })
  name!: string;

  @IsString({ message: 'College name must be a string' })
  @IsNotEmpty({ message: 'College name is required' })
  @Length(3, 120, {
    message: 'College name must be between 3 and 120 characters',
  })
  collegeName!: string;

  @IsEmail({}, { message: 'College email must be a valid email address' })
  @IsNotEmpty({ message: 'College email is required' })
  @Length(5, 100, {
    message: 'College email must be between 5 and 100 characters',
  })
  collegeEmail!: string;

  @IsEmail({}, { message: 'Personal email must be a valid email address' })
  @IsNotEmpty({ message: 'Personal email is required' })
  @Length(5, 100, {
    message: 'Personal email must be between 5 and 100 characters',
  })
  personalEmail!: string;
}

/**
 * A password change.
 *
 * The length floor is deliberately generous and the real policy lives with the
 * provider — mirroring it here would give two sources of truth that drift, and
 * the provider's message is the one the user is shown.
 */
export class ChangePasswordDto {
  @IsString({ message: 'Current password must be a string' })
  @IsNotEmpty({ message: 'Current password is required' })
  currentPassword!: string;

  @IsString({ message: 'New password must be a string' })
  @IsNotEmpty({ message: 'New password is required' })
  @Length(8, 200, { message: 'New password must be at least 8 characters' })
  newPassword!: string;
}

/**
 * Hands the server custody of a Supabase session the browser minted itself.
 *
 * The only flow that still mints one client-side is signup: `verifyOtp` is the
 * call that confirms the emailed code, and it answers with a session. Before
 * this endpoint existed that session stayed in the tab — which meant a brand
 * new account had no cookie session at all, and was signed out by its first
 * reload — and the refresh token stayed in JavaScript, which is exactly what
 * moving sessions into HttpOnly cookies exists to prevent.
 *
 * The access token travels in the Authorization header, where JwtGuard
 * verifies it like any other. Only the refresh token is in the body, because
 * handing it over is the whole point of the call.
 */
export class AdoptSessionDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(4096)
  refreshToken!: string;

  /** Typed at sign-up. Sent by clients that still hold it at the hand-over. */
  @IsOptional()
  @IsString()
  @MaxLength(200)
  password?: string;
}

/**
 * Which sessions "sign out everywhere" should end.
 *
 * Optional, and an absent value means 'others' (never the caller's own
 * session). Anything outside the two literals is refused by the pipe rather
 * than quietly treated as one of them.
 */
export class RevokeAllSessionsDto {
  @IsOptional()
  @IsIn(['all', 'others'])
  scope?: 'all' | 'others';
}

/**
 * Completing a password reset. Nothing here chooses WHO is signed out or
 * emailed — that comes from the verified recovery token alone. The zone only
 * lets the email show the person's own local time.
 */
export class ResetPasswordDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(1024)
  token!: string;

  @IsString()
  @MaxLength(200, { message: 'Password is too long' })
  password!: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  timezone?: string;
}
