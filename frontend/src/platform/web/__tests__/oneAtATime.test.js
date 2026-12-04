import { afterEach, describe, expect, it, vi } from 'vitest';
import { oneAtATime } from '../oneAtATime';

describe('oneAtATime', () => {
  afterEach(() => { vi.unstubAllGlobals(); vi.useRealTimers(); });

  it('runs straight away where the browser has no locks', async () => {
    vi.stubGlobal('navigator', {});
    expect(await oneAtATime(async () => 'ran')).toBe('ran');
  });

  it('runs once inside the lock, and passes its failure on', async () => {
    vi.stubGlobal('navigator', { locks: { request: (_n, _o, run) => run() } });
    const run = vi.fn(async () => { throw new Error('offline'); });
    await expect(oneAtATime(run)).rejects.toThrow('offline');
    expect(run).toHaveBeenCalledTimes(1);
  });

  it('does not wait for ever on a tab that never lets go', async () => {
    vi.useFakeTimers();
    vi.stubGlobal('navigator', {
      locks: {
        request: (_n, { signal }) => new Promise((_resolve, reject) => {
          signal.addEventListener('abort', () => reject(signal.reason));
        }),
      },
    });
    const result = oneAtATime(async () => 'ran');
    await vi.advanceTimersByTimeAsync(10_000);
    expect(await result).toBe('ran');
  });
});
