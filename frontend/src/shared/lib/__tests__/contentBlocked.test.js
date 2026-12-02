import { describe, expect, it, vi } from 'vitest';

vi.mock('../networkStatus', () => ({ isOnline: () => true }));
vi.mock('../../utils/toast', () => ({ showToast: vi.fn() }));

import { CONTENT_BLOCKED_MESSAGE, isContentBlocked } from '../contentBlocked';
import { submitErrorMessage } from '../offlineGuard';

// The transport throws an Error with `status` and the body's `code`
// (core/api/transport.js); this is the shape a moderation refusal arrives in.
const blocked = Object.assign(
  new Error("This can't be shared because it goes against Meetifyy's community guidelines."),
  { status: 422, code: 'content_blocked' },
);

describe('content blocked by moderation', () => {
  it('is recognised by its code, not its status', () => {
    expect(isContentBlocked(blocked)).toBe(true);
    expect(isContentBlocked(Object.assign(new Error('x'), { status: 422 }))).toBe(false);
    expect(isContentBlocked(null)).toBe(false);
  });

  it('gets the app sentence, which asks for an edit rather than a retry', () => {
    expect(submitErrorMessage(blocked, 'Post failed')).toBe(CONTENT_BLOCKED_MESSAGE);
    expect(CONTENT_BLOCKED_MESSAGE).toMatch(/Edit it/);
  });

  it('leaves every other failure as it was', () => {
    const other = Object.assign(new Error('Text is too long'), { status: 400 });
    expect(submitErrorMessage(other, 'Post failed')).toBe('Text is too long');
    expect(submitErrorMessage({}, 'Post failed')).toBe('Post failed');
  });
});
