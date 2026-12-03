import type { Prisma } from '@prisma/client';
import { assertMaySendInviteCard } from './contact-policy';

describe('assertMaySendInviteCard', () => {
  const queryRaw = jest.fn(() => Promise.resolve([]));
  const db = { $queryRaw: queryRaw } as unknown as Prisma.TransactionClient;

  beforeEach(() => queryRaw.mockClear());

  it.each([
    ['an ordinary message', { type: 'DM' }, false, 0],
    ['an invite card', { type: 'DM' }, true, 1],
    ['an invite card in a group chat', { type: 'GROUP' }, true, 0],
    ['Instant Match', { type: 'DM', isInstantMatch: true }, true, 0],
  ])('%s', async (_name, conv, invite, queries) => {
    await assertMaySendInviteCard(db, conv, 'me', ['them'], invite);
    expect(queryRaw).toHaveBeenCalledTimes(queries);
  });
});
