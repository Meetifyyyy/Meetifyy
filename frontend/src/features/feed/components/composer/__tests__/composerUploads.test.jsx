/** @vitest-environment jsdom */
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest';
import { render, fireEvent, cleanup, act } from '@testing-library/react';

/*
 * What happens to an upload the composer no longer wants (the 2026-11-17
 * composer goal): removed while uploading, removed in the instant it finished,
 * left behind when the composer closes without posting, and kept while a post
 * that uses it is being sent.
 */

afterEach(cleanup);

globalThis.ResizeObserver = class { observe() {} unobserve() {} disconnect() {} };
if (!window.matchMedia) {
  window.matchMedia = () => ({ matches: false, addEventListener() {}, removeEventListener() {} });
}

const uploads = [];
const discard = vi.fn(() => Promise.resolve());

vi.mock('@shared/components/mentions/MentionInput', () => ({
  default: ({ inputRef }) => {
    if (inputRef) inputRef.current = { focus: () => {} };
    return <div tabIndex={-1} />;
  },
}));
vi.mock('@shared/context/AuthContext', () => ({
  useAuth: () => ({ loading: false, currentUser: { id: 'me', displayName: 'Me', username: 'me' } }),
}));
vi.mock('@shared/components/avatar/Avatar', () => ({ default: () => <div /> }));
vi.mock('@shared/components/ui/LazyEmojiPicker', () => ({ default: () => <div /> }));
vi.mock('../../post/MediaGrid', () => ({
  default: ({ media, onRemove }) => (
    <div>
      {media.map((m, i) => (
        <button key={i} type="button" data-testid={`remove-${i}`} onClick={() => onRemove(i)}>remove</button>
      ))}
    </div>
  ),
}));
vi.mock('@shared/utils/mediaPipeline', () => {
  const start = (file, folder, opts, onProgress, signal) => {
    let resolve;
    let reject;
    const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
    uploads.push({ resolve, reject, signal });
    return promise;
  };
  return {
    processAndUploadImage: (file, folder, opts, onProgress, signal) => start(file, folder, opts, onProgress, signal),
    processAndUploadVideo: (file, folder, onProgress, signal) => start(file, folder, null, onProgress, signal),
  };
});
vi.mock('@shared/api/apiClient', () => ({
  readCsrfCookie: () => '',
  mayHaveCookieSession: () => false,
  rememberCsrfToken: () => {},
  forgetCsrfToken: () => {},
  authApi: {
    currentSession: async () => ({ user: null }),
    adoptSession: async () => ({}),
    logoutSession: async () => ({}),
  },
  uploadsApi: { discard: (key) => discard(key) },
}));
vi.mock('@shared/utils/toast', () => ({ showToast: () => {} }));

const { default: PostComposer } = await import('../PostComposer');

URL.createObjectURL = vi.fn(() => `blob:${Math.random()}`);
URL.revokeObjectURL = vi.fn();

const JPEG_HEAD = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1]);
const photo = () => new File([JPEG_HEAD], 'p.jpg', { type: 'image/jpeg' });
const imageInput = (c) => c.querySelector('input[type="file"][multiple]:not([accept^="video"])');
const pick = async (c) => {
  await act(async () => {
    fireEvent.change(imageInput(c), { target: { files: [photo()] } });
    await new Promise((r) => setTimeout(r, 0));
  });
};
const flush = () => act(async () => { await new Promise((r) => setTimeout(r, 0)); });
const done = { key: 'posts/me/a.webp', publicUrl: 'https://cdn/a.webp', thumbnailKey: 'posts/me/a_thumb.webp' };

beforeEach(() => {
  uploads.length = 0;
  discard.mockClear();
});

describe('composer uploads nobody will post', () => {
  it('removed while uploading: the upload is aborted', async () => {
    const { container, getByTestId } = render(<PostComposer onSubmit={() => {}} />);
    await pick(container);
    expect(uploads).toHaveLength(1);
    fireEvent.click(getByTestId('remove-0'));
    expect(uploads[0].signal.aborted).toBe(true);
  });

  it('removed in the instant it finished: what it stored is discarded', async () => {
    const { container, getByTestId } = render(<PostComposer onSubmit={() => {}} />);
    await pick(container);
    fireEvent.click(getByTestId('remove-0'));
    // The pipeline had already stored everything when the abort landed.
    uploads[0].resolve(done);
    await flush();
    expect(discard).toHaveBeenCalledWith('posts/me/a.webp');
    expect(discard).toHaveBeenCalledWith('posts/me/a_thumb.webp');
  });

  it('closed without posting: a finished upload is discarded', async () => {
    const { container, unmount } = render(<PostComposer onSubmit={() => {}} />);
    await pick(container);
    uploads[0].resolve(done);
    await flush();
    expect(discard).not.toHaveBeenCalled();
    unmount();
    expect(discard).toHaveBeenCalledWith('posts/me/a.webp');
  });

  it('closed while its post is being sent: nothing is discarded', async () => {
    let finishPost;
    const onSubmit = vi.fn(() => new Promise((r) => { finishPost = r; }));
    const { container, unmount } = render(<PostComposer onSubmit={onSubmit} />);
    await pick(container);
    uploads[0].resolve(done);
    await flush();
    await act(async () => { fireEvent.click(document.querySelector('button[title="Post"]')); });
    await flush();
    expect(onSubmit).toHaveBeenCalled();
    unmount();
    expect(discard).not.toHaveBeenCalled();
    finishPost();
  });

  it('the poll sits in a slot that resizes smoothly, mounted before any poll', async () => {
    const { container } = render(<PostComposer onSubmit={() => {}} />);
    const slot = container.querySelector('[data-testid="composer-poll-slot"]');
    expect(slot).not.toBeNull();
    expect(slot.firstElementChild).not.toBeNull();
  });
});
