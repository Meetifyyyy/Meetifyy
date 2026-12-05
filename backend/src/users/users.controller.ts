import {
  Controller,
  Get,
  Post,
  Patch,
  Put,
  Delete,
  Body,
  Param,
  UseGuards,
  Req,
  Query,
  HttpCode,
  HttpStatus,
} from '@nestjs/common';
import type { AuthenticatedRequest } from '../common/types/authenticated-request';
import { UsersService } from './users.service';
import {
  IntroductionCompleteDto,
  IntroductionProgressDto,
} from './introduction';
import { AccountDeletionService } from '../account-deletion/account-deletion.service';
import { JwtGuard } from '../common/guards/jwt.guard';
import { CacheControl } from '../common/decorators/cache-control.decorator';
import { AllowBearerToken } from '../common/decorators/allow-bearer-token.decorator';
import { clampPageParam } from '../common/pagination.util';
import { CampusAccessService } from '../common/campus/campus-access.service';
import { RateLimit } from '../common/rate-limit/rate-limit.decorator';
import { RateLimitPolicyGuard } from '../common/rate-limit/rate-limit-policy.guard';
import { currentSessionId } from '../auth/session/current-session-id';
import { clientIp } from '../common/rate-limit/client-ip.util';

@Controller('api/users')
export class UsersController {
  constructor(
    private readonly usersService: UsersService,
    private readonly accountDeletionService: AccountDeletionService,
    private readonly campusAccess: CampusAccessService,
  ) {}

  @Get()
  @UseGuards(JwtGuard)
  // No max-age: these payloads embed avatar/cover keys, and a browser HTTP
  // cache cannot be invalidated from JS — after changing a profile image the
  // refetch was served the stale cached body and the old image persisted until
  // the entry expired. `no-cache` still allows a conditional request, and the
  // ETag interceptor answers unchanged bodies with a 304, so this costs a
  // round-trip but not a payload. (Same reasoning as activities.controller.ts.)
  @CacheControl('private, no-cache')
  async getAllUsers(
    @Req() req: AuthenticatedRequest,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
  ) {
    const limitNum = clampPageParam(limit, { def: 20, min: 1, max: 100 });
    const offsetNum = clampPageParam(offset, { def: 0, max: 5000 });
    return this.usersService.getAllUsers(limitNum, offsetNum, req.user?.id);
  }

  @Get('connections')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  async getConnections(
    @Req() req: AuthenticatedRequest,
    @Query('q') query?: string,
    @Query('limit') limit?: string,
    // `message`: the New Message sheet (see PickerAudience). Anything else,
    // including an old client that sends nothing, gets the default picker.
    @Query('for') audience?: string,
  ) {
    const limitNum = clampPageParam(limit, { def: 50, min: 1, max: 100 });
    return this.usersService.getConnections(
      req.user.id,
      query,
      limitNum,
      audience === 'message' ? 'message' : 'default',
    );
  }

  // NOTE: must stay registered before the catch-all `:username` route below,
  // or every request here would be swallowed as a profile lookup for the
  // literal username "mention-search".
  @Get('mention-search')
  @UseGuards(JwtGuard)
  async searchMentionCandidates(
    @Req() req: AuthenticatedRequest,
    @Query('q') query?: string,
    @Query('communityId') communityId?: string,
    @Query('limit') limit?: string,
  ) {
    const limitNum = limit
      ? Math.min(Math.max(parseInt(limit, 10) || 15, 1), 25)
      : 15;
    return this.usersService.getMentionSuggestions(
      req.user.id,
      query || '',
      communityId,
      limitNum,
    );
  }

  // NOTE: same route-ordering requirement as mention-search above.
  @Get('online-friends')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  async getOnlineFriends(
    @Req() req: AuthenticatedRequest,
    @Query('limit') limit?: string,
  ) {
    const limitNum = limit
      ? Math.min(Math.max(parseInt(limit, 10) || 6, 1), 20)
      : 6;
    return this.usersService.getOnlineFriends(req.user.id, limitNum);
  }

  // NOTE: same route-ordering requirement as mention-search above — this must
  // stay ahead of the catch-all `:username`.
  @Get('recommendations')
  @UseGuards(JwtGuard)
  // `no-cache` for the same reason as the listing above: the payload embeds
  // avatar keys AND per-viewer follow state, neither of which a browser HTTP
  // cache can be invalidated for from JS.
  @CacheControl('private, no-cache')
  async getFollowRecommendations(
    @Req() req: AuthenticatedRequest,
    @Query('limit') limit?: string,
  ) {
    const limitNum = clampPageParam(limit, { def: 10, max: 30, min: 1 });
    return this.usersService.getFollowRecommendations(req.user.id, limitNum);
  }

  // The campus surfaces are gated on a verified college email (an active
  // CollegeAffiliation), refused here rather than only in the UI — a locked
  // page whose queries still ran would put the directory in the client cache
  // anyway. The college listed is the affiliation's, never a request value.
  @Get('campus')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  async getCampusUsers(
    @Req() req: AuthenticatedRequest,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
  ) {
    // Default stays 100 — the value this endpoint has always used when the
    // caller omits it. Only the cap is new.
    const limitNum = clampPageParam(limit, { def: 100, max: 100, min: 1 });
    const offsetNum = clampPageParam(offset, { def: 0, max: 5000 });
    const { collegeId } = await this.campusAccess.requireAffiliation(
      req.user.id,
    );
    return this.usersService.getCampusUsers(req.user.id, limitNum, offsetNum, {
      collegeId,
    });
  }

  // Server-side campus directory: search + course/branch/currentYear, keyset pagination.
  // Registered before the catch-all `:username` route below.
  @Get('directory')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  async getDirectory(
    @Req() req: AuthenticatedRequest,
    @Query('search') search?: string,
    @Query('course') course?: string,
    @Query('branch') branch?: string,
    @Query('year') year?: string,
    @Query('limit') limit?: string,
    @Query('cursor') cursor?: string,
  ) {
    const passingYear =
      year && /^\d+$/.test(year) ? parseInt(year, 10) : undefined;
    const limitNum = limit
      ? Math.min(Math.max(parseInt(limit, 10) || 30, 1), 50)
      : 30;
    const { collegeId } = await this.campusAccess.requireAffiliation(
      req.user.id,
    );
    return this.usersService.getDirectory(req.user.id, {
      collegeId,
      search: search || undefined,
      course: course && course !== 'All' ? course : undefined,
      branch: branch && branch !== 'All' ? branch : undefined,
      passingYear,
      limit: limitNum,
      cursor: cursor || undefined,
    });
  }

  @Get('id/:id')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  async getUserById(@Param('id') id: string, @Req() req: AuthenticatedRequest) {
    return this.usersService.getUserById(id, req.user?.id);
  }

  /**
   * `@AllowBearerToken` for the signup handover, and for nothing else.
   *
   * The last step of signup writes the gathered profile in the moment between
   * `verifyOtp` minting a provider session and `POST /api/auth/session/adopt`
   * turning it into cookies. There is no cookie to authenticate with yet — the
   * session row this is on its way to creating does not exist — so the bearer
   * token is the only credential, and there is correspondingly nothing for the
   * revocation check to consult.
   *
   * Every other route is cookie-only; see the decorator for why.
   */
  @Patch('me')
  @UseGuards(JwtGuard)
  @AllowBearerToken()
  async updateProfile(
    @Req() req: AuthenticatedRequest,
    // Deliberately an open record, not a whitelisting DTO: every client —
    // installed apps included, which cannot be updated — sends whole form
    // objects here, and the service reads only the fields it knows, narrowing
    // each one. See users.profile-update.spec.ts.
    @Body() data: Record<string, unknown>,
  ) {
    const currentUserId = req.user?.id;
    // user_metadata is arbitrary JSON from the identity provider, so its
    // `email` is only usable once it has actually been checked to be a string.
    const metadataEmail = req.user?.user_metadata?.email;
    const userEmail =
      req.user?.email ??
      (typeof metadataEmail === 'string' ? metadataEmail : undefined);
    return this.usersService.updateProfile(currentUserId, data, userEmail);
  }

  @Get('me/settings')
  @UseGuards(JwtGuard)
  async getSettings(@Req() req: AuthenticatedRequest) {
    return this.usersService.getSettings(req.user.id);
  }

  /**
   * "Later" on the Complete-your-profile prompt. No body. Registered with the
   * other literal `me/...` routes, before the `:username` catch-alls.
   */
  @Post('me/profile-prompt/later')
  @HttpCode(HttpStatus.OK)
  @UseGuards(JwtGuard, RateLimitPolicyGuard)
  @RateLimit('users.profilePromptLater')
  async profilePromptLater(@Req() req: AuthenticatedRequest) {
    return this.usersService.snoozeProfilePrompt(
      req.user.id,
      currentSessionId(req),
    );
  }

  /** Remembers the slide, so an interrupted introduction resumes there. */
  @Put('me/introduction/progress')
  @HttpCode(HttpStatus.OK)
  @UseGuards(JwtGuard, RateLimitPolicyGuard)
  @RateLimit('users.introduction')
  async introductionProgress(
    @Req() req: AuthenticatedRequest,
    @Body() body: IntroductionProgressDto,
  ) {
    return this.usersService.saveIntroductionStep(req.user.id, body);
  }

  /** The closing button of the introduction: the only thing that finishes it. */
  @Post('me/introduction/complete')
  @HttpCode(HttpStatus.OK)
  @UseGuards(JwtGuard, RateLimitPolicyGuard)
  @RateLimit('users.introduction')
  async completeIntroduction(
    @Req() req: AuthenticatedRequest,
    @Body() body: IntroductionCompleteDto,
  ) {
    return this.usersService.completeIntroduction(req.user.id, body.version);
  }

  @Patch('me/settings')
  @UseGuards(JwtGuard)
  async updateSettings(
    @Req() req: AuthenticatedRequest,
    @Body() data: Record<string, unknown>,
  ) {
    return this.usersService.updateSettings(req.user.id, data);
  }

  // NOTE: registered BEFORE the catch-all `:username` route so the literal
  // string "me" is never treated as a profile lookup.
  //
  // Kept as an alias rather than removed. It used to delete irreversibly and on
  // the spot; a client still holding the old bundle — a cached PWA shell, a
  // phone that has not refreshed — would otherwise keep hitting a route that
  // either no longer exists or, worse, still did the old thing.
  //
  // It now starts the OTP challenge instead of deleting. An old client will not
  // understand the response and will show an error, which is the correct
  // outcome: the alias must not be a way to skip the code, and failing visibly
  // beats deleting an account without confirmation.
  @Delete('me')
  @UseGuards(JwtGuard)
  async deleteAccount(@Req() req: AuthenticatedRequest) {
    return this.accountDeletionService.requestDeletionOtp(req.user.id, {
      ip: clientIp(req) || req.ip || 'unknown',
    });
  }

  @Get(':username')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  async getProfile(
    @Param('username') username: string,
    @Req() req: AuthenticatedRequest,
  ) {
    const currentUserId = req.user?.id;
    return this.usersService.getProfileByUsername(username, currentUserId);
  }

  @Get(':username/followers')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  // `eligibleOnly=true` is passed by recipient pickers (Activity Invite), never
  // by the profile's follower/following viewer. See getFollowers in the service
  // for why one endpoint answers both questions.
  async getFollowers(
    @Param('username') username: string,
    @Req() req: AuthenticatedRequest,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
    @Query('eligibleOnly') eligibleOnly?: string,
    @Query('search') search?: string,
  ) {
    const limitNum = clampPageParam(limit, { def: 50, min: 1, max: 100 });
    const offsetNum = clampPageParam(offset, { def: 0, max: 5000 });
    return this.usersService.getFollowers(
      username,
      req.user?.id,
      limitNum,
      offsetNum,
      eligibleOnly === 'true',
      // A repeated ?search= arrives as an array; only a single string is a term.
      typeof search === 'string' ? search : undefined,
    );
  }

  @Get(':username/following')
  @UseGuards(JwtGuard)
  @CacheControl('private, no-cache')
  // `eligibleOnly=true` is passed by recipient pickers (Activity Invite), never
  // by the profile's follower/following viewer. See getFollowers in the service
  // for why one endpoint answers both questions.
  async getFollowing(
    @Param('username') username: string,
    @Req() req: AuthenticatedRequest,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
    @Query('eligibleOnly') eligibleOnly?: string,
    @Query('search') search?: string,
  ) {
    const limitNum = clampPageParam(limit, { def: 50, min: 1, max: 100 });
    const offsetNum = clampPageParam(offset, { def: 0, max: 5000 });
    return this.usersService.getFollowing(
      username,
      req.user?.id,
      limitNum,
      offsetNum,
      eligibleOnly === 'true',
      // A repeated ?search= arrives as an array; only a single string is a term.
      typeof search === 'string' ? search : undefined,
    );
  }

  @Post(':username/follow')
  @UseGuards(JwtGuard)
  async follow(
    @Param('username') username: string,
    @Req() req: AuthenticatedRequest,
  ) {
    const currentUserId = req.user?.id;
    return this.usersService.followUser(currentUserId, username);
  }

  @Post(':username/unfollow')
  @UseGuards(JwtGuard)
  async unfollow(
    @Param('username') username: string,
    @Req() req: AuthenticatedRequest,
  ) {
    const currentUserId = req.user?.id;
    return this.usersService.unfollowUser(currentUserId, username);
  }

  @Post('block/:targetUserId')
  @UseGuards(JwtGuard)
  async blockUser(
    @Param('targetUserId') targetUserId: string,
    @Req() req: AuthenticatedRequest,
  ) {
    return this.usersService.blockUser(req.user.id, targetUserId);
  }

  @Delete('block/:targetUserId')
  @UseGuards(JwtGuard)
  async unblockUser(
    @Param('targetUserId') targetUserId: string,
    @Req() req: AuthenticatedRequest,
  ) {
    return this.usersService.unblockUser(req.user.id, targetUserId);
  }
}
