import { describe, it, expect } from 'vitest';
import { QueryClient } from '@tanstack/react-query';
import { historyBehindPreview, cacheKeysForMessage } from '../messageSync';
import { appendMessageToCache } from '../cacheUtils';

const history = (qc, key, messages) =>
  qc.setQueryData(['messages', key], { pages: [{ messages }], pageParams: [undefined] });

describe('historyBehindPreview', () => {
  it('is true when the list row shows a newer message the chat does not have', () => {
    const qc = new QueryClient();
    history(qc, 'pub-1', [{ id: 'm1', createdAt: '2026-11-18T09:00:00Z', status: 'sent' }]);
    const row = { id: 'pub-1', lastMessage: { id: 'm2', createdAt: '2026-11-18T09:01:00Z' } };
    expect(historyBehindPreview(qc, 'pub-1', row)).toBe(true);
  });

  it('is false once the chat holds that message', () => {
    const qc = new QueryClient();
    history(qc, 'pub-1', [{ id: 'm2', createdAt: '2026-11-18T09:01:00Z' }]);
    expect(historyBehindPreview(qc, 'pub-1', { lastMessage: { id: 'm2', createdAt: '2026-11-18T09:01:00Z' } })).toBe(false);
  });

  it('is false for a row message older than the newest in the chat (e.g. a delete-for-me fallback)', () => {
    const qc = new QueryClient();
    history(qc, 'pub-1', [{ id: 'm3', createdAt: '2026-11-18T09:05:00Z' }]);
    expect(historyBehindPreview(qc, 'pub-1', { lastMessage: { id: 'm2', createdAt: '2026-11-18T09:01:00Z' } })).toBe(false);
  });

  it('ignores unconfirmed bubbles when judging how new the chat is', () => {
    const qc = new QueryClient();
    history(qc, 'pub-1', [
      { id: 'm1', createdAt: '2026-11-18T09:00:00Z', status: 'sent' },
      { clientId: 'c-9', createdAt: '2026-11-18T09:10:00Z', status: 'sending' },
    ]);
    expect(historyBehindPreview(qc, 'pub-1', { lastMessage: { id: 'm2', createdAt: '2026-11-18T09:01:00Z' } })).toBe(true);
  });

  it('matches the row message by client id (the sender’s own confirmed bubble)', () => {
    const qc = new QueryClient();
    history(qc, 'pub-1', [{ id: 'm5', clientId: 'c-5', createdAt: '2026-11-18T09:00:00Z' }]);
    expect(historyBehindPreview(qc, 'pub-1', { lastMessage: { id: 'm5x', clientId: 'c-5', createdAt: '2026-11-18T09:01:00Z' } })).toBe(false);
  });

  it('is false with no cached history (the first fetch is coming) or an optimistic preview', () => {
    const qc = new QueryClient();
    expect(historyBehindPreview(qc, 'pub-1', { lastMessage: { id: 'm2', createdAt: '2026-11-18T09:01:00Z' } })).toBe(false);
    history(qc, 'pub-1', []);
    expect(historyBehindPreview(qc, 'pub-1', { lastMessage: { id: 'm2', createdAt: 'x', isOptimistic: true } })).toBe(false);
  });
});

describe('cacheKeysForMessage', () => {
  it('adds every alias the conversation list knows for the chat', () => {
    const qc = new QueryClient();
    qc.setQueryData(['conversations'], [{ id: 'pub-1', publicId: 'pub-1', internalId: 'int-1', otherUser: { username: 'alice', id: 'u-a' } }]);
    const keys = cacheKeysForMessage(qc, { conversationId: 'int-1', internalId: 'int-1' });
    expect(keys).toEqual(expect.arrayContaining(['int-1', 'pub-1', 'alice']));
  });
});

describe('appendMessageToCache identity', () => {
  it('keeps two different messages with the same text apart', () => {
    // A pending "ok" and a confirmed "ok" from another of the sender's
    // devices used to be merged by text, and one of them vanished.
    const qc = new QueryClient();
    history(qc, 'c1', [{ clientId: 'c-a', text: 'ok', senderId: 'me', status: 'sending', createdAt: '2026-11-18T09:00:00Z' }]);
    appendMessageToCache(qc, 'c1', { id: 'm-b', clientId: 'c-b', text: 'ok', senderId: 'me', status: 'sent', createdAt: '2026-11-18T09:00:01Z' });
    const msgs = qc.getQueryData(['messages', 'c1']).pages[0].messages;
    expect(msgs.map((m) => m.clientId).sort()).toEqual(['c-a', 'c-b']);
  });

  it('confirms the pending bubble by client id', () => {
    const qc = new QueryClient();
    history(qc, 'c1', [{ clientId: 'c-a', text: 'ok', status: 'sending' }]);
    appendMessageToCache(qc, 'c1', { id: 'm-a', clientId: 'c-a', text: 'ok', status: 'sent' });
    const msgs = qc.getQueryData(['messages', 'c1']).pages[0].messages;
    expect(msgs).toHaveLength(1);
    expect(msgs[0]).toMatchObject({ id: 'm-a', status: 'sent' });
  });
});
