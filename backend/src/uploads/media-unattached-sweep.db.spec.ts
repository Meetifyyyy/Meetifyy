import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma/prisma.service';
import type { StorageProvider } from './providers/storage-provider.interface';
import {
  MediaCleanupService,
  UNATTACHED_UPLOAD_GRACE_MS,
} from './media-cleanup.service';

/**
 * The abandoned-upload sweep, against a real Postgres (its candidate query is
 * raw SQL): only a user's `posts/` uploads that no post took and that are
 * older than the grace period go, with their thumbnails; a live post's
 * thumbnail, a fresh upload, another folder and anything referenced elsewhere
 * stay; and a row attached while the sweep looks at it is never deleted.
 *
 * Needs a disposable database with every migration applied (the PGlite rig,
 * or a local Postgres), named in BOTH `DATABASE_URL` and
 * `MEDIA_TEST_DATABASE_URL`, on localhost. Skipped otherwise, so it can never
 * run against a shared database.
 */
const TEST_URL = process.env.MEDIA_TEST_DATABASE_URL ?? '';
const runnable =
  TEST_URL !== '' &&
  process.env.DATABASE_URL === TEST_URL &&
  /@(127\.0\.0\.1|localhost):\d+\//.test(TEST_URL);
const describeDb = runnable ? describe : describe.skip;

let seq = 0;
const hex = () => {
  seq += 1;
  return `${(Date.now() % 1e8).toString(16).padStart(8, '0')}${seq.toString(16).padStart(24, '0')}`;
};

describeDb('abandoned post uploads (database)', () => {
  let prisma: PrismaService;
  let service: MediaCleanupService;
  const deleted: string[] = [];
  const storage = {
    delete: jest.fn((key: string) => {
      deleted.push(key);
      return Promise.resolve(true);
    }),
  } as unknown as StorageProvider;

  const now = new Date();
  const old = new Date(now.getTime() - UNATTACHED_UPLOAD_GRACE_MS - 60_000);
  const fresh = new Date(now.getTime() - 60_000);
  let owner = '';

  const media = async (
    objectKey: string,
    opts: { createdAt?: Date; postId?: string; ownerId?: string | null } = {},
  ) =>
    prisma.media.create({
      data: {
        objectKey,
        storageKey: objectKey,
        ownerId: opts.ownerId === undefined ? owner : opts.ownerId,
        postId: opts.postId ?? null,
        createdAt: opts.createdAt ?? old,
      },
    });
  const exists = async (objectKey: string) =>
    (await prisma.media.count({ where: { objectKey } })) === 1;

  /** Runs a sweep, then the deletion queue it fed, as the timers would. */
  const sweep = async () => {
    const result = await service.sweepUnattachedUploads(now);
    await service.drainPendingDeletions(
      result.swept.flatMap((k) => service.variantKeysFor(k)),
    );
    await service.drainPendingDeletions(result.swept);
    return result.swept;
  };

  beforeAll(async () => {
    prisma = new PrismaService();
    await prisma.$connect();
    service = new MediaCleanupService(prisma, storage);
    owner = `00000000-0000-4000-8000-${hex().slice(-12)}`;
    await prisma.user.create({
      data: {
        id: owner,
        username: `u_${owner.slice(-8)}`,
        displayName: 'Uploader',
        email: `u_${owner.slice(-8)}@example.test`,
      },
    });
  });

  afterAll(async () => {
    await prisma.$disconnect();
  });

  beforeEach(() => {
    deleted.length = 0;
    (storage.delete as jest.Mock).mockClear();
  });

  it('removes an old upload nobody posted, with its thumbnail, row and file', async () => {
    const name = hex();
    await media(`posts/${name}.webp`);
    await media(`posts/${name}_thumb.webp`);

    const swept = await sweep();

    expect(swept).toEqual(
      expect.arrayContaining([
        `posts/${name}.webp`,
        `posts/${name}_thumb.webp`,
      ]),
    );
    expect(await exists(`posts/${name}.webp`)).toBe(false);
    expect(await exists(`posts/${name}_thumb.webp`)).toBe(false);
    expect(deleted).toEqual(
      expect.arrayContaining([
        `posts/${name}.webp`,
        `posts/${name}_thumb.webp`,
      ]),
    );
    expect(
      await prisma.pendingStorageDeletion.count({
        where: { objectKey: { contains: name } },
      }),
    ).toBe(0);
  });

  it('keeps a posted image and never even considers its thumbnail', async () => {
    const name = hex();
    const post = await prisma.post.create({
      data: { authorId: owner, text: 'Football at 7' },
    });
    await media(`posts/${name}.jpg`, { postId: post.id });
    await media(`posts/${name}_thumb.webp`);

    const swept = await sweep();

    expect(swept.filter((k) => k.includes(name))).toEqual([]);
    expect(await exists(`posts/${name}.jpg`)).toBe(true);
    expect(await exists(`posts/${name}_thumb.webp`)).toBe(true);
    expect(deleted.filter((k) => k.includes(name))).toEqual([]);
  });

  it('keeps an upload younger than the grace period (a composer still open)', async () => {
    const name = hex();
    await media(`posts/${name}.mp4`, { createdAt: fresh });
    await sweep();
    expect(await exists(`posts/${name}.mp4`)).toBe(true);
  });

  it('leaves other folders and platform assets alone', async () => {
    const a = hex();
    const b = hex();
    await media(`avatars/${a}.webp`);
    await media(`posts/${b}.webp`, { ownerId: null });
    await sweep();
    expect(await exists(`avatars/${a}.webp`)).toBe(true);
    expect(await exists(`posts/${b}.webp`)).toBe(true);
  });

  it('keeps a posts/ key that something else points at', async () => {
    const name = hex();
    await media(`posts/${name}.webp`);
    await prisma.user.update({
      where: { id: owner },
      data: { cover: `posts/${name}.webp` },
    });
    try {
      await sweep();
      expect(await exists(`posts/${name}.webp`)).toBe(true);
      expect(deleted).not.toContain(`posts/${name}.webp`);
    } finally {
      await prisma.user.update({ where: { id: owner }, data: { cover: null } });
    }
  });

  it('never deletes a row a post attached while the sweep was looking at it', async () => {
    const name = hex();
    const row = await media(`posts/${name}.webp`);
    const post = await prisma.post.create({
      data: { authorId: owner, text: 'Late post' },
    });
    const check = service.isKeyReferencedInDb.bind(service);
    const spy = jest
      .spyOn(service, 'isKeyReferencedInDb')
      .mockImplementation(async (key, scope) => {
        // The post lands between the reference check and the claim.
        if (key === row.objectKey) {
          await prisma.media.update({
            where: { id: row.id },
            data: { postId: post.id },
          });
          return false;
        }
        return check(key, scope);
      });
    try {
      const swept = await service.sweepUnattachedUploads(now);
      expect(swept.swept).not.toContain(row.objectKey);
      expect(await exists(row.objectKey)).toBe(true);
      expect(
        await prisma.pendingStorageDeletion.count({
          where: { objectKey: row.objectKey },
        }),
      ).toBe(0);
    } finally {
      spy.mockRestore();
    }
  });

  /** A group chat owned by the uploader; its id. */
  const chat = async () => {
    const id = `00000000-0000-4000-9000-${hex().slice(-12)}`;
    await prisma.conversation.create({
      data: {
        id,
        publicId: `g${id.slice(-10)}`,
        type: 'GROUP',
        name: 'Hostel B',
        ownerId: owner,
        participants: { create: [{ userId: owner, role: 'OWNER' }] },
      },
    });
    return id;
  };
  const message = async (
    conversationId: string,
    payload: Prisma.InputJsonObject,
    attachmentMediaId: string | null = null,
  ) =>
    prisma.message.create({
      data: {
        conversationId,
        senderId: owner,
        type: 'MEDIA',
        payload: payload,
        attachmentMediaId,
      },
    });

  it('removes a chat photo, video or voice note that was never sent', async () => {
    const [a, b, c] = [hex(), hex(), hex()];
    await media(`chat/${a}.webp`);
    await media(`chat/${a}_thumb.webp`);
    await media(`messages/${b}.mp4`);
    await media(`voice/${c}.webm`);

    await sweep();

    for (const key of [
      `chat/${a}.webp`,
      `chat/${a}_thumb.webp`,
      `messages/${b}.mp4`,
      `voice/${c}.webm`,
    ]) {
      expect(await exists(key)).toBe(false);
      expect(deleted).toContain(key);
    }
  });

  it('keeps a sent chat file and its poster, by the message link alone', async () => {
    const name = hex();
    const video = await media(`chat/${name}.mp4`);
    await media(`chat/${name}_thumb.webp`);
    const conv = await chat();
    // The text names a different address: only the link says it is in use.
    await message(conv, { mediaUrl: 'https://example.test/x.mp4' }, video.id);

    const swept = await sweep();

    expect(swept.filter((k) => k.includes(name))).toEqual([]);
    expect(await exists(`chat/${name}.mp4`)).toBe(true);
    expect(await exists(`chat/${name}_thumb.webp`)).toBe(true);
  });

  it('links, and keeps, a file an older server sent without linking', async () => {
    const name = hex();
    const row = await media(`chat/${name}.mp4`);
    await media(`chat/${name}_thumb.webp`);
    const conv = await chat();
    const msg = await message(conv, {
      mediaUrl: `/api/media/chat/${name}.mp4`,
      thumbnailUrl: `/api/media/chat/${name}_thumb.webp`,
    });

    const result = await service.sweepUnattachedUploads(now);
    await service.drainPendingDeletions(result.swept);

    expect(result.swept.filter((k) => k.includes(name))).toEqual([]);
    expect(await exists(`chat/${name}.mp4`)).toBe(true);
    expect(await exists(`chat/${name}_thumb.webp`)).toBe(true);
    const healed = await prisma.message.findUnique({ where: { id: msg.id } });
    expect(healed?.attachmentMediaId).toBe(row.id);
  });

  it('a message whose file is swept is never left pointing at it: deleting the row unlinks nothing live', async () => {
    const name = hex();
    await media(`chat/${name}.webp`);
    const conv = await chat();
    // A message that names a DIFFERENT file keeps the swept one unrelated.
    const other = await message(conv, {
      mediaUrl: `/api/media/chat/${hex()}.webp`,
    });
    await sweep();
    expect(await exists(`chat/${name}.webp`)).toBe(false);
    expect(
      (await prisma.message.findUnique({ where: { id: other.id } }))?.id,
    ).toBe(other.id);
  });

  it('migration 48 links every existing message by its media address, in each form', async () => {
    const conv = await chat();
    const forms = [
      (k: string) => `/api/media/${k}`,
      (k: string) => `https://api.meetifyy.app/api/media/${k}?v=2`,
      (k: string) => k,
      (k: string) => `https://pub-1234.r2.dev/${k}`,
    ];
    const pairs: { msg: string; media: string }[] = [];
    for (const form of forms) {
      const key = `chat/${hex()}.webp`;
      const row = await media(key, { createdAt: fresh });
      const msg = await message(conv, { mediaUrl: form(key) });
      pairs.push({ msg: msg.id, media: row.id });
    }
    const gif = await message(conv, {
      mediaUrl: 'https://media.giphy.com/x/giphy.gif',
    });
    const textOnly = await prisma.message.create({
      data: {
        conversationId: conv,
        senderId: owner,
        type: 'CHAT',
        payload: { text: 'hi' },
      },
    });

    const sql = readFileSync(
      join(
        __dirname,
        '../../prisma/migrations/00000000000048_link_message_attachments/migration.sql',
      ),
      'utf8',
    );
    await prisma.$executeRawUnsafe(sql);

    for (const { msg, media: mediaId } of pairs) {
      expect(
        (await prisma.message.findUnique({ where: { id: msg } }))
          ?.attachmentMediaId,
      ).toBe(mediaId);
    }
    expect(
      (await prisma.message.findUnique({ where: { id: gif.id } }))
        ?.attachmentMediaId,
    ).toBeNull();
    expect(
      (await prisma.message.findUnique({ where: { id: textOnly.id } }))
        ?.attachmentMediaId,
    ).toBeNull();
  });
});
