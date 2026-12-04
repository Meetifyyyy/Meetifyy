import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  __resetBanner,
  bannerDismiss,
  bannerDismissForPath,
  bannerDismissNow,
  bannerFinish,
  bannerHold,
  bannerMarkShown,
  bannerNotify,
  bannerPause,
  bannerQueuedCount,
  bannerRelease,
  bannerResume,
  bannerSnapshot,
  bannerSubscribe,
  MAX_QUEUED,
  MAX_VISIBLE,
} from '../bannerStore';

const content = (title, body = 'hi') => ({ variant: 'person', title, body });
const titles = () => bannerSnapshot().items.map((i) => i.content.title);

describe('notification banner', () => {
  beforeEach(() => { vi.useFakeTimers(); __resetBanner(); });
  afterEach(() => { vi.useRealTimers(); });

  it('stacks simultaneous notifications newest first', () => {
    bannerNotify({ content: content('A') });
    bannerNotify({ content: content('B') });
    expect(titles()).toEqual(['B', 'A']);
  });

  it('beyond three, the rest wait their turn instead of pushing rows out', () => {
    ['A', 'B', 'C', 'D', 'E'].forEach((t) => bannerNotify({ content: content(t) }));
    expect(MAX_VISIBLE).toBe(3);
    expect(titles()).toEqual(['C', 'B', 'A']);
    expect(bannerQueuedCount()).toBe(2);
  });

  it('a row leaving lets the oldest waiting one in at the top, in arrival order', () => {
    bannerMarkShown();
    ['A', 'B', 'C', 'D', 'E'].forEach((t) => bannerNotify({ content: content(t) }));
    vi.advanceTimersByTime(3500); // A, B and C share a clock and leave together
    expect(titles()).toEqual(['E', 'D']);
    expect(bannerQueuedCount()).toBe(0);
    vi.advanceTimersByTime(3500);
    expect(bannerSnapshot().closing).toBe(true);
    expect(titles()).toEqual(['E']);
  });

  it('ten at once: every one is shown, three at a time, none twice and none lost', () => {
    bannerMarkShown();
    const seen = new Set();
    const order = [];
    bannerSubscribe(() => bannerSnapshot().items.forEach((i) => {
      if (!seen.has(i.content.title)) { seen.add(i.content.title); order.push(i.content.title); }
    }));
    const all = Array.from({ length: 10 }, (_, n) => `N${n}`);
    all.forEach((t) => bannerNotify({ content: content(t) }));
    for (let t = 0; t < 40 && !bannerSnapshot().closing; t += 1) {
      expect(bannerSnapshot().items.length).toBeLessThanOrEqual(MAX_VISIBLE);
      const keys = bannerSnapshot().items.map((i) => i.key);
      expect(new Set(keys).size).toBe(keys.length);
      vi.advanceTimersByTime(500);
    }
    expect(order).toEqual(all);
    expect(bannerSnapshot().closing).toBe(true);
  });

  it('a flood keeps only the newest waiting ones', () => {
    Array.from({ length: MAX_VISIBLE + MAX_QUEUED + 5 }, (_, n) => bannerNotify({ content: content(`N${n}`) }));
    expect(bannerQueuedCount()).toBe(MAX_QUEUED);
    expect(titles()).toEqual(['N2', 'N1', 'N0']);
  });

  it('the last row expiring with others waiting is replaced, not collapsed', () => {
    bannerMarkShown();
    bannerNotify({ content: content('A') });
    vi.advanceTimersByTime(1000);
    bannerHold('press'); // nothing promoted while held...
    bannerNotify({ content: content('B') });
    expect(titles()).toEqual(['A']);
    bannerRelease('press'); // ...and it enters once released
    expect(titles()).toEqual(['B', 'A']);
    vi.advanceTimersByTime(2500);
    expect(titles()).toEqual(['B']);
    bannerHold('split');
    ['C', 'D', 'E'].forEach((t) => bannerNotify({ content: content(t) }));
    expect(titles()).toEqual(['B']);
    vi.advanceTimersByTime(1000);
    // B's time ran out while held: an empty banner is never held back.
    expect(bannerSnapshot().closing).toBe(false);
    expect(titles()).toEqual(['C']);
    bannerRelease('split');
    expect(titles()).toEqual(['E', 'D', 'C']);
  });

  it('a new message for a waiting chat merges into its queued item', () => {
    ['A', 'B', 'C'].forEach((t) => bannerNotify({ content: content(t) }));
    bannerNotify({ groupKey: 'c1', content: content('Asha', 'one') });
    bannerNotify({ groupKey: 'c1', content: content('Asha', 'two') });
    expect(bannerQueuedCount()).toBe(1);
    bannerDismissNow(bannerSnapshot().items[2].key);
    const row = bannerSnapshot().items[0];
    expect(row.content.body).toBe('two');
    expect(row.count).toBe(2);
  });

  it('dismissing a chat clears its waiting items too', () => {
    ['A', 'B', 'C'].forEach((t) => bannerNotify({ content: content(t) }));
    bannerNotify({ groupKey: 'c1', relevantPath: '/messages/c1', content: content('Asha') });
    bannerDismissForPath('/messages/c1');
    expect(bannerQueuedCount()).toBe(0);
    bannerNotify({ groupKey: 'c2', content: content('Ravi') });
    bannerDismiss('c2');
    expect(bannerQueuedCount()).toBe(0);
  });

  it('swiping a row away promotes the next one; swiping the last empties the banner', () => {
    ['A', 'B', 'C', 'D'].forEach((t) => bannerNotify({ content: content(t) }));
    bannerDismissNow(bannerSnapshot().items[1].key); // B, the middle row
    expect(titles()).toEqual(['D', 'C', 'A']);
  });

  it('a hold leaves updates in place alone', () => {
    bannerNotify({ groupKey: 'c1', content: content('Asha', 'one') });
    bannerHold('press');
    bannerNotify({ groupKey: 'c1', content: content('Asha', 'two') });
    expect(bannerSnapshot().items[0].content.body).toBe('two');
    bannerRelease('press');
  });

  it('clocks start only once the banner has expanded', () => {
    bannerNotify({ content: content('A') });
    vi.advanceTimersByTime(10_000);
    expect(titles()).toEqual(['A']);
    bannerMarkShown();
    vi.advanceTimersByTime(3499);
    expect(bannerSnapshot().closing).toBe(false);
    vi.advanceTimersByTime(1);
    expect(bannerSnapshot().closing).toBe(true);
    // The last row stays so the banner can collapse with content in it.
    expect(titles()).toEqual(['A']);
    bannerFinish();
    expect(titles()).toEqual([]);
  });

  it('each row leaves on its own clock', () => {
    bannerMarkShown();
    bannerNotify({ content: content('A'), priority: 'normal' });
    vi.advanceTimersByTime(2000);
    bannerNotify({ content: content('B'), priority: 'message' });
    vi.advanceTimersByTime(1500);
    expect(titles()).toEqual(['B']);
    vi.advanceTimersByTime(3000);
    expect(bannerSnapshot().closing).toBe(true);
  });

  it('a new message from a visible chat updates its row and restarts its time', () => {
    bannerMarkShown();
    bannerNotify({ groupKey: 'c1', priority: 'message', content: content('Asha', 'one') });
    bannerNotify({ content: content('Other'), priority: 'important' });
    vi.advanceTimersByTime(4000);
    bannerNotify({ groupKey: 'c1', priority: 'message', content: content('Asha', 'two') });
    const row = bannerSnapshot().items.find((i) => i.groupKey === 'c1');
    expect(row.count).toBe(2);
    expect(row.content.body).toBe('two');
    expect(bannerSnapshot().items).toHaveLength(2);
    vi.advanceTimersByTime(4000);
    expect(titles()).toContain('Asha');
  });

  it('a notification arriving while the banner closes reopens it with the new one', () => {
    bannerMarkShown();
    bannerNotify({ content: content('A') });
    vi.advanceTimersByTime(3500);
    expect(bannerSnapshot().closing).toBe(true);
    bannerNotify({ content: content('B') });
    expect(bannerSnapshot().closing).toBe(false);
    expect(titles()).toEqual(['B']);
  });

  it('ignores the same event delivered twice', () => {
    bannerNotify({ id: 'm1', content: content('A') });
    bannerNotify({ id: 'm1', content: content('A') });
    expect(titles()).toEqual(['A']);
  });

  it('pauses while pressed or hovered and never closes under the finger', () => {
    bannerMarkShown();
    bannerNotify({ content: content('A') });
    vi.advanceTimersByTime(3000);
    bannerPause('press');
    vi.advanceTimersByTime(20_000);
    expect(bannerSnapshot().closing).toBe(false);
    bannerResume('press');
    vi.advanceTimersByTime(1199);
    expect(bannerSnapshot().closing).toBe(false);
    vi.advanceTimersByTime(1);
    expect(bannerSnapshot().closing).toBe(true);
  });

  it('a background pause outlives the banner it started on', () => {
    bannerMarkShown();
    bannerNotify({ content: content('A') });
    bannerPause('hidden');
    bannerDismiss(bannerSnapshot().items[0].key);
    bannerFinish();
    bannerNotify({ content: content('B') });
    bannerMarkShown();
    vi.advanceTimersByTime(20_000);
    expect(bannerSnapshot().closing).toBe(false);
    bannerResume('hidden');
    vi.advanceTimersByTime(3500);
    expect(bannerSnapshot().closing).toBe(true);
  });

  it('sticky rows stay until dismissed', () => {
    bannerMarkShown();
    bannerNotify({ sticky: true, groupKey: 'call', content: content('Call') });
    vi.advanceTimersByTime(60_000);
    expect(bannerSnapshot().closing).toBe(false);
    bannerDismiss('call');
    expect(bannerSnapshot().closing).toBe(true);
  });

  it('a swipe removes the row at once', () => {
    bannerNotify({ content: content('A') });
    bannerNotify({ content: content('B') });
    bannerDismissNow(bannerSnapshot().items[0].key);
    expect(titles()).toEqual(['A']);
    bannerDismissNow(bannerSnapshot().items[0].key);
    expect(titles()).toEqual([]);
    expect(bannerSnapshot().closing).toBe(false);
  });

  it('opening the chat removes its rows', () => {
    bannerNotify({ relevantPath: '/messages/c1', content: content('A') });
    bannerNotify({ relevantPath: '/messages/c2', content: content('B') });
    bannerDismissForPath('/messages/c1');
    expect(titles()).toEqual(['B']);
  });
});
