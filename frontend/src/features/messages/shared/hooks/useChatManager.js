import { useEffect, useMemo, useCallback, useRef, useState } from 'react';
import { useInfiniteQuery, useQueryClient } from '@tanstack/react-query';
import { messagesApi, dmApi, groupApi } from '@shared/api/apiClient';
import { useGlobalSocketStore } from '@shared/stores/useGlobalSocketStore';
import { processAndUploadImage, processAndUploadVideo, uploadFileDirect, getImageDimensions, generateVideoPoster, isMediaRejection } from '@shared/utils/mediaPipeline';
import { showToast } from '@shared/utils/toast';
import { useAuth } from '@shared/context/AuthContext';
import { useConversations } from '@shared/hooks/useMessages';
import { appendMessageToCache, updateMessageInCache, matchesConversationId, getConversationAliases, compareMessages, checkIsMe, withConversationUnreadCleared } from '../utils/cacheUtils';
import { applyMessageToConversationList, markUnsentInConversationList } from '../utils/conversationList';
import { historyBehindPreview } from '../utils/messageSync';

import { idbGetMessages, idbOutboxAll, idbSaveMessages, idbPatchMessage, idbDeleteMessage, idbMessagesEpoch, migrateHistoricalFailedMessages } from '../utils/idbMessages';
import { outbox } from '../utils/outboxClient';
import { restorableOutboxMessages } from '../utils/outboxRestore';
import { newIdempotencyKey } from '@shared/lib/idempotencyKey';
import { useOnlineStatus } from '@shared/lib/networkStatus';
import { dropFromUnreadSummary } from '../utils/unreadSummary';


// Throttles upload-progress writes so a fast XHR can't flood React state.
// Emits on leading edge, then at most once per `interval` ms, and always the
// final value — keeps the progress ring smooth without re-rendering per byte.
function makeProgressThrottle(fn, interval = 150) {
  let last = 0;
  let pending = null;
  let timer = null;
  const flush = () => {
    timer = null;
    if (pending != null) {
      last = Date.now();
      const v = pending;
      pending = null;
      fn(v);
    }
  };
  return (value) => {
    const now = Date.now();
    if (now - last >= interval) {
      last = now;
      fn(value);
    } else {
      pending = value;
      if (!timer) timer = setTimeout(flush, interval - (now - last));
    }
  };
}

export function useChatManager(activeChatId, type = 'messages', currentUserParam) {
  const queryClient = useQueryClient();
  const socket = useGlobalSocketStore((s) => s.socket);
  // Tracks in-flight/failed media uploads so they can be retried or cancelled
  // by clientId without duplicating the message. Value shape:
  // { file, mediaType, targetConvId, localPreviewUrl, abortController, sendArgs }
  const pendingUploadsRef = useRef(new Map());

  /**
   * Messages that landed while the history request for the same conversation
   * was still in flight.
   *
   * The first page of history *replaces* the query data for a conversation.
   * Any realtime message that arrived after the request went out but before it
   * came back was written into that cache and is then overwritten by a server
   * page that predates it — the message exists everywhere (database, socket,
   * IndexedDB) and simply is not on screen, with a reload "fixing" it.
   *
   * In a normal chat you have to open a thread in the same second someone
   * writes to it. In Instant Match that *is* the flow: both people are dropped
   * into a brand-new conversation at the same moment and start typing, so the
   * race is the common case rather than the rare one.
   *
   * Buffering the arrivals here lets the query function fold them back into
   * the page it just fetched. Keyed by conversation id, bounded by age, and
   * only ever consulted for the conversation that was being fetched — so it
   * cannot resurrect anything the server has authoritatively answered about,
   * including the deliberately empty answer an ended Instant Match returns.
   */
  const realtimeRaceBufferRef = useRef(new Map());

  /** Remember a realtime arrival for long enough to survive an in-flight fetch. */
  const rememberRealtimeArrival = useCallback((key, msg) => {
    if (!key || !msg) return;
    const bucket = realtimeRaceBufferRef.current.get(String(key)) || [];
    bucket.push({ msg, at: Date.now() });
    // Only recent arrivals can be racing a request; anything older is history.
    const cutoff = Date.now() - 60_000;
    realtimeRaceBufferRef.current.set(
      String(key),
      bucket.filter((e) => e.at >= cutoff).slice(-50),
    );
  }, []);

  /**
   * Drop a local preview blob, clearing every reference to it BEFORE revoking.
   *
   * Order matters. A blob: URL dies the moment it is revoked (and with the
   * document that created it), but MessageBubble falls back to
   * payload.localPreviewUrl when no server thumbnail is set — so any reference
   * left in the query cache became a request for a dead blob, logged by the
   * browser as "Not allowed to load local resource" on every re-render for the
   * rest of the session.
   *
   * Declared as a hoisted function so the upload callbacks below can call it
   * without taking it as a dependency.
   */
  const releaseLocalPreview = useCallback((convId, clientId, url, posterUrl = null) => {
    if (!url && !posterUrl) return;
    try {
      updateMessageInCache(queryClient, convId, clientId, (existing) => {
        const payload = { ...(existing?.payload || {}), localPreviewUrl: null, localPosterUrl: null };
        // A video whose poster never reached storage kept the local frame as
        // its thumbnail; it must not outlive the blob it points at.
        if (posterUrl && payload.thumbnailUrl === posterUrl) payload.thumbnailUrl = null;
        return { payload };
      });
    } catch (_) { /* cache shape changed — revoke anyway */ }
    // Deliberately no IndexedDB write here. sanitizeMessageForStorage already
    // nulls any blob: localPreviewUrl on the way to disk, so IDB can never hold
    // one — and idbPatchMessage shallow-merges, so patching `payload` would
    // replace the whole object and drop mediaUrl, dimensions and duration with it.
    for (const blobUrl of [url, posterUrl]) {
      if (blobUrl) { try { URL.revokeObjectURL(blobUrl); } catch (_) { /* already revoked */ } }
    }
  }, [queryClient]);
  const { conversations = [] } = useConversations();
  const { currentUser: dataUser } = useAuth();
  const currentUser = currentUserParam || dataUser;

  // Run historical failed messages migration on startup. Bounding the message
  // cache is no longer done here: it runs once per launch from the storage
  // maintenance pass (shared/lib/storageMaintenance.js), not on every chat mount.
  useEffect(() => {
    migrateHistoricalFailedMessages().catch(console.warn);
  }, []);

  const isNearBottomRef = useRef(true);

  const getApi = useCallback(() => {
    switch(type) {
      case 'dm': return dmApi;
      case 'group': return groupApi;
      default: return messagesApi;
    }
  }, [type]);

  const online = useOnlineStatus();
  const [_idbLoaded, setIdbLoaded] = useState(false);
  // The saved copy of this chat's history, built from IndexedDB, tagged with
  // the chat it belongs to. Online it is NOT put in the TanStack cache (that
  // would report the chat as loaded before the network confirms it): the brief
  // fetch shows a skeleton instead of flashing a copy that may be old. OFFLINE
  // there is no fetch to wait for, so it is written to the cache (see the
  // effect below) and the chat reads from what this device saved, instead of an
  // empty "No messages in this chat" for a chat that has hundreds.
  const [idbPlaceholder, setIdbPlaceholder] = useState(null);

  useEffect(() => {
    if (!activeChatId) {
      setIdbLoaded(false);
      setIdbPlaceholder(null);
      return;
    }
    let cancelled = false;
    const targetChatId = activeChatId;

    // Reset placeholder for the new chat
    setIdbPlaceholder(null);

    // If TanStack cache already has NETWORK data for this chat, skip IDB entirely.
    // Network data is identified by having a non-placeholder source — we just check
    // if the query is not in loading state by looking at existing pages.
    const currentData = queryClient.getQueryData(['messages', targetChatId]);
    if (currentData?.pages?.length > 0) {
      setIdbLoaded(true);
      return;
    }

    setIdbLoaded(false);

    const matchedConv = conversations?.find((c) => matchesConversationId(c, targetChatId));
    const aliases = getConversationAliases(matchedConv);
    const candidateIds = Array.from(new Set([targetChatId, ...aliases].filter(Boolean)));

    idbGetMessages(candidateIds).then(messages => {
      if (cancelled) return;

      if (messages && messages.length > 0) {
        // Build page structure for placeholderData — same shape as network response
        const PAGE_SIZE = 50;
        const pages = [];
        const pageParams = [];
        const total = messages.length;
        for (let end = total; end > 0; end -= PAGE_SIZE) {
          const start = Math.max(0, end - PAGE_SIZE);
          const pageMsgs = messages.slice(start, end);
          const oldestInPage = pageMsgs[0];
          const nextCursor = start > 0 && oldestInPage
            ? (oldestInPage.createdAt ? `${new Date(oldestInPage.createdAt).toISOString()}|${oldestInPage.id}` : oldestInPage.id)
            : undefined;
          pages.push({ messages: pageMsgs, nextCursor });
          pageParams.push(pages.length === 1 ? undefined : nextCursor);
        }
        // Kept for the offline case — see idbPlaceholder above.
        if (!cancelled) setIdbPlaceholder({ chatId: targetChatId, pages, pageParams });
      }

      if (!cancelled) setIdbLoaded(true);
    }).catch(() => {
      if (!cancelled) setIdbLoaded(true);
    });

    return () => {
      cancelled = true;
    };
  }, [activeChatId, conversations, queryClient]);


  const {
    data: historyPages,
    isLoading,
    isFetching,
    isError,
    fetchNextPage,
    hasNextPage,
    isFetchingNextPage
  } = useInfiniteQuery({
    queryKey: ['messages', activeChatId],
    queryFn: async ({ pageParam }) => {
      if (!activeChatId) return null;
      // Anything the socket delivers from here on is racing this request.
      const requestedAt = Date.now();
      // Captured before the request: a sign-out while it is on the wire clears
      // the message cache, and this page must not be written back after it.
      const idbEpochAtRequest = idbMessagesEpoch();
      const res = await getApi().getHistory(activeChatId, undefined, pageParam);
      if (res && res.messages) {
        const normalizedMsgs = res.messages.map(m => ({
          ...m,
          status: m.status || 'sent',
        }));
        res.messages = normalizedMsgs;

        // Fold back everything that arrived while this page was on the wire.
        //
        // Only the first page: later pages are older history and are appended
        // rather than replacing anything. Only arrivals from *after* the
        // request went out, so a server page that is legitimately empty — an
        // Instant Match session that has ended, a cleared chat — stays empty
        // instead of being repopulated from a stale buffer. And only messages
        // the page does not already contain, so the normal case (the fetch won
        // the race and includes them) adds nothing.
        if (pageParam === undefined) {
          const known = new Set(
            normalizedMsgs.flatMap((m) => [m.id, m.clientId, m.tempId].filter(Boolean).map(String)),
          );
          // Messages this user sent that the server has not confirmed yet are
          // in exactly the same position: written into the cache, not in the
          // page, and gone the moment the page lands. They are identifiable
          // without a buffer — an unconfirmed status is what they are.
          //
          // After a cold start the cache is empty, but the outbox still holds
          // this user's unsent and failed messages for this chat. It is read
          // FIRST: the cache is read after the await, so a message confirmed
          // (or sent) while the outbox was being read is seen as it is now,
          // not as it was before.
          const outboxEntries = currentUser?.id
            ? await idbOutboxAll(currentUser.id).catch(() => [])
            : [];
          const optimistic = (queryClient.getQueryData(['messages', activeChatId])?.pages || [])
            .flatMap((page) => page?.messages || [])
            .filter((m) => m && (m.status === 'sending' || m.status === 'failed' || m.status === 'FAILED'));

          let restored = [];
          if (currentUser?.id) {
            const matchedConv = conversations?.find((c) => matchesConversationId(c, activeChatId));
            const convIds = [activeChatId, ...getConversationAliases(matchedConv)];
            restored = restorableOutboxMessages(outboxEntries, convIds, [...normalizedMsgs, ...optimistic], currentUser);
          }

          const raced = [
            ...(realtimeRaceBufferRef.current.get(String(activeChatId)) || [])
              .filter((e) => e.at >= requestedAt)
              .map((e) => e.msg),
            ...optimistic,
            ...restored,
          ]
            .filter((m) => {
              const keys = [m.id, m.clientId, m.tempId].filter(Boolean).map(String);
              return keys.length === 0 || !keys.some((k) => known.has(k));
            });

          if (raced.length > 0) {
            const merged = [...normalizedMsgs];
            const seen = new Set(known);
            raced.forEach((m) => {
              const key = String(m.id || m.clientId || m.tempId || '');
              if (key && seen.has(key)) return;
              if (key) seen.add(key);
              merged.push({ ...m, status: m.status || 'sent' });
            });
            res.messages = merged.sort(compareMessages);
          }
        }

        // Only the server's own page goes to disk. The folded-in messages are
        // already persisted by the paths that produced them (the socket handler
        // for arrivals, the send path for optimistic ones), and writing an
        // unconfirmed send here would give it a second, page-shaped life.
        idbSaveMessages(activeChatId, normalizedMsgs, idbEpochAtRequest).catch(console.warn);
        // Network data now owns the cache; real data always wins over a placeholder.
      }
      return res;
    },
    initialPageParam: undefined,
    getNextPageParam: (lastPage) => lastPage?.nextCursor || undefined,
    enabled: !!activeChatId && !String(activeChatId).startsWith('temp_') && !String(activeChatId).startsWith('c_temp_'),
    staleTime: 1000 * 60 * 5,
    gcTime: 1000 * 60 * 10,
    // Never a placeholder: online, the first load shows a skeleton until the
    // server confirms. The offline copy goes in through setQueryData instead.
    placeholderData: undefined,
  });

  // Offline with nothing in memory for this chat: seed it from what the device
  // saved. Written as a real cache entry rather than placeholderData so that a
  // message sent meanwhile is appended to the history instead of replacing it.
  // `updatedAt: 0` marks it stale, so the first refetch after reconnecting
  // replaces it with the server's page. Nothing is written once real data
  // exists, or for a chat other than the open one.
  useEffect(() => {
    if (online || !activeChatId || idbPlaceholder?.chatId !== activeChatId) return;
    if (queryClient.getQueryData(['messages', activeChatId])?.pages?.length) return;
    queryClient.setQueryData(
      ['messages', activeChatId],
      { pages: idbPlaceholder.pages, pageParams: idbPlaceholder.pageParams },
      { updatedAt: 0 },
    );
  }, [online, activeChatId, idbPlaceholder, queryClient]);

  // Expose a combined loading state: true when we have no CONFIRMED network data yet.
  // This is used by MessagesLayout to show a skeleton while the first network fetch is in-flight,
  // even if IDB has data (which would otherwise flash before network responds).
  const isLoadingMessages = isLoading || (isFetching && !historyPages?.pages?.length);


  const allMessages = useMemo(() => {
    if (!historyPages?.pages) return [];
    const reversedPages = [...historyPages.pages].reverse();
    const flat = reversedPages.flatMap(page => page?.messages || []);

    // Prefer the permanent server ID as the dedup key so that optimistic messages
    // (which temporarily share clientId=tempId=id) are correctly collapsed once
    // the server ACK arrives with a real UUID.
    const seen = new Set();
    const deduped = flat.filter(m => {
      if (!m) return false;
      const key = m.id || m.clientId || m.tempId;
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    });

    return deduped.sort(compareMessages);
  }, [historyPages]);

  const lastMarkedReadRef = useRef(null);
  const markReadDebounceRef = useRef(null);
  // Tracks the most-recent seen event so a late-arriving socket ACK can
  // back-apply 'read' status without waiting for the next seen broadcast.
  const lastSeenEventRef = useRef(null);

  // Shared helper: apply a seen/read timestamp to the current conversation's
  // message cache. Extracted at hook scope so sendMessageOptimistically can
  // call it after a slow ACK without a stale closure on the socket effect.
  const applySeenToCache = useCallback((lastReadAt) => {
    const lastReadTime = new Date(lastReadAt).getTime();
    queryClient.setQueryData(['messages', activeChatId], (oldData) => {
      if (!oldData?.pages) return oldData;
      let hasChanges = false;
      const newPages = oldData.pages.map((page) => {
        if (!page.messages) return page;
        const newMessages = page.messages.map((msg) => {
          const isMyMsg = checkIsMe(msg, currentUser);
          // Skip optimistic ('sending') and failed messages — they have no
          // real server timestamp and a failed message must never become 'read'.
          if (isMyMsg && msg.status !== 'read' && msg.status !== 'sending' && msg.status !== 'failed') {
            const msgTime = new Date(msg.createdAt).getTime();
            if (!isNaN(msgTime) && msgTime <= lastReadTime) {
              hasChanges = true;
              idbPatchMessage(activeChatId, msg.id || msg.tempId, { status: 'read' });
              return { ...msg, status: 'read' };
            }
          }
          return msg;
        });
        return { ...page, messages: newMessages };
      });
      return hasChanges ? { ...oldData, pages: newPages } : oldData;
    });
  }, [activeChatId, currentUser, queryClient]);

  const clearActiveChatUnread = useCallback((force = false) => {
    if (!activeChatId) return;

    // Skip if already marked for this chat (guards against duplicate HTTP + socket fire)
    if (!force && lastMarkedReadRef.current === activeChatId) {
      return;
    }

    lastMarkedReadRef.current = activeChatId;

    queryClient.setQueryData(['conversations'], (oldConvs) =>
      withConversationUnreadCleared(oldConvs, activeChatId));
    // Opened from search, a chat the list has not loaded clears from the badge too.
    dropFromUnreadSummary(queryClient, [activeChatId]);

    // Single authoritative path: socket if connected, HTTP fallback only if not.
    // Never fire both — the backend writes on either event.
    if (socket?.connected) {
      socket.emit('conversation:mark_seen', { conversationId: activeChatId });
    } else {
      messagesApi.markAsRead(activeChatId).catch(() => {});
    }
  }, [activeChatId, queryClient, socket]);

  useEffect(() => {
    // Clear any pending debounce from the previous chat before marking new one read
    if (markReadDebounceRef.current) {
      clearTimeout(markReadDebounceRef.current);
      markReadDebounceRef.current = null;
    }
    lastMarkedReadRef.current = null;
    clearActiveChatUnread(true);
  }, [activeChatId, clearActiveChatUnread]);

  // Seen evaluator: debounced 800ms to avoid repeated calls during scroll/focus events
  const markSeenIfEligible = useCallback((isNearBottom = true) => {
    isNearBottomRef.current = isNearBottom;

    if (!activeChatId) return;
    if (typeof document === 'undefined') return;

    const isVisible = document.visibilityState === 'visible';
    const hasFocus = typeof document.hasFocus === 'function' ? document.hasFocus() : true;

    if (isVisible && hasFocus && isNearBottom) {
      // Debounce — collapse rapid scroll/focus events into one network call per conversation
      if (markReadDebounceRef.current) clearTimeout(markReadDebounceRef.current);
      markReadDebounceRef.current = setTimeout(() => {
        clearActiveChatUnread();
        // messages:seen is the detailed per-message event; conversation:mark_seen is handled
        // inside clearActiveChatUnread, so we only emit the one extra messages:seen here.
        if (socket?.connected) {
          const lastMsg = allMessages[allMessages.length - 1];
          if (lastMsg?.id) {
            socket.emit('messages:seen', {
              conversationId: activeChatId,
              lastMessageId: lastMsg.id,
            });
          }
        }
      }, 800);
    }
  }, [socket, activeChatId, allMessages, clearActiveChatUnread]);

  // Listen for window focus & tab visibility changes
  useEffect(() => {
    if (!activeChatId) return;

    const handleActiveStateChange = () => {
      markSeenIfEligible(isNearBottomRef.current);
    };

    window.addEventListener('focus', handleActiveStateChange);
    window.addEventListener('blur', handleActiveStateChange);
    document.addEventListener('visibilitychange', handleActiveStateChange);

    return () => {
      window.removeEventListener('focus', handleActiveStateChange);
      window.removeEventListener('blur', handleActiveStateChange);
      document.removeEventListener('visibilitychange', handleActiveStateChange);
    };
  }, [activeChatId, markSeenIfEligible]);

  /**
   * What the outbox needs to keep a chat in order and to update its bubble,
   * for a send addressed to `targetConvId`. One place, used by a new send and
   * by the rebuilt send behind tap-to-retry, so the two cannot disagree.
   * Ordered per CANONICAL chat: a group addressed by its public id in one send
   * and its internal id in the next must still keep its order.
   */
  const outboxRouting = useCallback((targetConvId) => {
    const knownConv = conversations.find((c) => matchesConversationId(c, targetConvId));
    return {
      orderKey: knownConv?.internalId || knownConv?.id || targetConvId,
      // Which REST route the outbox falls back to when there is no socket.
      chatType: type,
      // The same chat can also be cached under the id on screen.
      mirrorConversationId: activeChatId && activeChatId !== targetConvId ? activeChatId : undefined,
    };
  }, [conversations, type, activeChatId]);

  // Optimistic Message Sender (supports both positional arguments and single object parameter)
  const sendMessageOptimistically = useCallback(async (convIdOrObj, textArg, replyToArg, mentionsArg, mediaUrlArg, mediaTypeArg, explicitLinkPreviewArg, explicitInviteDataArg, optionsArg) => {
    let convId, text, replyTo, mentions, mediaUrl, mediaType, explicitInviteData, fileObj, options;

    if (convIdOrObj && typeof convIdOrObj === 'object' && !Array.isArray(convIdOrObj)) {
      const obj = convIdOrObj;
      convId = obj.conversationId || activeChatId;
      text = obj.text;
      replyTo = obj.replyTo;
      mentions = obj.mentions || [];
      mediaUrl = obj.mediaUrl;
      mediaType = obj.mediaType;
      explicitInviteData = obj.inviteData || obj.explicitInviteData;
      fileObj = obj.fileObj;
      options = obj;
    } else {
      convId = convIdOrObj || activeChatId;
      text = textArg;
      replyTo = replyToArg;
      mentions = mentionsArg || [];
      mediaUrl = mediaUrlArg;
      mediaType = mediaTypeArg;
      explicitInviteData = explicitInviteDataArg;
      options = optionsArg || {};
      fileObj = options?.fileObj;
    }

    const targetConvId = convId || activeChatId;
    if (!targetConvId) return;

    // Every disk write below except the first follows an upload or a send
    // await. A sign-out in between clears the message cache, and this send's
    // record must not be written back into the next account's store.
    const idbEpochAtSend = idbMessagesEpoch();

    let payloadText = typeof text === 'string' ? text : '';
    if (text && typeof text === 'object' && !Array.isArray(text)) {
      payloadText = text.text || '';
    }

    // The CSPRNG, never Math.random: this id is the server's idempotency key.
    const clientId = options?.clientId || options?.tempId || newIdempotencyKey() || `temp_${Date.now()}`;
    const tempId = clientId;

    // The caller (ChatInputArea) passes an object-URL preview as mediaUrl alongside
    // fileObj — capture it so the bubble can paint instantly and we can revoke it
    // once the server asset has loaded (prevents the memory leak + flicker).
    const localPreviewUrl = fileObj && typeof mediaUrl === 'string' && mediaUrl.startsWith('blob:') ? mediaUrl : null;
    const isVideoFile = Boolean(fileObj?.type?.startsWith('video/'));
    // Pre-seed dims from a caller-provided value if any (a retry passes the
    // ones it already found).
    let initialWidth = options?.width || null;
    let initialHeight = options?.height || null;
    let initialDuration = options?.duration || null;

    /*
     * The bubble's shape, BEFORE the bubble exists.
     *
     * It used to be appended first and sized later, so every new video sat in
     * a 16:9 box (and every photo in a square) until its real size arrived and
     * the list jumped. The size is cheap to read - a video's metadata, a
     * photo's header - so it is read first, with a short cap so a file the
     * browser cannot open does not hold the bubble back. The video's poster
     * keeps drawing from the same decode and is picked up below.
     */
    let earlyPoster = null;
    if (fileObj && !(initialWidth && initialHeight)) {
      const capped = (promise, ms) => Promise.race([promise, new Promise((r) => setTimeout(() => r(null), ms))]);
      if (isVideoFile) {
        let onDims;
        const dims = new Promise((r) => { onDims = r; });
        earlyPoster = generateVideoPoster(fileObj, { onMetadata: onDims }).catch(() => null);
        earlyPoster.then((meta) => onDims(meta));
        const found = await capped(dims, 1500);
        initialWidth = found?.width || null;
        initialHeight = found?.height || null;
        initialDuration = found?.duration || initialDuration;
      } else if (fileObj.type?.startsWith('image/')) {
        const found = await capped(getImageDimensions(fileObj).catch(() => null), 1000);
        initialWidth = found?.width || null;
        initialHeight = found?.height || null;
      }
    }

    const tempMessage = {
      id: tempId,
      tempId,
      clientId,
      conversationId: targetConvId,
      senderId: currentUser?.id || 'me',
      sender: currentUser || { id: 'me' },
      from: 'me',
      text: payloadText,
      payload: {
        text: payloadText,
        mediaUrl,
        // A video's blob is not an image: its thumbnail is the poster frame,
        // filled in below once it has been drawn.
        thumbnailUrl: fileObj ? (isVideoFile ? null : localPreviewUrl) : (options?.thumbnailUrl || null),
        localPreviewUrl,
        // Explicit, so a retry that rewrites this row drops the last attempt's.
        localPosterUrl: null,
        mediaType,
        width: initialWidth,
        height: initialHeight,
        duration: initialDuration,
        mentions,
        inviteData: explicitInviteData,
        clientId,
        tempId,
      },
      mediaType,
      uploadStatus: fileObj ? 'uploading' : undefined,
      uploadProgress: fileObj ? 0 : undefined,
      replyTo,
      status: 'sending',
      // Not yet confirmed by the server. The id is a UUID, so it cannot be
      // told from a server id by its prefix, which made every failed message
      // look delivered ("Sent", with no way to retry). Cleared on success.
      isOptimistic: true,
      createdAt: new Date().toISOString(),
    };

    // The chat on screen: an optimistic message has to show up even if this is
    // the very first message in a brand-new conversation with no history yet.
    appendMessageToCache(queryClient, targetConvId, tempMessage, { createIfMissing: true });
    // The list row shows it at once (conversationList.js); the server's copy,
    // matched by clientId, replaces it without moving the row again.
    applyMessageToConversationList(queryClient, { ...tempMessage, conversationId: targetConvId });
    idbSaveMessages(targetConvId, [tempMessage], idbEpochAtSend);

    let finalMediaUrl = mediaUrl;
    let finalThumbnailUrl = tempMessage.payload.thumbnailUrl;
    let finalWidth = initialWidth;
    let finalHeight = initialHeight;
    let finalDuration = tempMessage.payload.duration;

    if (fileObj) {
      const file = fileObj;
      const abortController = typeof AbortController !== 'undefined' ? new AbortController() : null;
      // Remember everything needed to retry/cancel this upload by clientId.
      const pendingEntry = {
        file, mediaType, targetConvId, localPreviewUrl, localPosterUrl: null, abortController,
        sendArgs: { convId: targetConvId, text: payloadText, replyTo, mentions, mediaUrl, mediaType, explicitInviteData },
      };
      pendingUploadsRef.current.set(clientId, pendingEntry);

      /*
       * A video's poster frame and size, BEFORE the clip uploads.
       *
       * They used to come out of the upload pipeline at the very end, so for
       * the whole upload the bubble was a bare <video> pointed at the local
       * file with no poster - black on Android and iOS, which do not paint a
       * frame for preload="metadata" - in a 16:9 box that then jumped to the
       * clip's real shape when the upload finished. Drawing the frame first
       * (well under a second) gives the bubble its picture and its final size
       * from the start, and the pipeline reuses it instead of decoding the clip
       * a second time.
       */
      let videoMeta;
      if (isVideoFile) {
        videoMeta = await (earlyPoster ?? generateVideoPoster(file).catch(() => null));
        if (videoMeta?.posterBlob && !abortController?.signal.aborted) {
          try { pendingEntry.localPosterUrl = URL.createObjectURL(videoMeta.posterBlob); } catch (_) { /* no preview */ }
        }
        if (videoMeta) {
          finalWidth = videoMeta.width || finalWidth;
          finalHeight = videoMeta.height || finalHeight;
          finalDuration = videoMeta.duration || finalDuration;
          const posterUrl = pendingEntry.localPosterUrl;
          updateMessageInCache(queryClient, targetConvId, clientId, (existing) => ({
            payload: {
              ...(existing?.payload || {}),
              ...(posterUrl ? { thumbnailUrl: posterUrl, localPosterUrl: posterUrl } : {}),
              width: finalWidth,
              height: finalHeight,
              duration: finalDuration,
            },
          }));
        }
      }
      const localPosterUrl = pendingEntry.localPosterUrl;
      // A retry re-sends with these, so its bubble keeps its shape at once.
      pendingEntry.width = finalWidth;
      pendingEntry.height = finalHeight;
      pendingEntry.duration = finalDuration;

      // Refine image dimensions off the main thread and reserve layout space early.
      if (file.type?.startsWith('image/') && (!finalWidth || !finalHeight)) {
        getImageDimensions(file).then((dims) => {
          if (dims?.width && dims?.height) {
            finalWidth = dims.width;
            finalHeight = dims.height;
            updateMessageInCache(queryClient, targetConvId, clientId, (existing) => ({
              payload: { ...(existing?.payload || {}), width: dims.width, height: dims.height },
            }));
          }
        }).catch(() => {});
      }

      // Throttled progress writer — updates ONLY this message's uploadProgress.
      const onProgress = makeProgressThrottle((percent) => {
        updateMessageInCache(queryClient, targetConvId, clientId, { uploadProgress: percent });
      }, 150);

      try {
        let uploadRes;
        if (file.type?.startsWith('image/')) {
          uploadRes = await processAndUploadImage(file, 'chat', {}, onProgress, abortController?.signal);
        } else if (isVideoFile) {
          uploadRes = await processAndUploadVideo(file, 'chat', onProgress, abortController?.signal, { meta: videoMeta });
        } else {
          uploadRes = await uploadFileDirect(file, 'chat', onProgress, abortController?.signal);
        }

        if (uploadRes?.publicUrl) {
          finalMediaUrl = uploadRes.publicUrl;
          // Never the clip itself for a video: every consumer of thumbnailUrl
          // draws it with an <img>, and a stored video URL there was a broken
          // poster on every device that later opened the chat.
          finalThumbnailUrl = uploadRes.thumbnailUrl || (isVideoFile ? null : uploadRes.publicUrl);
          finalWidth = uploadRes.width || finalWidth;
          finalHeight = uploadRes.height || finalHeight;
          finalDuration = uploadRes.duration || finalDuration;

          updateMessageInCache(queryClient, targetConvId, clientId, (existing) => ({
            mediaUrl: finalMediaUrl,
            uploadStatus: 'done',
            uploadProgress: 100,
            payload: {
              ...(existing?.payload || {}),
              mediaUrl: finalMediaUrl,
              thumbnailUrl: finalThumbnailUrl,
              // The local blob preview is revoked a few seconds after this, so it
              // must not survive in the cache. MessageBubble prefers
              // payload.localPreviewUrl over the real media URL, so leaving it set
              // meant that once the blob was revoked every re-render requested a
              // dead blob: URL — "Not allowed to load local resource", repeatedly,
              // for the life of the conversation.
              localPreviewUrl: null,
              width: finalWidth,
              height: finalHeight,
              duration: finalDuration,
            },
          }));
          idbPatchMessage(targetConvId, clientId, {
            mediaUrl: finalMediaUrl,
            uploadStatus: 'done',
            payload: { ...tempMessage.payload, mediaUrl: finalMediaUrl, thumbnailUrl: finalThumbnailUrl, localPreviewUrl: null, width: finalWidth, height: finalHeight, duration: finalDuration },
          }, idbEpochAtSend).catch(() => {});
        }

        pendingUploadsRef.current.delete(clientId);
        // Revoke the local preview shortly after the server thumbnail has had time
        // to load — avoids both the memory leak and a mid-load flash.
        //
        // The clear MUST happen with the revoke, not only in the publicUrl branch
        // above: an upload that resolves without a publicUrl skipped that branch
        // while this timer still fired, leaving a revoked blob referenced in the
        // cache. MessageBubble falls back to payload.localPreviewUrl, so every
        // later re-render then requested a dead blob: URL.
        //
        // The local poster frame goes with it, for the same reason: until the
        // signed server poster has painted it is what the bubble shows.
        if (localPreviewUrl || localPosterUrl) {
          setTimeout(() => releaseLocalPreview(targetConvId, clientId, localPreviewUrl, localPosterUrl), 5000);
        }
      } catch (err) {
        // A deliberate cancel removes the message; a real failure keeps it retryable.
        if (err?.name === 'AbortError') {
          pendingUploadsRef.current.delete(clientId);
          releaseLocalPreview(targetConvId, clientId, localPreviewUrl, localPosterUrl);
          return;
        }
        /*
         * Refused for what the file is (too large, empty, wrong format): say so
         * once and take the bubble away. Left as "failed" it offered a retry
         * that could only fail the same way, forever.
         */
        if (isMediaRejection(err)) {
          pendingUploadsRef.current.delete(clientId);
          showToast(err.message || 'Upload failed', 'error');
          queryClient.setQueryData(['messages', targetConvId], (old) => {
            if (!old?.pages) return old;
            return {
              ...old,
              pages: old.pages.map((page) => ({
                ...page,
                messages: (page.messages || []).filter((m) => m.clientId !== clientId && m.tempId !== clientId && m.id !== clientId),
              })),
            };
          });
          idbDeleteMessage(clientId).catch(() => {});
          releaseLocalPreview(targetConvId, clientId, localPreviewUrl, localPosterUrl);
          return;
        }
        updateMessageInCache(queryClient, targetConvId, clientId, { status: 'failed', uploadStatus: 'failed' });
        idbPatchMessage(targetConvId, clientId, { status: 'failed', uploadStatus: 'failed' }, idbEpochAtSend).catch(() => {});
        return;
      }
    }

    const payload = {
      tempId: clientId,
      clientId,
      conversationId: targetConvId,
      text: payloadText,
      mediaUrl: (finalMediaUrl && !String(finalMediaUrl).startsWith('blob:')) ? finalMediaUrl : undefined,
      thumbnailUrl: (finalThumbnailUrl && !String(finalThumbnailUrl).startsWith('blob:')) ? finalThumbnailUrl : undefined,
      mediaType,
      width: finalWidth || undefined,
      height: finalHeight || undefined,
      duration: finalDuration || undefined,
      mentions,
      replyToId: replyTo?.id,
      inviteData: explicitInviteData,
    };

    // The outbox is the only sender. It records the send (so a dropped
    // connection or a killed app retries it instead of losing it), then sends
    // it over the socket with a REST fallback, in order behind any older
    // message of this chat, and updates this bubble when the outcome is known
    // (see utils/outbox.js and utils/outboxClient.js). Nothing here sends.
    if (!currentUser?.id) {
      // No account to scope it to, so the outbox could neither send nor keep it.
      updateMessageInCache(queryClient, targetConvId, clientId, { status: 'failed', queued: false });
      idbPatchMessage(targetConvId, clientId, { status: 'failed', queued: false }, idbEpochAtSend).catch(() => {});
      return;
    }
    // Ordered per CANONICAL chat: a group addressed by its public id in one
    // send and its internal id in the next must still keep its order.
    const outboxEntry = {
      clientId,
      userId: currentUser.id,
      conversationId: targetConvId,
      ...outboxRouting(targetConvId),
      payload,
      createdAt: Date.now(),
    };
    // Set BEFORE the outbox can finish: a sent or failed outcome clears it, and
    // setting it afterwards would resurrect "Sending…" on a delivered message.
    // `queued` is what keeps the bubble on "Sending…" rather than "Not sent".
    updateMessageInCache(queryClient, targetConvId, clientId, { queued: true });
    idbPatchMessage(targetConvId, clientId, { queued: true }, idbEpochAtSend).catch(() => {});
    await outbox.enqueue(outboxEntry, idbEpochAtSend);
  }, [activeChatId, currentUser, queryClient, releaseLocalPreview, outboxRouting]);

  /**
   * Tap-to-retry for a message that was not delivered. Sends the exact
   * payload the outbox kept, under the same clientId, so a send that did land
   * after all is matched by the server instead of duplicated. False when the
   * message is not in the outbox (one that failed before it existed, or an
   * upload that never finished: those use `retryUpload`).
   */
  const retryFailedMessage = useCallback(async (clientId, conversationId = activeChatId) => {
    if (!clientId || !conversationId) return false;
    updateMessageInCache(queryClient, conversationId, clientId, { status: 'sending', queued: true });
    // On disk too: killed before delivery, the chat would otherwise reopen on
    // the stored "failed" copy while the outbox is still retrying it.
    idbPatchMessage(conversationId, clientId, { status: 'sending', queued: true }, idbMessagesEpoch()).catch(() => {});
    let revived = await outbox.retry(clientId);
    // Not in the outbox (it failed before the outbox existed, was purged after
    // a week, or could not be stored): rebuild the send from the message on
    // screen, under the same clientId so the server still dedupes it.
    if (!revived && currentUser?.id) {
      const payload = sendPayloadFromMessage(findCachedMessage(queryClient, conversationId, clientId), conversationId, clientId);
      if (payload) {
        // The outbox sends it, in order; if storage refuses it, the outbox
        // delivers it once and reports the outcome itself (`settled`).
        const { persisted, settled } = await outbox.enqueue(
          { clientId, userId: currentUser.id, conversationId, ...outboxRouting(conversationId), payload, createdAt: Date.now() },
          idbMessagesEpoch(),
        );
        revived = persisted || settled;
      }
    }
    if (!revived) {
      updateMessageInCache(queryClient, conversationId, clientId, { status: 'failed', queued: false });
      idbPatchMessage(conversationId, clientId, { status: 'failed', queued: false }, idbMessagesEpoch()).catch(() => {});
    }
    return revived;
  }, [queryClient, activeChatId, currentUser, outboxRouting]);

  // Retry a failed media upload with the SAME clientId — appendMessageToCache
  // matches by clientId and updates in place, so no duplicate message/record.
  const retryUpload = useCallback((clientId) => {
    if (!clientId) return;
    const entry = pendingUploadsRef.current.get(clientId);
    // Even if the entry was cleared, the failed message row still holds the File
    // reference via the pending map; if absent we cannot retry (page was reloaded).
    if (!entry?.file) return;
    const a = entry.sendArgs || {};
    updateMessageInCache(queryClient, entry.targetConvId, clientId, { status: 'sending', uploadStatus: 'uploading', uploadProgress: 0 });
    const previousPreview = entry.localPreviewUrl;
    // The new attempt draws its own poster frame; the old one is released once
    // the bubble no longer points at it (the retry's first, synchronous step).
    const previousPoster = entry.localPosterUrl;
    sendMessageOptimistically({
      conversationId: entry.targetConvId,
      text: a.text || '',
      replyTo: a.replyTo,
      mentions: a.mentions || [],
      // A fresh preview per attempt: the previous one may already have been
      // revoked, and re-sending a dead blob: URL is what put one in the cache.
      mediaUrl: (() => {
        try {
          const fresh = URL.createObjectURL(entry.file);
          entry.localPreviewUrl = fresh;
          return fresh;
        } catch (_) {
          return a.mediaUrl;
        }
      })(),
      mediaType: entry.mediaType,
      inviteData: a.explicitInviteData,
      fileObj: entry.file,
      width: entry.width,
      height: entry.height,
      duration: entry.duration,
      clientId,
      tempId: clientId,
    });
    // The bubble now points at the fresh preview. The one it replaces would
    // otherwise stay allocated until the page closes, once per failed retry.
    if (previousPreview && previousPreview !== entry.localPreviewUrl) {
      try { URL.revokeObjectURL(previousPreview); } catch (_) { /* already revoked */ }
    }
    if (previousPoster) {
      try { URL.revokeObjectURL(previousPoster); } catch (_) { /* already revoked */ }
    }
  }, [queryClient, sendMessageOptimistically]);

  // Cancel an in-flight upload — aborts the XHR and removes the optimistic row.
  const cancelUpload = useCallback((clientId) => {
    if (!clientId) return;
    const entry = pendingUploadsRef.current.get(clientId);
    if (entry?.abortController) { try { entry.abortController.abort(); } catch (_) {} }
    pendingUploadsRef.current.delete(clientId);
    // Remove the row FIRST, then revoke. Revoking while the message was still in
    // the cache left a window where a re-render could request the dead blob.
    queryClient.setQueryData(['messages', entry?.targetConvId || activeChatId], (old) => {
      if (!old?.pages) return old;
      return {
        ...old,
        pages: old.pages.map((page) => ({
          ...page,
          messages: (page.messages || []).filter((m) => m.clientId !== clientId && m.tempId !== clientId && m.id !== clientId),
        })),
      };
    });
    idbDeleteMessage(clientId).catch(() => {});
    if (entry?.localPreviewUrl) { try { URL.revokeObjectURL(entry.localPreviewUrl); } catch (_) {} }
    if (entry?.localPosterUrl) { try { URL.revokeObjectURL(entry.localPosterUrl); } catch (_) {} }
  }, [queryClient, activeChatId]);

  const conversationsRef = useRef(conversations);
  useEffect(() => {
    conversationsRef.current = conversations;
  }, [conversations]);

  /**
   * The list says this chat has a newer message than its history holds: the
   * preview moved (a list refetch, a `conversation:updated`) but the
   * `message:new` that should have put it in the chat never arrived here, or
   * the history came from a cache older than it. The database answers:
   * refetch the history. Once per row message, so a server that disagrees
   * with the list cannot start a refetch loop.
   */
  const reconciledRef = useRef(new Set());
  const activeRow = useMemo(
    () => conversations.find((c) => matchesConversationId(c, activeChatId)) || null,
    [conversations, activeChatId],
  );
  useEffect(() => {
    if (!activeChatId || !activeRow || isFetching) return;
    if (!historyBehindPreview(queryClient, activeChatId, activeRow)) return;
    const key = `${activeChatId}|${activeRow.lastMessage.id}`;
    if (reconciledRef.current.has(key)) return;
    reconciledRef.current.add(key);
    queryClient.invalidateQueries({ queryKey: ['messages', activeChatId], exact: true });
  }, [activeChatId, activeRow, historyPages, isFetching, queryClient]);

  // Socket sync & Room Management
  useEffect(() => {
    if (!socket || !activeChatId) return;

    const matchedConv = conversationsRef.current?.find((c) => matchesConversationId(c, activeChatId));

    const aliases = getConversationAliases(matchedConv);
    const allCandidateIds = Array.from(
      new Set([activeChatId, ...aliases].filter(Boolean))
    );

    const joinRooms = () => {
      socket.emit('conversation:join_rooms', { conversationIds: allCandidateIds });
      markSeenIfEligible(isNearBottomRef.current);
    };

    joinRooms();
    socket.on('connect', joinRooms);

    // isMatch only tests conversation-level identifiers (not participant user-IDs).
    // Participant IDs were removed from allCandidateIds / getConversationAliases so
    // messages never leak into unrelated conversations sharing those participants.
    const isMatch = (receivedId, msgObj) => {
      if (receivedId && allCandidateIds.some((id) => String(id) === String(receivedId))) return true;
      if (msgObj) {
        // Only check the canonical conversation fields — never userId-level fields
        const keys = [msgObj.conversationId, msgObj.publicId, msgObj.internalId].filter(Boolean);
        return keys.some((k) => allCandidateIds.some((id) => String(id) === String(k)));
      }
      return false;
    };

    // Single authoritative message:new handler for this conversation.
    const handleIncomingNewMessage = (payload) => {
      const msg = payload?.message || payload;
      const convId = payload?.conversationId || msg?.conversationId;
      if (!isMatch(convId, msg) || !msg) return;

      const isMyMsg = checkIsMe(msg, currentUser);

      // Only write to conversation-level cache keys — never to participant user-ID
      // keys that happened to be in allCandidateIds (already stripped there).
      const keysToUpdate = Array.from(
        new Set(
          [
            activeChatId,
            convId,
            msg.conversationId,
            msg.publicId,
            msg.internalId,
          ].filter(Boolean)
        )
      );

      // Recorded before the cache writes below, so a history request that is
      // still in flight can fold this message back into the page it returns
      // instead of silently overwriting it. See `realtimeRaceBufferRef`.
      keysToUpdate.forEach((key) => rememberRealtimeArrival(key, msg));

      keysToUpdate.forEach((key) => {
        // Only the key the open thread actually reads may be seeded from
        // nothing. The other aliases are background mirrors — seeding those
        // would leave a one-message stub behind for whichever alias the user
        // navigates by next.
        appendMessageToCache(queryClient, key, msg, { createIfMissing: key === activeChatId });
        idbSaveMessages(key, [msg]).catch(console.warn);
      });

      // Preview and order only; the unread count is SocketManager's (it is
      // not counted while this chat is on screen).
      applyMessageToConversationList(queryClient, { ...msg, conversationId: convId || activeChatId });

      if (!isMyMsg) {
        if (msg.id && socket?.connected) {
          socket.emit('message:delivered', {
            conversationId: activeChatId,
            messageId: msg.id,
          });
        }
        markSeenIfEligible(isNearBottomRef.current);
      }
    };

    // Delivery ACK: update our sent message to 'delivered'
    const handleMessageDelivered = (payload) => {
      if (!payload || !isMatch(payload.conversationId)) return;
      const targetId = payload.messageId;

      queryClient.setQueryData(['messages', activeChatId], (oldData) => {
        if (!oldData?.pages) return oldData;
        let hasChanges = false;
        const newPages = oldData.pages.map((page) => {
          if (!page.messages) return page;
          const newMessages = page.messages.map((msg) => {
            if (
              (msg.id === targetId || msg.tempId === targetId || msg.clientId === targetId) &&
              msg.status !== 'read' &&
              msg.status !== 'seen'
            ) {
              hasChanges = true;
              idbPatchMessage(activeChatId, msg.id || msg.tempId, { status: 'delivered' });
              return { ...msg, status: 'delivered' };
            }
            return msg;
          });
          return { ...page, messages: newMessages };
        });
        return hasChanges ? { ...oldData, pages: newPages } : oldData;
      });
    };

    // Seen ACK: mark all my confirmed sent messages as read.
    // NEVER runs on 'sending' — those haven't been confirmed by the server yet.
    // applySeenToCache is defined at hook scope (not here) so the socket ACK
    // callbacks in sendMessageOptimistically can also call it without a stale closure.
    const handleConversationSeen = (data) => {
      const isTargetMatch = isMatch(data?.conversationId) || isMatch(data?.realConvId);
      const isRecipientReader =
        !data?.readerId || String(data.readerId) !== String(currentUser?.id);

      if (!isTargetMatch || !isRecipientReader || !data?.lastReadAt) return;

      // Store for late-ACK back-application
      lastSeenEventRef.current = { conversationId: activeChatId, lastReadAt: data.lastReadAt };
      applySeenToCache(data.lastReadAt);
    };

    // Message update (unsend, edit, etc.) broadcast handler
    const handleMessageUpdated = (payload) => {
      const msgId = payload?.id || payload?.messageId;
      const convId = payload?.conversationId || payload?.publicId || payload?.internalId;
      if (!msgId || !isMatch(convId, payload)) return;

      const isUnsent = payload.state === 'UNSENT' || payload.isUnsent;

      const patch = {
        state: payload.state || 'UNSENT',
        isUnsent,
        text: isUnsent ? 'This message was unsent' : (payload.text || ''),
        payload: isUnsent ? { text: 'This message was unsent' } : (payload.payload || { text: payload.text }),
        mediaUrl: isUnsent ? null : (payload.mediaUrl || null),
        mediaType: isUnsent ? null : (payload.mediaType || null),
        inviteData: isUnsent ? null : (payload.inviteData || null),
        replyTo: isUnsent ? null : (payload.replyTo || null),
      };

      // Update cache and IDB across all candidate conversation keys (activeChatId, publicId, internalId)
      allCandidateIds.forEach((key) => {
        updateMessageInCache(queryClient, key, msgId, patch);
        idbPatchMessage(key, msgId, patch).catch(console.warn);
      });

      if (isUnsent) {
        markUnsentInConversationList(queryClient, {
          ids: allCandidateIds,
          messageId: msgId,
          createdAt: payload.createdAt,
        });
      }
    };

    socket.on('message:new', handleIncomingNewMessage);
    socket.on('message:delivered', handleMessageDelivered);
    socket.on('message:updated', handleMessageUpdated);
    socket.on('messages:seen', handleConversationSeen);
    socket.on('conversation:seen', handleConversationSeen);

    return () => {
      socket.off('connect', joinRooms);
      socket.off('message:new', handleIncomingNewMessage);
      socket.off('message:delivered', handleMessageDelivered);
      socket.off('message:updated', handleMessageUpdated);
      socket.off('messages:seen', handleConversationSeen);
      socket.off('conversation:seen', handleConversationSeen);
    };
  }, [socket, activeChatId, queryClient, currentUser, markSeenIfEligible, applySeenToCache, rememberRealtimeArrival]);

  return {
    messages: allMessages,
    rawPages: historyPages?.pages,
    isLoading: isLoadingMessages,
    // True once the server has authoritatively rejected this conversation id
    // (doesn't exist, or the current user isn't a participant — the backend
    // collapses both into the same 403 so this signal never distinguishes them).
    isError,
    // Older history cannot be fetched offline; a "loading older messages"
    // spinner that never ends would say it is on its way.
    hasMore: hasNextPage && online,
    isLoadingMore: isFetchingNextPage,
    onLoadMore: fetchNextPage,
    sendMessageOptimistically,
    retryUpload,
    retryFailedMessage,
    cancelUpload,
    markSeenIfEligible,
  };
}


/** The cached copy of a message in a chat, matched by id, clientId or tempId. */
function findCachedMessage(queryClient, conversationId, clientId) {
  const data = queryClient.getQueryData(['messages', conversationId]);
  for (const page of data?.pages ?? []) {
    const found = (page.messages ?? []).find((m) =>
      m && (m.clientId === clientId || m.tempId === clientId || m.id === clientId));
    if (found) return found;
  }
  return null;
}

const isBlobUrl = (u) => typeof u === 'string' && u.startsWith('blob:');

/**
 * The send payload for a message that is only on screen, or null when it
 * cannot be rebuilt: a media message whose upload never finished has only a
 * local preview, and that path is the upload retry.
 */
function sendPayloadFromMessage(msg, conversationId, clientId) {
  if (!msg) return null;
  const p = msg.payload || {};
  const mediaUrl = p.mediaUrl ?? msg.mediaUrl;
  if (isBlobUrl(mediaUrl) || ((p.mediaType || msg.mediaType) && !mediaUrl)) return null;
  return {
    tempId: clientId,
    clientId,
    conversationId,
    text: typeof p.text === 'string' ? p.text : (typeof msg.text === 'string' ? msg.text : ''),
    mediaUrl: mediaUrl || undefined,
    thumbnailUrl: isBlobUrl(p.thumbnailUrl) ? undefined : (p.thumbnailUrl || undefined),
    mediaType: p.mediaType ?? msg.mediaType,
    width: p.width || undefined,
    height: p.height || undefined,
    duration: p.duration || undefined,
    mentions: p.mentions ?? [],
    replyToId: msg.replyTo?.id ?? msg.replyToId,
    inviteData: p.inviteData ?? msg.inviteData,
  };
}
