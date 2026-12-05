import { plainToInstance } from 'class-transformer';
import { validateSync } from 'class-validator';
import { UsersService } from './users.service';
import { clearAuthSyncCache } from '../auth/auth.service';
import {
  INTRODUCTION_SLIDES,
  INTRODUCTION_VERSION,
  IntroductionCompleteDto,
  IntroductionProgressDto,
} from './introduction';

jest.mock('../auth/auth.service', () => ({ clearAuthSyncCache: jest.fn() }));

interface Row {
  introVersion: number;
  introStep: number;
}

/** One account's row, with the `introVersion < x` filter the service relies on. */
function build(row: Row) {
  const updateMany = jest.fn(
    (args: {
      where: { id: string; introVersion: { lt: number } };
      data: Partial<Row>;
    }) => {
      const matches = row.introVersion < args.where.introVersion.lt;
      if (matches) Object.assign(row, args.data);
      return Promise.resolve({ count: matches ? 1 : 0 });
    },
  );
  const findUniqueOrThrow = jest.fn(() => Promise.resolve({ ...row }));
  const service = Object.create(UsersService.prototype) as UsersService;
  Object.assign(service, {
    prisma: { user: { updateMany, findUniqueOrThrow } },
  });
  return service;
}

describe('UsersService: the product introduction', () => {
  beforeEach(() => jest.clearAllMocks());

  it('an existing account starts with nothing finished, and finishing sticks', async () => {
    const service = build({ introVersion: 0, introStep: 0 });

    await expect(
      service.saveIntroductionStep('u1', { version: 1, step: 3 }),
    ).resolves.toEqual({
      version: INTRODUCTION_VERSION,
      completedVersion: 0,
      step: 3,
    });
    await expect(service.completeIntroduction('u1', 1)).resolves.toEqual({
      version: INTRODUCTION_VERSION,
      completedVersion: 1,
      step: 0,
    });
    expect(clearAuthSyncCache).toHaveBeenCalledTimes(2);
  });

  it('an older app finishing its own version never undoes a newer one', async () => {
    const service = build({ introVersion: 2, introStep: 0 });
    const status = await service.completeIntroduction('u1', 1);
    expect(status.completedVersion).toBe(2);
    expect(clearAuthSyncCache).not.toHaveBeenCalled();
  });

  it('late progress cannot reopen a finished introduction', async () => {
    const service = build({ introVersion: 1, introStep: 0 });
    const status = await service.saveIntroductionStep('u1', {
      version: 1,
      step: 2,
    });
    expect(status).toMatchObject({ completedVersion: 1, step: 0 });
  });
});

describe('introduction request bodies', () => {
  const errors = <T extends object>(type: new () => T, body: object) =>
    validateSync(plainToInstance(type, body)).length;

  it('accepts only versions and slides that exist', () => {
    const version = INTRODUCTION_VERSION;
    expect(errors(IntroductionCompleteDto, { version })).toBe(0);
    for (const bad of [0, version + 1, 1.5, '1', undefined]) {
      expect(errors(IntroductionCompleteDto, { version: bad })).toBe(1);
    }
    expect(errors(IntroductionProgressDto, { version, step: 4 })).toBe(0);
    for (const step of [-1, INTRODUCTION_SLIDES, undefined]) {
      expect(errors(IntroductionProgressDto, { version, step })).toBe(1);
    }
  });
});
