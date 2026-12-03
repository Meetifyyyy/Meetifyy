import { describe, it, expect } from 'vitest';
import { createGoneContent } from '../goneContent';

const feed = () => ({ posts: [{ id: 'a' }, { id: 'b' }] });

describe('goneContent', () => {
  it('drops a deleted post from a response that was already on its way', async () => {
    const gone = createGoneContent();
    let seenWhileDeleting;
    await gone.track('/api/posts/a', async () => {
      seenWhileDeleting = gone.prune(feed());
    });
    expect(seenWhileDeleting).toEqual({ posts: [{ id: 'b' }] });
    expect(gone.prune(feed())).toEqual({ posts: [{ id: 'b' }] });
  });

  it('gives it back when the delete fails, but not when it was already gone', async () => {
    const gone = createGoneContent();
    const fail = (status) => () => Promise.reject(Object.assign(new Error('x'), { status }));
    await expect(gone.track('/api/posts/a', fail(500))).rejects.toThrow();
    await expect(gone.track('/api/posts/b', fail(404))).rejects.toThrow();
    expect(gone.prune(feed())).toEqual({ posts: [{ id: 'a' }] });
  });

  it('keeps the place of a deleted comment that has replies, without its words', () => {
    const gone = createGoneContent();
    gone.add('c1');
    const [parent, reply] = gone.prune([
      { id: 'c1', text: 'secret', author: { id: 'u' } },
      { id: 'c2', parentId: 'c1', text: 'reply' },
    ]);
    expect(parent).toMatchObject({ id: 'c1', isDeleted: true, text: null, author: null });
    expect(reply.text).toBe('reply');
  });

  it('ignores deletes that remove no content, and returns untouched data as it was', async () => {
    const gone = createGoneContent();
    await gone.track('/api/posts/a/bookmark', async () => null);
    const data = feed();
    expect(gone.prune(data)).toBe(data);
    gone.add('other');
    expect(gone.prune(data)).toBe(data);
  });
});
