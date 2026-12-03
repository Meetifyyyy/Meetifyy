/**
 * Content deleted in this session never comes back.
 *
 * A response can be older than a deletion: it was already on its way, or a
 * server cache answered it. Putting one on screen shows something the person
 * just deleted, for as long as the next refresh takes. Every response passes
 * through `prune`, so no list has to remember to check.
 *
 * Ids are added when a delete is SENT, not when it succeeds, because the old
 * response can land in between; a delete that fails takes its id back out.
 */
const DELETE_PATH =
  /^\/api\/(?:posts(?:\/comments)?|confessions|communities|campus-events)\/([^/?]+)$/;

/** What the server sends for a deleted comment that still has replies. */
const tombstone = (c) => ({
  id: c.id,
  postId: c.postId,
  parentId: c.parentId,
  createdAt: c.createdAt,
  isDeleted: true,
  deletedByUser: true,
  text: null,
  author: null,
  authorId: null,
  likeCount: 0,
});

export function createGoneContent() {
  const gone = new Set();
  const listeners = new Set();
  const announce = () => listeners.forEach((fn) => fn());

  function prune(value) {
    if (gone.size === 0 || value === null || typeof value !== 'object') return value;
    if (Array.isArray(value)) {
      let changed = false;
      const next = [];
      for (const item of value) {
        // A deleted community takes its posts with it.
        if (item && (gone.has(item.id) || gone.has(item.communityId)) && !item.isDeleted) {
          changed = true;
          if (value.some((other) => other?.parentId === item.id)) next.push(tombstone(item));
          continue;
        }
        const kept = prune(item);
        if (kept !== item) changed = true;
        next.push(kept);
      }
      return changed ? next : value;
    }
    let copy = null;
    for (const key of Object.keys(value)) {
      const kept = prune(value[key]);
      if (kept !== value[key]) (copy ??= { ...value })[key] = kept;
    }
    return copy ?? value;
  }

  return {
    add(id) {
      if (!id || gone.has(id)) return;
      gone.add(id);
      announce();
    },
    /** Called each time something is known to be deleted. */
    onDeleted(fn) {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    has: (id) => gone.has(id),
    /** `value` without anything deleted; the same object when nothing was. */
    prune,
    /** Sends a DELETE, remembering what it deletes. */
    async track(path, send) {
      const match = DELETE_PATH.exec(path);
      const id = match && decodeURIComponent(match[1]);
      const added = Boolean(id) && !gone.has(id);
      if (added) gone.add(id);
      try {
        const result = await send();
        if (id) announce();
        return result;
      } catch (err) {
        // 404: already gone, which is what was asked for.
        if (id && err?.status === 404) announce();
        else if (added) gone.delete(id);
        throw err;
      }
    },
  };
}
