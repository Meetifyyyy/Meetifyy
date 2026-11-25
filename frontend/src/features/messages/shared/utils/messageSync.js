/**
 * Keeping a chat's history (`['messages', id]`) in step with the server and
 * with the conversation list (`['conversations']`).
 *
 * The database is the source of truth; socket events are only a fast path.
 * Socket.IO delivers at most once, so anything that was not on screen when it
 * was emitted has to come back from the server: catch-up after a reconnect,
 * and a refetch of the open chat when the list proves it is behind.
 *
 * A chat's history is cached under the id in its URL (the public id, or a
 * partner's username), while server payloads name it by public and internal
 * id. Every writer therefore resolves the conversation's aliases first, the
 * same way the live `message:new` handler does. Catch-up used to write only
 * under the id on the message, a cache nothing on screen reads: the missed
 * message was in the list's preview and not in the chat.
 */
import { appendMessageToCache, getConversationAliases, matchesConversationId } from './cacheUtils';
import { applyMessageToConversationList } from './conversationList';

const timeOf = (value) => {
  if (typeof value === 'number') return value;
  const t = typeof value === 'string' || value instanceof Date ? Date.parse(value) : NaN;
  return Number.isFinite(t) ? t : 0;
};

/** Every cache key a server message's chat may be held under. */
export function cacheKeysForMessage(queryClient, message) {
  const ids = [message?.conversationId, message?.publicId, message?.internalId].filter(Boolean);
  if (ids.length === 0) return [];
  const convs = queryClient?.getQueryData(['conversations']);
  const row = Array.isArray(convs)
    ? convs.find((c) => ids.some((id) => matchesConversationId(c, id)))
    : null;
  return [...new Set([...ids, ...getConversationAliases(row)].map(String))];
}

/**
 * Puts server messages (a catch-up page) into every cached history of their
 * chat, deduped by id and client id, and moves each list row forward to them.
 * A chat with no cached history is left alone: opening it fetches the page
 * with these in it. Unread counts are not touched; the list is refetched
 * after catch-up and the server's count is the one that holds.
 *
 * @returns {Set<string>} the cache keys that were written
 */
export function applyServerMessages(queryClient, messages) {
  const touched = new Set();
  if (!queryClient || !Array.isArray(messages)) return touched;
  messages.forEach((msg) => {
    if (!msg?.id) return;
    const message = { ...msg, status: msg.status || 'sent' };
    cacheKeysForMessage(queryClient, message).forEach((key) => {
      if (!queryClient.getQueryData(['messages', key])?.pages?.length) return;
      appendMessageToCache(queryClient, key, message);
      touched.add(key);
    });
    applyMessageToConversationList(queryClient, message);
  });
  return touched;
}

/** True when the cached history holds this message (by id or client id). */
function historyHas(pages, message) {
  const id = message?.id ? String(message.id) : null;
  const clientId = message?.clientId ? String(message.clientId) : null;
  return pages.some((page) => (page?.messages || []).some((m) => m && (
    (id && (String(m.id) === id || String(m.clientId || '') === id))
    || (clientId && String(m.clientId || m.tempId || '') === clientId)
  )));
}

/**
 * Whether the list row shows a message newer than anything the chat's cached
 * history holds — the preview is ahead of the chat. The caller refetches the
 * history. False when there is no cached history (the first fetch is coming),
 * no server message on the row, or the row's message is already there.
 */
export function historyBehindPreview(queryClient, conversationId, row) {
  const shown = row?.lastMessage;
  if (!queryClient || !conversationId || !shown?.id || shown.isOptimistic) return false;
  const pages = queryClient.getQueryData(['messages', conversationId])?.pages;
  if (!Array.isArray(pages) || pages.length === 0) return false;
  if (historyHas(pages, shown)) return false;
  let newest = 0;
  pages.forEach((page) => (page?.messages || []).forEach((m) => {
    if (!m || m.status === 'sending' || m.status === 'failed' || m.status === 'FAILED') return;
    const t = timeOf(m.createdAt);
    if (t > newest) newest = t;
  }));
  return timeOf(shown.createdAt) > newest;
}
