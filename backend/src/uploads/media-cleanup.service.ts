import {
  Injectable,
  Logger,
  Inject,
  OnModuleDestroy,
  OnModuleInit,
  Optional,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma/prisma.service';
import type { StorageProvider } from './providers/storage-provider.interface';
import { config } from '../config';
import { detach } from '../common/utils/detach.util';
import { errorMessage } from '../common/utils/error.util';
import { isProtectedMediaKey } from './media-ownership.util';
import { RedisService } from '../redis/redis.service';
import { runOnOneReplica } from '../redis/run-on-one-replica';
import { traceBackground } from '../observability/background-trace';

/** Where owed deletes are recorded: the client, or the caller's transaction. */
type PendingDeletionWriter = Pick<
  Prisma.TransactionClient,
  'pendingStorageDeletion'
>;

/** How long to wait before attempt `attempts + 1`: 1 min, doubling, at most 6 h. */
export function pendingDeletionRetryDelayMs(attempts: number): number {
  return Math.min(60_000 * 2 ** Math.max(attempts - 1, 0), 6 * 60 * 60_000);
}

export type ReplaceableEntityType =
  | 'USER_AVATAR'
  | 'USER_COVER'
  | 'COMMUNITY_AVATAR'
  | 'COMMUNITY_COVER'
  | 'GROUP_AVATAR'
  | 'ACTIVITY_COVER'
  | 'CAMPUS_EVENT_POSTER'
  | 'COLLEGE_LOGO'
  | 'COLLEGE_BANNER';

export interface CleanupResult {
  success: boolean;
  deletedKeys: string[];
  skippedKeys: { key: string; reason: string }[];
  errors: { key: string; error: string }[];
}

/**
 * How long a post upload may stay unattached before it is taken for an
 * abandoned one: the composer holds uploads only while it is open (drafts keep
 * text and mentions, never media), so a day is far past any real use.
 */
export const UNATTACHED_UPLOAD_GRACE_MS = 24 * 60 * 60 * 1000;

@Injectable()
export class MediaCleanupService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(MediaCleanupService.name);
  private drainTimer?: NodeJS.Timeout;
  private unattachedTimer?: NodeJS.Timeout;

  /** How often every replica offers to sweep abandoned uploads; one does it. */
  private static readonly UNATTACHED_INTERVAL_MS = 60 * 60 * 1000;
  private static readonly UNATTACHED_LOCK_TTL_MS = 15 * 60 * 1000;
  private static readonly UNATTACHED_BATCH = 100;
  /** At most this many pages a pass; the next pass carries on. */
  private static readonly UNATTACHED_PAGES = 5;

  /** How often every replica offers to drain owed deletes; one does it. */
  private static readonly DRAIN_INTERVAL_MS = 10 * 60 * 1000;
  /** Well over a pass of DRAIN_BATCH deletes; only matters if the holder dies. */
  private static readonly DRAIN_LOCK_TTL_MS = 15 * 60 * 1000;
  private static readonly DRAIN_BATCH = 200;

  constructor(
    private readonly prisma: PrismaService,
    @Inject('STORAGE_PROVIDER')
    private readonly storageProvider: StorageProvider,
    @Optional() private readonly redis?: RedisService,
  ) {}

  /**
   * Drains owed deletes shortly after boot (whatever a stopped process left)
   * and every ten minutes after. Not under Jest: a spec drives the drain
   * itself, and a timer would outlive it.
   */
  onModuleInit(): void {
    if (config.isTest) return;
    const pass = () =>
      void traceBackground(
        { name: 'task media.pending-deletions', op: 'task' },
        () => this.drainOnOneReplica(),
      );
    const boot = setTimeout(pass, 30_000);
    boot.unref?.();
    this.drainTimer = setInterval(pass, MediaCleanupService.DRAIN_INTERVAL_MS);
    this.drainTimer.unref?.();

    const sweep = () =>
      void traceBackground(
        { name: 'task media.unattached-uploads', op: 'task' },
        () => this.sweepUnattachedOnOneReplica(),
      );
    const firstSweep = setTimeout(sweep, 5 * 60_000);
    firstSweep.unref?.();
    this.unattachedTimer = setInterval(
      sweep,
      MediaCleanupService.UNATTACHED_INTERVAL_MS,
    );
    this.unattachedTimer.unref?.();
  }

  onModuleDestroy(): void {
    if (this.drainTimer) clearInterval(this.drainTimer);
    if (this.unattachedTimer) clearInterval(this.unattachedTimer);
  }

  /**
   * Robustly extracts the canonical R2 storage key from any URL, path, or key string.
   * Returns null if the string is empty, external (e.g. unsplash/giphy), data URI, or blob URL.
   */
  extractStorageKey(urlOrKey: string | null | undefined): string | null {
    if (!urlOrKey || typeof urlOrKey !== 'string') return null;
    const trimmed = urlOrKey.trim();
    if (
      !trimmed ||
      trimmed.startsWith('data:') ||
      trimmed.startsWith('blob:')
    ) {
      return null;
    }

    // Check if it's an external third-party domain (e.g. Unsplash, Giphy,
    // GitHub avatars, Google, DiceBear generated avatars).
    //
    // DiceBear is on this list because those URLs are genuinely stored as
    // `Media.objectKey` — an externally-hosted avatar still gets a row so the
    // `avatarMediaId` relation has something to point at, and three live
    // accounts use one today. They were already rejected below, but only
    // because the storage-key regex happens to fail on `://`. Naming them makes
    // the intent explicit rather than leaving a data shape this method handles
    // by accident.
    //
    // Decided by the URL's hostname. A substring test also matched our own
    // keys that merely contain one of these names, and so never cleaned them.
    if (isExternalMediaUrl(trimmed)) {
      return null;
    }

    // Strip query parameters and hashes
    let clean = trimmed.split('?')[0].split('#')[0];

    // Strip API prefix (both relative and absolute origin forms)
    clean = clean.replace(/^https?:\/\/[^/]+\/api\/media\//i, '');
    if (clean.startsWith('/api/media/')) {
      clean = clean.replace('/api/media/', '');
    }

    // Strip full public origin URL if present (e.g. https://pub-8cd...r2.dev/...)
    const publicUrl = config.storage.publicUrl || config.storage.r2.publicUrl;
    if (publicUrl && clean.startsWith(publicUrl)) {
      clean = clean.substring(publicUrl.length).replace(/^\/+/, '');
    }

    // Match generic R2 pub domains or custom CDN
    const r2UrlPattern = /^https?:\/\/[a-zA-Z0-9.-]+\.r2\.dev\//i;
    clean = clean.replace(r2UrlPattern, '');

    const cdnPattern = /^https?:\/\/cdn\.meetifyy\.app\//i;
    clean = clean.replace(cdnPattern, '');

    const r2DomainPattern = /^https?:\/\/(?:r2|storage)\.meetifyy\.app\//i;
    clean = clean.replace(r2DomainPattern, '');

    // Match Supabase storage URL format if legacy: .../storage/v1/object/public/{bucket}/{key}
    const supabasePattern =
      /^https?:\/\/[a-zA-Z0-9.-]+\.supabase\.co\/storage\/v1\/object\/public\/[a-zA-Z0-9_-]+\//i;
    clean = clean.replace(supabasePattern, '');

    // Clean leading slashes
    clean = clean.replace(/^\/+/, '');

    // Validate storage key pattern: folder/filename.ext or nested folders
    if (!/^[a-zA-Z0-9_-]+(\/[a-zA-Z0-9._-]+)+$/.test(clean)) {
      return null;
    }

    return clean;
  }

  /**
   * The derived variants that travel with a storage key.
   *
   * The upload pipeline does not produce one file per image. For every folder
   * behind the six replaceable media types — avatars, profile-covers,
   * communities, community-icons, community-covers, groups, events — it also
   * uploads a `<key>_thumb.webp` that lists and grids render instead of the
   * full image. Cleanup that only knows about the primary key gets this wrong
   * in both directions at once:
   *
   *  - it leaves the OLD thumbnail behind on every replacement, and
   *  - the historical sweep, seeing a NEW thumbnail that no entity column
   *    mentions, deletes the file that was just uploaded.
   *
   * The second was the more damaging: it is not orphan accumulation but data
   * loss on the happy path, and it was live — six of thirteen entity images in
   * the bucket had no thumbnail, across user avatars, user covers, community
   * avatars, community covers and group avatars.
   *
   * Mirrors `deriveThumbnailKey` on the client, which decides where the variant
   * is written. Returns the key itself plus anything derived from it.
   */
  variantKeysFor(key: string | null | undefined): string[] {
    if (!key) return [];
    if (/_thumb\.[a-z0-9]+$/i.test(key)) return [key];
    const match = key.match(
      /^([a-z0-9_-]+)\/([A-Za-z0-9._-]+)\.(webp|jpe?g|png|gif|mp4|webm|ogv|mov)$/i,
    );
    if (!match) return [key];
    const [, folder, name] = match;
    return [key, `${folder}/${name}_thumb.webp`];
  }

  /**
   * Every key that must survive, given the keys an entity actively points at.
   * Expands each into its variant family so a fresh thumbnail is never mistaken
   * for a leftover.
   */
  activeKeyFamily(keys: (string | null | undefined)[]): Set<string> {
    const family = new Set<string>();
    for (const k of keys) {
      const normalized = this.extractStorageKey(k) ?? k ?? null;
      this.variantKeysFor(normalized).forEach((v) => family.add(v));
    }
    return family;
  }

  /**
   * Guard: returns true if the key is a shared platform asset, default cover/avatar, or preset media.
   * These assets must NEVER be deleted.
   */
  isProtectedKey(key: string): boolean {
    return isProtectedMediaKey(key);
  }

  /**
   * Cross-checks all active database references across the entire application.
   * Returns true if the key is currently referenced anywhere.
   */
  async isKeyReferencedInDb(
    key: string,
    excludeScope?: { entityType: ReplaceableEntityType; entityId: string },
  ): Promise<boolean> {
    if (!key) return false;

    // A thumbnail is alive exactly when the image it was derived from is alive.
    // Nothing stores a thumbnail key in an entity column — the client derives it
    // at render time — so asking about one directly always answered "not
    // referenced", and any sweep that reached it would delete a live entity's
    // thumbnail. Resolving it to its base is what makes that impossible,
    // whichever folder the sweep happened to be looking in.
    const thumbMatch = key.match(
      /^([a-z0-9_-]+)\/([A-Za-z0-9._-]+)_thumb\.[a-z0-9]+$/i,
    );
    if (thumbMatch) {
      const [, folder, name] = thumbMatch;
      for (const ext of ['webp', 'jpg', 'jpeg', 'png', 'gif', 'mp4', 'webm']) {
        if (
          await this.isKeyReferencedInDb(
            `${folder}/${name}.${ext}`,
            excludeScope,
          )
        ) {
          return true;
        }
      }
      return false;
    }

    // Search across User avatar & cover with field-precise exclusion
    if (excludeScope?.entityType === 'USER_AVATAR') {
      const userRef = await this.prisma.user.findFirst({
        where: {
          OR: [
            { avatar: { contains: key }, id: { not: excludeScope.entityId } },
            { cover: { contains: key } },
          ],
        },
        select: { id: true },
      });
      if (userRef) return true;
    } else if (excludeScope?.entityType === 'USER_COVER') {
      const userRef = await this.prisma.user.findFirst({
        where: {
          OR: [
            { avatar: { contains: key } },
            { cover: { contains: key }, id: { not: excludeScope.entityId } },
          ],
        },
        select: { id: true },
      });
      if (userRef) return true;
    } else {
      const userRef = await this.prisma.user.findFirst({
        where: {
          OR: [{ avatar: { contains: key } }, { cover: { contains: key } }],
        },
        select: { id: true },
      });
      if (userRef) return true;
    }

    // Search across Community avatar & cover with field-precise exclusion
    if (excludeScope?.entityType === 'COMMUNITY_AVATAR') {
      const communityRef = await this.prisma.community.findFirst({
        where: {
          OR: [
            {
              avatarKey: { contains: key },
              id: { not: excludeScope.entityId },
            },
            { coverKey: { contains: key } },
          ],
          deletedAt: null,
        },
        select: { id: true },
      });
      if (communityRef) return true;
    } else if (excludeScope?.entityType === 'COMMUNITY_COVER') {
      const communityRef = await this.prisma.community.findFirst({
        where: {
          OR: [
            { avatarKey: { contains: key } },
            { coverKey: { contains: key }, id: { not: excludeScope.entityId } },
          ],
          deletedAt: null,
        },
        select: { id: true },
      });
      if (communityRef) return true;
    } else {
      const communityRef = await this.prisma.community.findFirst({
        where: {
          OR: [
            { avatarKey: { contains: key } },
            { coverKey: { contains: key } },
          ],
          deletedAt: null,
        },
        select: { id: true },
      });
      if (communityRef) return true;
    }

    // Search across Conversation / Group avatar
    const convRef = await this.prisma.conversation.findFirst({
      where: {
        avatarKey: { contains: key },
        ...(excludeScope?.entityType === 'GROUP_AVATAR'
          ? { id: { not: excludeScope.entityId } }
          : {}),
      },
      select: { id: true },
    });
    if (convRef) return true;

    // Search across CrewActivity coverImage
    const activityRef = await this.prisma.crewActivity.findFirst({
      where: {
        coverImage: { contains: key },
        deletedAt: null,
        ...(excludeScope?.entityType === 'ACTIVITY_COVER'
          ? { id: { not: excludeScope.entityId } }
          : {}),
      },
      select: { id: true },
    });
    if (activityRef) return true;

    // Search across CampusEvent posterUrl
    const eventRef = await this.prisma.campusEvent.findFirst({
      where: {
        posterUrl: { contains: key },
        deletedAt: null,
        ...(excludeScope?.entityType === 'CAMPUS_EVENT_POSTER'
          ? { id: { not: excludeScope.entityId } }
          : {}),
      },
      select: { id: true },
    });
    if (eventRef) return true;

    // Search across College logoKey & bannerKey with field-precise exclusion
    if (excludeScope?.entityType === 'COLLEGE_LOGO') {
      const collegeRef = await this.prisma.college.findFirst({
        where: {
          OR: [
            { logoKey: { contains: key }, id: { not: excludeScope.entityId } },
            { bannerKey: { contains: key } },
          ],
        },
        select: { id: true },
      });
      if (collegeRef) return true;
    } else if (excludeScope?.entityType === 'COLLEGE_BANNER') {
      const collegeRef = await this.prisma.college.findFirst({
        where: {
          OR: [
            { logoKey: { contains: key } },
            {
              bannerKey: { contains: key },
              id: { not: excludeScope.entityId },
            },
          ],
        },
        select: { id: true },
      });
      if (collegeRef) return true;
    } else {
      const collegeRef = await this.prisma.college.findFirst({
        where: {
          OR: [
            { logoKey: { contains: key } },
            { bannerKey: { contains: key } },
          ],
        },
        select: { id: true },
      });
      if (collegeRef) return true;
    }

    // Search across Media relations (active posts, chat attachments), and
    // across verification documents.
    //
    // Verification is the one entity that references media by row id rather
    // than by storing a key in a column, so none of the checks above can see
    // it. No sweep reaches `verification/` today — `getFoldersForEntityType`
    // never returns it — but that is a property of the current callers, not of
    // this method, and this method is the thing every future caller will trust.
    // An identity document deleted out from under a pending review is not a
    // recoverable mistake.
    const mediaWithPostOrAttach = await this.prisma.media.findFirst({
      where: {
        objectKey: key,
        OR: [
          { postId: { not: null } },
          { messageAttachments: { some: {} } },
          { coverActivities: { some: { deletedAt: null } } },
          { campusEventPosters: { some: { deletedAt: null } } },
          { verificationSelfies: { some: {} } },
          { verificationIdCards: { some: {} } },
        ],
      },
      select: { id: true },
    });
    if (mediaWithPostOrAttach) return true;

    return false;
  }

  /**
   * Safely handles replacing media for an entity.
   * Called strictly AFTER the new upload and database update have succeeded.
   */
  async handleMediaReplacement(
    entityType: ReplaceableEntityType,
    entityId: string,
    oldMediaRef: string | null | undefined,
    newMediaRef: string | null | undefined,
    ownerId?: string,
  ): Promise<CleanupResult> {
    const result: CleanupResult = {
      success: true,
      deletedKeys: [],
      skippedKeys: [],
      errors: [],
    };

    const oldKey = this.extractStorageKey(oldMediaRef);
    const newKey = this.extractStorageKey(newMediaRef);

    // If there was no old key or the key didn't change, nothing to delete
    if (!oldKey || oldKey === newKey) {
      if (oldKey === newKey && oldKey) {
        result.skippedKeys.push({ key: oldKey, reason: 'Key unchanged' });
      }
      return result;
    }

    // Check if the old key is a protected system/default/preset asset
    if (this.isProtectedKey(oldKey)) {
      result.skippedKeys.push({
        key: oldKey,
        reason: 'Protected system/default/preset asset',
      });
      this.logger.log(
        `Skipping deletion of protected key: ${oldKey} (entity: ${entityType}/${entityId})`,
      );
      return result;
    }

    // A user's own avatar/cover can only ever own files that user uploaded.
    // If the row says someone else uploaded it (an image attached before
    // ownership was checked), replacing the reference must not delete it.
    if (entityType === 'USER_AVATAR' || entityType === 'USER_COVER') {
      const row = await this.prisma.media.findFirst({
        where: { objectKey: oldKey },
        select: { ownerId: true },
      });
      if (row?.ownerId && row.ownerId !== entityId) {
        result.skippedKeys.push({
          key: oldKey,
          reason: 'Owned by a different user',
        });
        return result;
      }
    }

    // Check if the old key is still referenced elsewhere in the database
    const isReferenced = await this.isKeyReferencedInDb(oldKey, {
      entityType,
      entityId,
    });
    if (isReferenced) {
      result.skippedKeys.push({
        key: oldKey,
        reason: 'Key is still actively referenced elsewhere in database',
      });
      this.logger.log(`Skipping deletion of shared/referenced key: ${oldKey}`);
      return result;
    }

    // Delete the old key AND everything derived from it. The thumbnail is a
    // separate object with its own Media row; deleting only the primary left
    // one orphan behind on every single replacement, of every media type.
    //
    // Guarded against the case where the replacement reuses part of the old
    // family — re-uploading the same image, or a variant the new key also
    // claims — which must never delete what the entity now points at.
    const keepAlive = this.activeKeyFamily([newKey]);
    const oldFamily = this.variantKeysFor(oldKey).filter(
      (k) => !keepAlive.has(k),
    );

    for (const key of oldFamily) {
      try {
        const deleted = await this.storageProvider.delete(key);
        if (deleted) {
          result.deletedKeys.push(key);
          this.logger.log(
            `Successfully deleted replaced media from R2: ${key} (entity: ${entityType}/${entityId})`,
          );

          // Clean up database Media row if exists
          await this.prisma.media
            .deleteMany({
              where: { objectKey: key },
            })
            .catch(() => {});
        } else if (key === oldKey) {
          // A missing derived variant is unremarkable — not every upload
          // produces one, and a folder outside the thumbnail set never does.
          // A missing primary is worth reporting.
          result.errors.push({
            key,
            error: 'Storage provider delete returned false',
          });
        }
      } catch (err: unknown) {
        this.logger.error(
          `Failed to delete replaced media ${key} from R2: ${errorMessage(err)}`,
        );
        result.errors.push({ key, error: errorMessage(err) });
        result.success = false;
        // Do not throw: DB update remains valid and active!
      }
    }

    // Also audit & clean up older unreferenced remnant files for this entity
    if (ownerId || entityId) {
      const effectiveOwner = ownerId || entityId;
      await this.cleanupEntityMediaHistory(
        entityType,
        entityId,
        // The family, not the bare key: passing only the primary is what made
        // the sweep below delete the thumbnail that had just been uploaded.
        Array.from(this.activeKeyFamily([newKey])),
        effectiveOwner,
      ).catch(() => {});
    }

    return result;
  }

  /**
   * The whole "media was replaced, tidy up after it" step, in one call.
   *
   * Every call site was repeating the same three-part guard before reaching
   * `handleMediaReplacement` — was this field even submitted, was there a
   * previous value, did it actually change — and then the same
   * `.catch(() => {})`. Seven copies of that across six services is exactly the
   * duplication that lets one of them quietly drift: miss the `!== undefined`
   * check and editing a display name deletes an avatar; miss the changed-check
   * and re-saving the same image deletes the image.
   *
   * Deliberately fire-and-forget and never throwing. It is called strictly
   * *after* the database update has succeeded, so a storage failure here must
   * leave the user's save intact — an orphaned file is a cost, a failed profile
   * update is a bug. Failures are logged by the methods underneath.
   *
   * `submitted` distinguishes "the caller did not touch this field" from "the
   * caller cleared it": only the latter should delete anything.
   */
  replaceEntityMedia(args: {
    entityType: ReplaceableEntityType;
    entityId: string;
    previous: string | null | undefined;
    next: string | null | undefined;
    ownerId?: string;
    submitted?: boolean;
  }): void {
    const { entityType, entityId, previous, next, ownerId } = args;
    const submitted = args.submitted !== false;

    if (!submitted) return;
    if (!previous) return;
    if (previous === next) return;

    void this.handleMediaReplacement(
      entityType,
      entityId,
      previous,
      next,
      ownerId,
    ).catch((err) => {
      this.logger.error(
        `Media replacement cleanup failed for ${entityType}/${entityId}: ${
          (err as Error)?.message || err
        }`,
      );
    });
  }

  /**
   * Audits and removes previous remnant files for the same entity and media type
   * that are no longer referenced or actively used anywhere.
   */
  async cleanupEntityMediaHistory(
    entityType: ReplaceableEntityType,
    entityId: string,
    activeKeys: string[],
    ownerId: string,
  ): Promise<CleanupResult> {
    const result: CleanupResult = {
      success: true,
      deletedKeys: [],
      skippedKeys: [],
      errors: [],
    };

    if (!ownerId) return result;

    const folders = this.getFoldersForEntityType(entityType);
    if (folders.length === 0) return result;

    try {
      // Candidate Media rows owned by this user/entity in any folder this
      // media type is uploaded to.
      const candidates = await this.prisma.media.findMany({
        where: {
          ownerId,
          OR: folders.map((folder) => ({
            objectKey: { startsWith: `${folder}/` },
          })),
          postId: null,
        },
        select: { objectKey: true },
      });

      // Expanded here as well as at the call site, so a caller that passes only
      // primary keys still cannot cause a live thumbnail to be swept.
      const active = this.activeKeyFamily(activeKeys);

      for (const candidate of candidates) {
        const key = candidate.objectKey;

        // Skip active keys
        if (active.has(key)) {
          result.skippedKeys.push({
            key,
            reason: 'Currently active media key',
          });
          continue;
        }

        // Skip protected assets
        if (this.isProtectedKey(key)) {
          result.skippedKeys.push({
            key,
            reason: 'Protected system/default asset',
          });
          continue;
        }

        // Check if referenced elsewhere
        const isReferenced = await this.isKeyReferencedInDb(key);
        if (isReferenced) {
          result.skippedKeys.push({
            key,
            reason: 'Referenced elsewhere in database',
          });
          continue;
        }

        // Confirmed unused -> delete from R2 and delete Media row
        try {
          await this.storageProvider.delete(key);
          await this.prisma.media.deleteMany({ where: { objectKey: key } });
          result.deletedKeys.push(key);
          this.logger.log(
            `Cleaned up historical unreferenced media: ${key} (owner: ${ownerId})`,
          );
        } catch (err: unknown) {
          result.errors.push({ key, error: errorMessage(err) });
        }
      }
    } catch (e: unknown) {
      this.logger.warn(
        `Historical media cleanup failed for owner ${ownerId}: ${errorMessage(e)}`,
      );
    }

    return result;
  }

  /**
   * Helper to clean up newly uploaded file if subsequent DB update fails.
   */
  async discardFailedNewUpload(
    newKeyOrUrl: string | null | undefined,
    userId?: string,
  ): Promise<boolean> {
    const key = this.extractStorageKey(newKeyOrUrl);
    if (!key || this.isProtectedKey(key)) return false;

    try {
      await this.storageProvider.delete(key);
      if (userId) {
        await this.prisma.media.deleteMany({
          where: { objectKey: key, ownerId: userId, postId: null },
        });
      } else {
        await this.prisma.media.deleteMany({
          where: { objectKey: key, postId: null },
        });
      }
      this.logger.log(`Discarded failed new upload from R2: ${key}`);
      return true;
    } catch (err: unknown) {
      this.logger.warn(
        `Failed to discard unattached upload ${key}: ${errorMessage(err)}`,
      );
      return false;
    }
  }

  /**
   * Dedicated permanent deletion of a storage object and its Media database record.
   * Ensures that the database Media row is removed ONLY AFTER physical R2 deletion succeeds.
   * If R2 deletion fails, the Media row is preserved so the cleanup can be retried.
   */
  async deletePermanently(
    keyOrUrl: string | null | undefined,
    excludeScope?: { entityType: ReplaceableEntityType; entityId: string },
  ): Promise<{
    success: boolean;
    key?: string;
    error?: string;
    skipped?: boolean;
    reason?: string;
  }> {
    const key = this.extractStorageKey(keyOrUrl);
    if (!key) {
      return {
        success: false,
        skipped: true,
        reason: 'Invalid or external key',
      };
    }

    if (this.isProtectedKey(key)) {
      this.logger.log(`deletePermanently: skipping protected key ${key}`);
      return {
        success: false,
        skipped: true,
        reason: 'Protected platform asset',
      };
    }

    const isReferenced = await this.isKeyReferencedInDb(key, excludeScope);
    if (isReferenced) {
      this.logger.log(
        `deletePermanently: key ${key} is still referenced elsewhere in DB`,
      );
      return {
        success: false,
        skipped: true,
        reason: 'Referenced elsewhere in DB',
      };
    }

    try {
      const deleted = await this.storageProvider.delete(key);
      if (deleted) {
        await this.prisma.media
          .deleteMany({ where: { objectKey: key } })
          .catch(() => {});
        this.logger.log(
          `deletePermanently: successfully deleted ${key} from R2 and DB`,
        );
        return { success: true, key };
      } else {
        this.logger.warn(
          `deletePermanently: storage provider delete returned false for ${key}`,
        );
        return {
          success: false,
          key,
          error: 'Storage provider delete returned false',
        };
      }
    } catch (err: unknown) {
      this.logger.error(
        `deletePermanently: failed to delete ${key} from R2: ${errorMessage(err)}`,
      );
      return { success: false, key, error: errorMessage(err) };
    }
  }

  /**
   * Deletes multiple media objects permanently.
   */
  async deleteEntityMedia(
    keysOrUrls: (string | null | undefined)[],
  ): Promise<CleanupResult> {
    const result: CleanupResult = {
      success: true,
      deletedKeys: [],
      skippedKeys: [],
      errors: [],
    };

    for (const item of keysOrUrls) {
      const outcome = await this.deletePermanently(item);
      if (outcome.success && outcome.key) {
        result.deletedKeys.push(outcome.key);
      } else if (outcome.skipped && outcome.reason) {
        result.skippedKeys.push({
          key: outcome.key || String(item),
          reason: outcome.reason,
        });
      } else if (outcome.error) {
        result.errors.push({
          key: outcome.key || String(item),
          error: outcome.error,
        });
        result.success = false;
      }
    }

    return result;
  }

  /** Storage keys worth deleting: ours, not external, not platform assets. */
  private deletableKeys(keysOrUrls: (string | null | undefined)[]): string[] {
    return [
      ...new Set(
        keysOrUrls
          .map((k) => this.extractStorageKey(k))
          .filter((k): k is string => Boolean(k && !this.isProtectedKey(k))),
      ),
    ];
  }

  /**
   * Records storage objects that must be deleted, durably (ID-4).
   *
   * Pass the transaction that deletes the rows pointing at them: then either
   * both happen or neither, and no restart in between can lose the keys. A
   * key already waiting is left as it is. Returns the keys recorded, for
   * `drainSoon` once the transaction has committed.
   */
  async recordPendingDeletions(
    keysOrUrls: (string | null | undefined)[],
    writer: PendingDeletionWriter = this.prisma,
  ): Promise<string[]> {
    const keys = this.deletableKeys(keysOrUrls);
    if (keys.length === 0) return [];
    await writer.pendingStorageDeletion.createMany({
      data: keys.map((objectKey) => ({ objectKey })),
      skipDuplicates: true,
    });
    return keys;
  }

  /**
   * Deletes these recorded keys now, in the background. Anything it cannot
   * finish stays recorded for the sweep.
   */
  drainSoon(keys: string[]): void {
    if (keys.length === 0) return;
    setImmediate(() =>
      detach('pending storage deletions', () =>
        this.drainPendingDeletions(keys),
      ),
    );
  }

  /**
   * Deletes owed objects, then forgets each one whose object is gone or is
   * still in use elsewhere (then it was never ours to delete). A failure keeps
   * the row and pushes its next attempt back; nothing is ever given up on,
   * because the owner asked for it to be gone. Safe to run on two replicas at
   * once: deleting an object that is already gone is not an error.
   *
   * With `onlyKeys`, just those rows whatever their schedule (the drain right
   * after a delete); otherwise up to DRAIN_BATCH rows that are due.
   */
  async drainPendingDeletions(
    onlyKeys?: string[],
  ): Promise<{ done: number; failed: number }> {
    const due = await this.prisma.pendingStorageDeletion.findMany({
      where: onlyKeys
        ? { objectKey: { in: onlyKeys } }
        : { nextAttemptAt: { lte: new Date() } },
      orderBy: { nextAttemptAt: 'asc' },
      take: MediaCleanupService.DRAIN_BATCH,
      select: { objectKey: true, attempts: true },
    });

    let done = 0;
    let failed = 0;
    for (const row of due) {
      const outcome = await this.deletePermanently(row.objectKey);
      if (outcome.success || outcome.skipped) {
        await this.prisma.pendingStorageDeletion.deleteMany({
          where: { objectKey: row.objectKey },
        });
        done += 1;
        continue;
      }
      const attempts = row.attempts + 1;
      await this.prisma.pendingStorageDeletion.updateMany({
        where: { objectKey: row.objectKey },
        data: {
          attempts,
          lastError: (outcome.error ?? 'unknown').slice(0, 500),
          nextAttemptAt: new Date(
            Date.now() + pendingDeletionRetryDelayMs(attempts),
          ),
        },
      });
      failed += 1;
    }
    if (failed > 0) {
      this.logger.warn(
        `pending storage deletions: ${failed} of ${due.length} failed, kept for retry`,
      );
    }
    return { done, failed };
  }

  /**
   * Deletes uploads nobody used: a post composer or a chat closed, or the app
   * killed, mid-upload or before sending. The one case a client cannot clean
   * up after itself.
   *
   * Covers `posts/` and the conversation folders (`chat/`, `messages/`,
   * `voice/`). "In use" is exact for both: a post sets the row's `postId`, and
   * a message links the row it carries (`Message.attachmentMediaId`, set on
   * every send and filled in for older messages by migration 48).
   *
   * A candidate is a user's row in those folders, older than the grace
   * period, that no post and no message links; a thumbnail whose original is
   * linked is excluded in the query, so live thumbnails are never revisited.
   * Each candidate is then checked against every reference the app knows
   * (`isKeyReferencedInDb`), and a chat file also against message text, which
   * catches a message written by an older server that did not link it: such
   * a message is linked on the spot (so it is never a candidate again), and
   * the file kept. Its row is deleted ONLY while still unlinked, which is the
   * claim: a post or send that reaches it afterwards finds no row and fails
   * cleanly instead of pointing at a deleted file. The object goes through
   * the durable deletion queue, retried until gone.
   *
   * Walks candidates oldest first by (createdAt, id), so one that must be
   * kept never holds the others back.
   */
  async sweepUnattachedUploads(
    now: Date = new Date(),
  ): Promise<{ swept: string[]; linked: number }> {
    const cutoff = new Date(now.getTime() - UNATTACHED_UPLOAD_GRACE_MS);
    const originals = [
      'webp',
      'jpg',
      'jpeg',
      'png',
      'gif',
      'mp4',
      'webm',
      'mov',
    ];
    const swept: string[] = [];
    let linked = 0;
    let after: { createdAt: Date; id: string } | null = null;

    for (let page = 0; page < MediaCleanupService.UNATTACHED_PAGES; page++) {
      const cursor: { createdAt: Date; id: string } | null = after;
      const rows: { id: string; objectKey: string; createdAt: Date }[] =
        await this.prisma.$queryRaw(Prisma.sql`
        SELECT m."id", m."objectKey", m."createdAt"
        FROM "Media" m
        WHERE (m."objectKey" LIKE 'posts/%'
            OR m."objectKey" LIKE 'chat/%'
            OR m."objectKey" LIKE 'messages/%'
            OR m."objectKey" LIKE 'voice/%')
          AND m."postId" IS NULL
          AND m."ownerId" IS NOT NULL
          AND m."createdAt" < ${cutoff}
          AND NOT EXISTS (
            SELECT 1 FROM "Message" x WHERE x."attachmentMediaId" = m."id"
          )
          AND NOT EXISTS (
            SELECT 1 FROM "Media" b
            WHERE m."objectKey" ~ '_thumb\.[A-Za-z0-9]+$'
              AND b."objectKey" IN (${Prisma.join(
                originals.map(
                  (ext) =>
                    Prisma.sql`regexp_replace(m."objectKey", '_thumb\.[A-Za-z0-9]+$', '') || ${'.' + ext}`,
                ),
              )})
              AND (
                b."postId" IS NOT NULL
                OR EXISTS (
                  SELECT 1 FROM "Message" y WHERE y."attachmentMediaId" = b."id"
                )
              )
          )
          ${
            cursor
              ? Prisma.sql`AND (m."createdAt", m."id") > (${cursor.createdAt}, ${cursor.id})`
              : Prisma.empty
          }
        ORDER BY m."createdAt" ASC, m."id" ASC
        LIMIT ${MediaCleanupService.UNATTACHED_BATCH}
      `);
      if (rows.length === 0) break;
      const last = rows[rows.length - 1];
      after = { createdAt: last.createdAt, id: last.id };

      for (const row of rows) {
        try {
          const outcome = await this.sweepOneUnattached(row, cutoff);
          if (outcome === 'swept') swept.push(row.objectKey);
          if (outcome === 'linked') linked += 1;
        } catch (err) {
          this.logger.warn(
            `unattached upload sweep: kept ${row.objectKey}: ${errorMessage(err)}`,
          );
        }
      }
      if (rows.length < MediaCleanupService.UNATTACHED_BATCH) break;
    }

    if (swept.length > 0 || linked > 0) {
      this.logger.log(
        `unattached upload sweep: removed ${swept.length} abandoned upload(s), linked ${linked} older message(s)`,
      );
    }
    return { swept, linked };
  }

  /** One candidate: kept, linked to the message that names it, or swept. */
  private async sweepOneUnattached(
    row: { id: string; objectKey: string },
    cutoff: Date,
  ): Promise<'kept' | 'linked' | 'swept'> {
    const { id, objectKey } = row;
    if (this.isProtectedKey(objectKey)) return 'kept';
    if (await this.isKeyReferencedInDb(objectKey)) return 'kept';

    if (!objectKey.startsWith('posts/')) {
      const named = await this.messagesNaming(objectKey);
      if (named.length > 0) {
        const isThumb = /_thumb\.[A-Za-z0-9]+$/i.test(objectKey);
        if (!isThumb) {
          const healed = await this.prisma.message.updateMany({
            where: { id: { in: named }, attachmentMediaId: null },
            data: { attachmentMediaId: id },
          });
          if (healed.count > 0) return 'linked';
        }
        return 'kept';
      }
    }

    const keys = await this.prisma.$transaction(async (tx) => {
      const claimed = await tx.media.deleteMany({
        where: {
          id,
          postId: null,
          createdAt: { lt: cutoff },
          messageAttachments: { none: {} },
        },
      });
      if (claimed.count === 0) return [];
      return this.recordPendingDeletions([objectKey], tx);
    });
    if (keys.length === 0) return 'kept';
    this.drainSoon(keys);
    return 'swept';
  }

  /**
   * Messages whose text names this file: as their attachment (`mediaUrl`, by
   * the key without its extension, so a video's `_thumb.webp` matches its
   * `.mp4`) or as their thumbnail (`thumbnailUrl`). The trailing dot keeps
   * the match from running past the id into another key.
   */
  private async messagesNaming(objectKey: string): Promise<string[]> {
    const base = objectKey
      .replace(/_thumb\.[A-Za-z0-9]+$/i, '.')
      .replace(/\.[A-Za-z0-9]+$/, '.');
    const rows = await this.prisma.message.findMany({
      where: {
        OR: [
          { payload: { path: ['mediaUrl'], string_contains: base } },
          { payload: { path: ['thumbnailUrl'], string_contains: objectKey } },
        ],
      },
      select: { id: true },
      take: 50,
    });
    return rows.map((r) => r.id);
  }

  /** One abandoned-upload pass, on one replica at a time. Never throws. */
  private async sweepUnattachedOnOneReplica(): Promise<void> {
    try {
      await runOnOneReplica(
        this.redis,
        'media:unattached-uploads',
        MediaCleanupService.UNATTACHED_LOCK_TTL_MS,
        () => this.sweepUnattachedUploads(),
      );
    } catch (err) {
      this.logger.error(`unattached upload sweep failed: ${errorMessage(err)}`);
    }
  }

  /** One sweep pass, on one replica at a time. Never throws: it runs from a timer. */
  private async drainOnOneReplica(): Promise<void> {
    try {
      await runOnOneReplica(
        this.redis,
        'media:pending-deletions',
        MediaCleanupService.DRAIN_LOCK_TTL_MS,
        () => this.drainPendingDeletions(),
      );
    } catch (err) {
      this.logger.error(
        `pending storage deletions sweep failed: ${errorMessage(err)}`,
      );
    }
  }

  /**
   * Deletes storage objects whose rows the caller has already deleted (a
   * post, a community, an event).
   *
   * Records them first, so a restart or a storage outage cannot lose them,
   * then deletes them in the background; whatever fails is retried by the
   * sweep. Only if they cannot even be recorded does it fall back to three
   * attempts in this process, as it always used to.
   */
  async queueMediaDeletion(
    keysOrUrls: (string | null | undefined)[],
  ): Promise<void> {
    // Callers `void` this, so nothing below may reject.
    let keys: string[];
    try {
      keys = this.deletableKeys(keysOrUrls);
    } catch (err) {
      this.logger.error(`queueMediaDeletion: bad keys: ${errorMessage(err)}`);
      return;
    }
    if (keys.length === 0) return;
    try {
      this.drainSoon(await this.recordPendingDeletions(keys));
    } catch (err) {
      this.logger.warn(
        `queueMediaDeletion: could not record deletes (${errorMessage(err)}); trying in process`,
      );
      this.scheduleMediaDeletion(keys);
    }
  }

  /** The old in-process retry, kept only for keys that could not be recorded. */
  private scheduleMediaDeletion(validKeys: string[]): void {
    setImmediate(() =>
      detach('media cleanup sweep', async () => {
        let pending = [...validKeys];
        for (let attempt = 1; attempt <= 3 && pending.length > 0; attempt++) {
          const nextPending: string[] = [];
          for (const key of pending) {
            const res = await this.deletePermanently(key);
            if (!res.success && !res.skipped) {
              nextPending.push(key);
            }
          }
          pending = nextPending;
          if (pending.length > 0 && attempt < 3) {
            const delayMs = attempt * 2000;
            await new Promise((r) => setTimeout(r, delayMs));
          }
        }
        if (pending.length > 0) {
          this.logger.error(
            `queueMediaDeletion: exhausted retries for ${pending.length} media keys, which were never recorded: ${pending.join(', ')}`,
          );
        }
      }),
    );
  }

  /**
   * Every storage folder a given media type actually lands in.
   *
   * Deliberately a list, because two of these have more than one and the
   * single-folder version quietly did nothing for them: a group avatar is
   * uploaded to `avatars/` (the chat details panel) while this returned
   * `groups/`, and a community avatar goes to `communities/` from the create
   * dialog but `community-icons/` from the editor. The historical sweep looked
   * in a folder those files were never in, so it always found nothing.
   *
   * Widening the sweep is only safe because `isKeyReferencedInDb` is the thing
   * that decides deletion, and it now resolves a thumbnail to its base — so a
   * group-avatar replacement scanning `avatars/` cannot take the owner's
   * profile picture, or its thumbnail, with it.
   */
  private getFoldersForEntityType(type: ReplaceableEntityType): string[] {
    switch (type) {
      case 'USER_AVATAR':
        return ['avatars'];
      case 'USER_COVER':
        return ['profile-covers'];
      case 'COMMUNITY_AVATAR':
        return ['community-icons', 'communities'];
      case 'COMMUNITY_COVER':
        return ['community-covers', 'communities'];
      case 'GROUP_AVATAR':
        return ['groups', 'avatars'];
      case 'ACTIVITY_COVER':
        return ['activities'];
      case 'CAMPUS_EVENT_POSTER':
        return ['events'];
      case 'COLLEGE_LOGO':
      case 'COLLEGE_BANNER':
        return ['colleges'];
      default:
        return [];
    }
  }
}

/** Third-party media hosts; each matches itself and its subdomains. */
const EXTERNAL_MEDIA_HOSTS = [
  'images.unsplash.com',
  'giphy.com',
  'avatars.githubusercontent.com',
  'googleusercontent.com',
  'api.dicebear.com',
];

function isExternalMediaUrl(value: string): boolean {
  if (!/^https?:\/\//i.test(value)) return false;
  let host: string;
  try {
    host = new URL(value).hostname.toLowerCase();
  } catch {
    return false;
  }
  return EXTERNAL_MEDIA_HOSTS.some(
    (domain) => host === domain || host.endsWith(`.${domain}`),
  );
}
