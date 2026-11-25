/** @vitest-environment jsdom */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act, cleanup, fireEvent, render } from '@testing-library/react';

/*
 * A video attached in the composer (the grid has `onRemove` and no viewer):
 * a tap starts it, the next tap pauses it, the next plays it again. Before,
 * the second tap paused it and tried to open a viewer that does not exist
 * there, and the third did nothing.
 */

vi.mock('@shared/utils/MediaCacheManager', () => ({
  mediaCache: { getUrl: async (u) => u, getSyncUrl: (u) => u, invalidate: () => {} },
}));
vi.mock('@shared/api/apiClient', () => ({
  getMediaUrl: (u) => u,
  deriveThumbnailKey: () => null,
}));

const { default: MediaGrid } = await import('../MediaGrid');

globalThis.IntersectionObserver = class { observe() {} unobserve() {} disconnect() {} };

let paused;
beforeEach(() => {
  paused = new WeakMap();
  Object.defineProperty(HTMLMediaElement.prototype, 'paused', {
    configurable: true,
    get() { return paused.get(this) ?? true; },
  });
  HTMLMediaElement.prototype.play = vi.fn(function play() {
    paused.set(this, false);
    this.dispatchEvent(new Event('play'));
    return Promise.resolve();
  });
  HTMLMediaElement.prototype.pause = vi.fn(function pause() {
    paused.set(this, true);
    this.dispatchEvent(new Event('pause'));
  });
});
afterEach(cleanup);

const video = [{ url: 'blob:clip', type: 'video', width: 1080, height: 1920 }];

describe('a video in the composer', () => {
  it('plays on a tap, pauses on the next, and plays again', async () => {
    const { container } = render(<MediaGrid media={video} onRemove={() => {}} />);
    // First tap: the poster becomes the inline player, which starts.
    await act(async () => { fireEvent.click(container.firstElementChild); });
    const el = container.querySelector('video');
    expect(el).not.toBeNull();
    await act(async () => { await el.play(); });
    expect(el.paused).toBe(false);

    const surface = container.firstElementChild;
    await act(async () => { fireEvent.click(surface); });
    expect(el.paused).toBe(true);
    await act(async () => { fireEvent.click(surface); });
    expect(el.paused).toBe(false);
  });

  it('offers no expand control where there is no viewer', async () => {
    const { container } = render(<MediaGrid media={video} onRemove={() => {}} />);
    await act(async () => { fireEvent.click(container.firstElementChild); });
    expect(container.querySelector('[aria-label="Expand media viewer"]')).toBeNull();
  });

  it('in the feed a tap still opens the viewer, with the expand control there', async () => {
    const onMediaClick = vi.fn();
    const { container } = render(<MediaGrid media={video} onMediaClick={onMediaClick} />);
    await act(async () => { fireEvent.click(container.firstElementChild); });
    expect(container.querySelector('[aria-label="Expand media viewer"]')).not.toBeNull();
    await act(async () => { fireEvent.click(container.firstElementChild); });
    expect(onMediaClick).toHaveBeenCalled();
  });
});
