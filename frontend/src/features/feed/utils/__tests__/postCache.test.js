import { describe, it, expect, beforeEach } from 'vitest';
import { QueryClient } from '@tanstack/react-query';
import { addCreatedPostToCaches, prependPost, POST_LIST_KEYS } from '../postCache';

const post = (id, extra = {}) => ({ id, text: `post ${id}`, ...extra });

let qc;
beforeEach(() => {
  qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
});

describe('prependPost', () => {
  it('leaves an absent cache absent rather than inventing a list', () => {
    expect(prependPost(undefined, post('p1'))).toBeUndefined();
  });

  it('prepends into the first page of an infinite query', () => {
    const old = { pages: [{ posts: [post('p1')] }, { posts: [post('p0')] }], pageParams: [undefined, 'c'] };
    const next = prependPost(old, post('p2'));
    expect(next.pages[0].posts.map((p) => p.id)).toEqual(['p2', 'p1']);
    expect(next.pages[1].posts.map((p) => p.id)).toEqual(['p0']);
  });

  it('dedupes, so a socket echo or refetch cannot render it twice', () => {
    const old = { pages: [{ posts: [post('p1')] }], pageParams: [undefined] };
    const next = prependPost(prependPost(old, post('p2')), post('p2'));
    expect(next.pages[0].posts.map((p) => p.id)).toEqual(['p2', 'p1']);
  });

  it('handles a flat array cache', () => {
    expect(prependPost([post('p1')], post('p2')).map((p) => p.id)).toEqual(['p2', 'p1']);
  });

  it('handles a page keyed `items` instead of `posts`', () => {
    const old = { pages: [{ items: [post('p1')] }], pageParams: [undefined] };
    expect(prependPost(old, post('p2')).pages[0].items.map((p) => p.id)).toEqual(['p2', 'p1']);
  });
});

describe('addCreatedPostToCaches', () => {
  beforeEach(() => {
    // Every surface that renders a post list, as it would be after a first load.
    qc.setQueryData(['feed', '', 'me'], { pages: [{ posts: [post('old')] }], pageParams: [undefined] });
    qc.setQueryData(['user-posts', 'me'], { pages: [{ posts: [post('old')] }], pageParams: [undefined] });
    qc.setQueryData(['community-posts', 'c1'], [post('old')]);
    qc.setQueryData(['bookmarks'], { pages: [{ posts: [] }], pageParams: [undefined] });
    qc.setQueryData(['unrelated'], { pages: [{ posts: [post('old')] }], pageParams: [undefined] });
  });

  const ids = (data) => (data.pages ? data.pages[0].posts : data).map((p) => p.id);

  it('puts a home post on the home feed and the author profile only', () => {
    addCreatedPostToCaches(qc, post('new', { communityId: null, author: { username: 'me' } }));

    expect(ids(qc.getQueryData(['feed', '', 'me']))).toEqual(['new', 'old']);
    expect(ids(qc.getQueryData(['user-posts', 'me']))).toEqual(['new', 'old']);
    // The bug: it also landed at the top of every joined community until a
    // refresh, and in bookmarks.
    expect(ids(qc.getQueryData(['community-posts', 'c1']))).toEqual(['old']);
    expect(ids(qc.getQueryData(['bookmarks']))).toEqual([]);
  });

  it('puts a community post on the home feed and that community only', () => {
    qc.setQueryData(['community-posts', 'c2'], [post('old')]);
    addCreatedPostToCaches(qc, post('new', { communityId: 'c1', author: { username: 'me' } }));

    expect(ids(qc.getQueryData(['feed', '', 'me']))).toEqual(['new', 'old']);
    expect(ids(qc.getQueryData(['community-posts', 'c1']))).toEqual(['new', 'old']);
    expect(ids(qc.getQueryData(['community-posts', 'c2']))).toEqual(['old']);
    // The profile query excludes community posts.
    expect(ids(qc.getQueryData(['user-posts', 'me']))).toEqual(['old']);
  });

  it("never puts the author's post on someone else's profile", () => {
    qc.setQueryData(['user-posts', 'someone'], { pages: [{ posts: [post('old')] }], pageParams: [undefined] });
    addCreatedPostToCaches(qc, post('new', { communityId: null, author: { username: 'me' } }));
    expect(ids(qc.getQueryData(['user-posts', 'someone']))).toEqual(['old']);
  });

  it('does not touch caches outside the known post-list keys', () => {
    addCreatedPostToCaches(qc, post('new'));
    expect(qc.getQueryData(['unrelated']).pages[0].posts.map((p) => p.id)).toEqual(['old']);
  });

  it('seeds the post detail cache so opening it does not spin', () => {
    addCreatedPostToCaches(qc, post('new'));
    expect(qc.getQueryData(['post', 'new']).id).toBe('new');
  });

  it('fills in the counters and viewer flags the create response omits', () => {
    const result = addCreatedPostToCaches(qc, post('new'));
    expect(result).toMatchObject({
      likeCount: 0, likesCount: 0,
      commentCount: 0, commentsCount: 0,
      hasLiked: false, isLiked: false, isLikedByMe: false,
      hasBookmarked: false, isBookmarked: false,
    });
  });

  it('preserves counts the server did send', () => {
    const result = addCreatedPostToCaches(qc, post('new', { likeCount: 3, commentCount: 2 }));
    expect(result.likesCount).toBe(3);
    expect(result.commentsCount).toBe(2);
  });

  it('covers the same key set the other post mutations use', () => {
    expect(POST_LIST_KEYS).toEqual(['feed', 'posts', 'user-posts', 'bookmarks', 'community-posts']);
  });
});
