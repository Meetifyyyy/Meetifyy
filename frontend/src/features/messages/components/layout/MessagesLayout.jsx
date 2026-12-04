import { useState, useMemo, useEffect, useCallback } from 'react';
import { slideList } from '../../shared/utils/slideList';
import { useParams, useNavigate, useLocation } from 'react-router-dom';
import { usePageTransition } from '@shared/hooks/usePageTransition';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useAuth } from '@shared/context/AuthContext';
import { usersApi, messagesApi } from '@shared/api/apiClient';
import { IS_MOBILE_BUILD } from '@config';
import { useConversations } from '@shared/hooks/useMessages';
import { useMessageActions, dmBlockStateKey } from '@shared/hooks/useMessageActions';
import { useGroupActions } from '@shared/hooks/useGroupActions';
import { useChatManager } from '../../shared/hooks/useChatManager';
import { matchesConversationId } from '../../shared/utils/cacheUtils';
import { buildDraftConversation, draftUserIdFromConversationId } from '../../shared/utils/draftConversation';
import { prefetchChatHistory, routeIdOf } from '../../shared/utils/prefetchHistory';
import { generateConversationUrl, correctConversationUrl, parseConversationRoute } from '@shared/utils/conversationUrl';
import { showToast } from '@shared/utils/toast';
import { useSmartBack } from '@shared/hooks/useSmartBack';
import { ChevronLeft, ChevronRight, Inbox, MessageSquarePlus, Search } from '@shared/components/icons';

import DMItem from '../../direct-messages/components/sidebar/DMItem';
import GroupItem from '../../group-chats/components/sidebar/GroupItem';

import DMChatArea from '../../direct-messages/components/chat/DMChatArea';
import GroupChatArea from '../../group-chats/components/chat/GroupChatArea';

import DMContextMenu from '../../direct-messages/components/sidebar/DMContextMenu';
import GroupContextMenu from '../../group-chats/components/sidebar/GroupContextMenu';

import GroupInvitePanel from '../../shared/components/GroupInvitePanel';
import GroupPreviewSheet from '../../shared/components/modals/GroupPreviewSheet';
import { newerMembership } from '../../shared/utils/groupMembership';
import NewMessageModal from '../../shared/components/modals/NewMessageModal';
import MuteAlertsModal from '../../shared/components/modals/MuteAlertsModal';
import BlockUserModal from '@shared/components/modals/BlockUserModal';
import ConversationSkeleton from '../../shared/components/skeletons/ConversationSkeleton';
import ConversationEmptyState from '../../shared/components/sidebar/ConversationEmptyState';
import { OfflineState } from '@shared/components/ui/StateViews';
import { useOnlineStatus } from '@shared/lib/networkStatus';

import styles from './MessagesLayout.module.css';
import sidebarStyles from '../../shared/components/sidebar/ConversationList.module.css';
import { GLASS_CIRCLE } from '@shared/components/ui/GlassPill/GlassPill';
import glassStyles from '@shared/components/ui/GlassPill/GlassPill.module.css';

// One canonical prefix for every conversation URL. /inbox/* still resolves —
// the router redirects it here — so old links keep working without the module
// having to carry two parallel URL shapes around.
const MESSAGES_BASE = '/messages';
// How many conversations at the top of the list have their history fetched ahead (app only).
// The top 5 chats: their newest messages are what the app keeps for offline
// (idbMessages), so they are fetched ahead, not only when opened.
const HISTORY_PREFETCH_COUNT = 5;

export default function MessagesLayout() {
  const { param1, param2 } = useParams();
  const navigate = useNavigate();
  // In the app a chat slides in over the list and back out on Back
  // (shared/lib/navigation/pageTransition.js).
  const { open: openPage } = usePageTransition();
  const location = useLocation();
  const queryClient = useQueryClient();
  const goBack = useSmartBack();
  const { currentUser } = useAuth();

  // `conversationsError`, `sendDirectMessage` and `startConversation` were
  // destructured here but never referenced -- dropped rather than migrated.
  const { conversations = [], isLoading: isConversationsLoading } = useConversations();
  const online = useOnlineStatus();
  const {
    reactToMessage, clearChat, toggleBlockUser, createGroupConversation,
    toggleMuteConversation, deleteConversation, acceptRequest,
  } = useMessageActions();
  const { leaveGroup, endGroup, togglePinConversation } = useGroupActions();

  // parseConversationRoute understands both the canonical /messages/:slug/:publicId
  // format and legacy 2-segment links where the id comes first — a naive
  // `param2 || param1` misreads legacy links (id, slug) as (slug, id) and ends up
  // treating the slug string as the conversation id, which can never match.
  const { publicId: routeChatId } = parseConversationRoute(param1, param2);
  const searchParams = useMemo(() => new URLSearchParams(location.search), [location.search]);
  const draftUserId = searchParams.get('user') || location.state?.targetUser?.id;
  const isDraftRoute = routeChatId === 'new' || (routeChatId && String(routeChatId).startsWith('draft_'));

  // The URL owns which conversation is open. Nothing mirrors it in component
  // state: a mirrored copy is what made reloads and Back drop out of the chat,
  // because the copy and the URL could disagree about what was on screen.
  const activeChatId = isDraftRoute
    ? (draftUserId ? `draft_${draftUserId}` : 'new')
    : (routeChatId || null);

  /**
   * The recipient of a draft thread, resolved from the URL rather than trusted
   * to be in router state.
   *
   * A draft has no conversation row and no messages, so the ONLY description of
   * who it is with used to be `location.state.targetUser`, handed over by the
   * component that navigated here. Router state does not survive a reload, is
   * absent on a pasted or bookmarked link, and is dropped by some
   * back/forward restorations — and when it was missing the draft fell back to
   * a placeholder named "New Message". That name then propagated: the header
   * showed it, and ChatDetailsPanel, which builds a synthetic user out of
   * `conversation.name` when it has no `targetUser`, showed "New Message" as
   * the person's profile. Everything looked correct only after the first
   * message, because sending creates the real conversation and the recipient
   * then arrives from the conversation list instead.
   *
   * The user id is already in the URL (`?user=<id>`), which survives all of
   * those, so it is the thing worth reading. Router state still seeds
   * `initialData`, so the common path (clicking Message on a profile) renders
   * the recipient on the first frame with no request and no flash.
   */
  /**
   * Whether this viewer has blocked the draft's recipient.
   *
   * Held in the query cache rather than component state so the write performed
   * by `toggleBlockUser` reaches this component: they are in different trees,
   * and a draft has no conversation row through which the state could travel.
   * `queryFn` returns the default because nothing fetches this; the value only
   * ever arrives from `setQueryData`.
   */
  const { data: draftBlockState } = useQuery({
    queryKey: dmBlockStateKey(draftUserId),
    queryFn: () => ({ isBlockedByMe: false }),
    enabled: Boolean(isDraftRoute && draftUserId),
    staleTime: Infinity,
    gcTime: Infinity,
  });

  const draftTargetFromState = location.state?.targetUser || null;
  const { data: draftTargetUser } = useQuery({
    queryKey: ['user', 'byId', draftUserId],
    queryFn: () => usersApi.getById(draftUserId),
    enabled: Boolean(isDraftRoute && draftUserId),
    initialData:
      draftTargetFromState && String(draftTargetFromState.id) === String(draftUserId)
        ? draftTargetFromState
        : undefined,
    staleTime: 5 * 60 * 1000,
    retry: 1,
  });
  // Deleting the conversation that is currently open has to close it too: the
  // route still names a conversation that no longer exists for this user, and
  // leaving it mounted would refetch a 404 (or worse, keep rendering the
  // history from cache). Navigating first means the thread unmounts before the
  // purge lands, so nothing re-reads the caches on their way out.
  /*
   * Muting asks first. It silences a whole chat and is easy to trigger by
   * accident from a long-press or right-click, and nothing on the row says it
   * happened. Unmuting needs no question: it only brings notifications back.
   */
  const [muteTarget, setMuteTarget] = useState(null);
  const requestMute = useCallback((conv) => {
    if (!conv) return;
    if (conv.muted ?? conv.isMuted) {
      toggleMuteConversation(conv.id);
      return;
    }
    setMuteTarget(conv);
  }, [toggleMuteConversation]);

  const handleDeleteConversation = useCallback((conv) => {
    if (!conv) return;
    if (activeChatId && matchesConversationId(conv, activeChatId)) {
      navigate('/messages', { replace: true });
    }
    deleteConversation(conv.id);
  }, [activeChatId, navigate, deleteConversation]);

  // Mobile shows the list and the thread as two screens of one stack; which one
  // is visible is purely a function of whether the URL names a conversation.
  const showChatOnMobile = !!activeChatId;

  const handleBack = () => {
    // Closing a thread is a real back step, so pop the history entry that
    // opening it pushed. goBack falls back to the conversation list when there
    // is nothing behind us (deep link, refresh, new tab).
    goBack(MESSAGES_BASE);
  };

  const handleSelectChat = (id, selectedConv) => {
    const targetConv = selectedConv || conversations.find(c => String(c.id) === String(id) || String(c.publicId) === String(id));
    const targetId = targetConv?.publicId || targetConv?.id || id;

    const targetPath = generateConversationUrl(targetConv || { id: targetId }, currentUser?.id, MESSAGES_BASE);
    if (targetPath === location.pathname) return;

    // PUSH, not replace. Opening a conversation is a navigation the user can
    // back out of; replacing here is what made browser Back leave Messages
    // entirely instead of returning to the conversation list.
    openPage(targetPath, { state: location.state });
  };

  /**
   * A chat's first page, fetched before it is opened (see
   * shared/utils/prefetchHistory): on the press that opens it, and, in the
   * app, for the conversations at the top of the list once it is idle. Those
   * are the ones a returning user opens, and a first open then slides in the
   * messages themselves instead of a skeleton they replace a moment later.
   * Not on Save-Data, not offline, and not while a chat is open.
   */
  const prefetchChat = useCallback(
    (conv) => prefetchChatHistory(queryClient, routeIdOf(conv), messagesApi),
    [queryClient],
  );
  useEffect(() => {
    if (!IS_MOBILE_BUILD || !online || isConversationsLoading || activeChatId) return undefined;
    if (typeof navigator !== 'undefined' && navigator.connection?.saveData) return undefined;
    const top = conversations.slice(0, HISTORY_PREFETCH_COUNT);
    if (top.length === 0) return undefined;
    const run = () => top.forEach((conv) => prefetchChat(conv));
    if (typeof window.requestIdleCallback === 'function') {
      const id = window.requestIdleCallback(run, { timeout: 2000 });
      return () => window.cancelIdleCallback(id);
    }
    const timer = setTimeout(run, 500);
    return () => clearTimeout(timer);
  }, [online, isConversationsLoading, activeChatId, conversations, prefetchChat]);

  const [searchVal, setSearchVal] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [showRequests, setShowRequests] = useState(false);
  const [contextMenu, setContextMenu] = useState(null);

  const {
    messages: allMessages,
    rawPages,
    isLoading: isMessagesLoading,
    isError: isMessagesError,
    hasMore: hasNextPage,
    isLoadingMore: isFetchingNextPage,
    onLoadMore: fetchNextPage,
    sendMessageOptimistically,
    retryUpload,
    retryFailedMessage,
    cancelUpload,
    markSeenIfEligible
  } = useChatManager(activeChatId, 'messages', currentUser);

  const isKnownConversation = useMemo(() => {
    if (!activeChatId || isDraftRoute) return true;
    return conversations.some((c) => matchesConversationId(c, activeChatId));
  }, [conversations, activeChatId, isDraftRoute]);

  // useChatManager never fetches history for ids carrying the temp_/c_temp_
  // prefixes reserved for not-yet-synced local records — matches its `enabled`
  // guard. Those ids can never resolve, so there's no fetch to wait on.
  const canFetchMessages = !!activeChatId && !String(activeChatId).startsWith('temp_') && !String(activeChatId).startsWith('c_temp_');

  // True once we can say with certainty that the id in the URL is not a real,
  // accessible conversation: the sidebar's own conversation list has finished
  // loading and doesn't contain it, AND either the backend has authoritatively
  // rejected it (404/403, collapsed into the same error by design) or the id
  // is shaped such that it was never going to be fetched at all.
  const isChatInvalid = (
    !!activeChatId &&
    !isDraftRoute &&
    !isKnownConversation &&
    !isConversationsLoading &&
    (canFetchMessages ? (!isMessagesLoading && isMessagesError) : true)
  );

  // Find active conversation and merge history messages
  const baseConv = useMemo(() => {
    if (!activeChatId) return null;
    const found = conversations.find((c) => matchesConversationId(c, activeChatId));
    if (found) return found;

    if (String(activeChatId).startsWith('draft_') || isDraftRoute || draftUserId) {
      const targetId = draftUserId || draftUserIdFromConversationId(activeChatId);
      return buildDraftConversation({
        conversationId: activeChatId,
        targetUserId: targetId,
        // Resolved from the URL, not trusted to be in router state.
        targetUser: draftTargetUser || draftTargetFromState || null,
        currentUser,
        isBlockedByMe: Boolean(draftBlockState?.isBlockedByMe),
      });
    }

    return { id: activeChatId };
  }, [conversations, activeChatId, isDraftRoute, draftUserId, draftTargetUser, draftTargetFromState, draftBlockState, currentUser]);

  const activeConv = useMemo(() => {
    if (!baseConv) return null;
    const initialPage = rawPages?.[0];
    const latestPage = rawPages?.[rawPages.length - 1];

    const isGroupConv = baseConv.type === 'GROUP' || !!baseConv.isGroup;

    const otherMsg = (allMessages || []).find(m => m.from === 'them' || (m.senderId && String(m.senderId) !== String(currentUser?.id)));
    const inferredName = baseConv.name || initialPage?.name || otherMsg?.senderName || 'Chat';

    const inferredAvatar = isGroupConv
      ? (baseConv.avatarKey || baseConv.avatar || null)
      : (baseConv.avatar || initialPage?.avatar || otherMsg?.senderAvatar || null);

    // Opened by deep link or reload before the conversation list arrived: the
    // history response carries no name or avatar, so until the list (or a
    // message from the other side) supplies one there is nothing true to show.
    // The header renders a placeholder block for this instead of the literal
    // fallback name "Chat" with a generic avatar.
    const identityPending = !baseConv.isDraft && !baseConv.name && !initialPage?.name && !otherMsg && isConversationsLoading;

    // The viewer's membership: the list row and the history response both
    // state it, and they can disagree while one of them is behind (a removal
    // that landed after history was fetched, or a deep-linked group the list
    // never covered). The one the server stamped later is current.
    // A row whose type is not known yet (a deep-linked group the list has
    // not loaded) is included: its history is the only statement there is.
    const membership = isGroupConv || !baseConv.type
      ? newerMembership(
          { isMember: baseConv.isMember, membershipChangedAt: baseConv.membershipChangedAt },
          { isMember: initialPage?.isMember, membershipChangedAt: initialPage?.membershipChangedAt },
        )
      : null;

    return {
      ...baseConv,
      ...(membership
        ? {
            isMember: membership.isMember,
            membershipChangedAt: membership.membershipChangedAt,
          }
        : {}),
      name: inferredName,
      identityPending,
      avatar: inferredAvatar,
      messages: allMessages,
      participants: initialPage?.participants || baseConv.participants || baseConv.members || [],
      // The history response answers this for any thread, including one reached
      // by a deep link that the conversation list's first page never covered —
      // which is the case that previously left the composer enabled until a
      // send came back refused. Prefer it over the list's copy: it is fetched
      // for the thread that is actually open.
      canSendMessages:
        initialPage?.canSendMessages ?? baseConv.canSendMessages,
      // Same reasoning for the deletion state: a thread opened by deep link
      // must know its partner is gone on first paint, not after a refused send.
      targetUserUnavailable:
        initialPage?.targetUserUnavailable ?? baseConv.targetUserUnavailable,
      nextCursor: latestPage?.nextCursor || null,
    };
  }, [baseConv, allMessages, rawPages, currentUser?.id, isConversationsLoading]);

  /*
   * Blocking (and unblocking) is asked first. A block is mutual, severs the
   * follows between the two people and leaves the chat read-only, and the buttons
   * that trigger it - in the contact details and in the "you blocked this person"
   * strip - say none of that. Both go through here so they cannot disagree.
   */
  const [blockTarget, setBlockTarget] = useState(null);
  const requestBlock = useCallback((targetId, currentlyBlocked) => {
    if (!targetId) return;
    const sameChat = (c) => c && (String(c.userId) === String(targetId) || String(c.targetUser?.id) === String(targetId));
    const conv = sameChat(activeConv) ? activeConv : (conversations || []).find(sameChat);
    setBlockTarget({
      targetId,
      currentlyBlocked: Boolean(currentlyBlocked),
      name: conv?.targetUser?.displayName || conv?.name || conv?.targetUser?.username || '',
    });
  }, [activeConv, conversations]);

  // URL sync
  useEffect(() => {
    if (!activeChatId || !activeConv || activeConv.isDraft) return;
    const targetPath = correctConversationUrl(activeConv, currentUser?.id, MESSAGES_BASE);
    if (location.pathname !== targetPath && targetPath !== location.pathname) {
      // The query goes along: `?panel=requests` (an admin's push for a request
      // to join) is read by the group's screen once the address is settled.
      navigate(`${targetPath}${location.search}`, { replace: true, state: location.state });
    }
  }, [activeChatId, activeConv, currentUser?.id, location.pathname, location.search, location.state, navigate]);

  const handleSendMessage = async (convId, text, replyTo, mentions, mediaUrl, mediaType, explicitLinkPreview, explicitInviteData, options) => {
    if (activeConv?.isDraft) {
      const targetId = activeConv.targetUserId || activeConv.targetUser?.id;
      if (targetId) {
        try {
          const { dmApi } = await import('@shared/api/apiClient');
          const res = await dmApi.startDM(targetId);
          const realId = res?.publicId || res?.id;
          if (realId) {
            queryClient.invalidateQueries({ queryKey: ['conversations'] });
            // REPLACE: the draft URL was never a place worth returning to, so
            // the real conversation takes its slot in the stack rather than
            // adding one Back press that lands on an empty draft.
            navigate(`${MESSAGES_BASE}/${realId}`, { replace: true, state: location.state });
            await sendMessageOptimistically(realId, text, replyTo, mentions, mediaUrl, mediaType, explicitLinkPreview, explicitInviteData, options);
            return;
          }
        } catch (err) {
          console.error('Failed to create conversation on send:', err);
          showToast('Message failed to send', 'error');
          return;
        }
      }
    }
    return sendMessageOptimistically(convId, text, replyTo, mentions, mediaUrl, mediaType, explicitLinkPreview, explicitInviteData, options);
  };

  // Strangers waiting to be accepted. One who is blocked is no longer waiting.
  const requests = useMemo(
    () => (conversations || []).filter((c) => c.isRequest && !c.blocked && !c.isBlockedByMe && !c.isBlockedByThem),
    [conversations],
  );
  const newRequests = requests.filter((c) => c.unread > 0).length;

  const acceptRequestFrom = async (conv) => {
    if (await acceptRequest(conv.id)) setShowRequests(false);
  };

  const filteredConvs = useMemo(() => {
    return (showRequests ? requests : (conversations || []).filter((c) => !c.isRequest))
      .filter(c => !c.isDraft && !String(c.id).startsWith('draft_'))
      .filter(c => {
        if (!searchVal.trim()) return true;
        const term = searchVal.toLowerCase();
        return (c.name || '').toLowerCase().includes(term) || (c.lastMsg || c.lastMessageText || '').toLowerCase().includes(term);
      })
      // Mirrors the server's ordering exactly (pinned first, then by pin time,
      // then by recent activity) so the list can re-sort itself the instant a
      // pin is tapped and land on the same order the next fetch returns —
      // no refetch, and no visible reshuffle when one eventually happens.
      .sort((a, b) => {
        const aPinned = Boolean(a.pinned ?? a.isPinned);
        const bPinned = Boolean(b.pinned ?? b.isPinned);
        if (aPinned !== bPinned) return aPinned ? -1 : 1;
        if (aPinned && bPinned) {
          const pinA = a.pinnedAt ? new Date(a.pinnedAt).getTime() : 0;
          const pinB = b.pinnedAt ? new Date(b.pinnedAt).getTime() : 0;
          if (pinA !== pinB) return pinB - pinA;
        }
        const timeA = a.updatedAt ? new Date(a.updatedAt).getTime() : 0;
        const timeB = b.updatedAt ? new Date(b.updatedAt).getTime() : 0;
        return timeB - timeA;
      });
  }, [conversations, requests, showRequests, searchVal]);

  const handleContextMenu = (e, convId) => {
    e.preventDefault();
    const conv = conversations.find(c => String(c.id) === String(convId));
    if (!conv) return;
    setContextMenu({ conv, x: e.clientX, y: e.clientY });
  };

  const handleStartChat = (targetUser) => {
    setIsModalOpen(false);
    if (!targetUser?.id) return;
    const existing = (conversations || []).find(c => {
      if (c.isGroup || String(c.id).startsWith('c_')) return false;
      const otherId = c.targetUser?.id || c.otherUser?.id || c.userId || c.participants?.find(p => String(p.userId || p.id) !== String(currentUser?.id))?.userId;
      return String(otherId) === String(targetUser.id);
    });
    if (existing?.publicId || existing?.id) {
      handleSelectChat(existing.publicId || existing.id);
    } else {
      navigate(`${MESSAGES_BASE}/new?user=${targetUser.id}`, { state: { targetUser } });
    }
  };

  const handleCreateGroup = async (groupName, userIds) => {
    const newConvId = await createGroupConversation(groupName, userIds);
    // Refused: stays open, so the people picked can be changed.
    if (!newConvId) return;
    setIsModalOpen(false);
    handleSelectChat(newConvId);
  };


  const getConvType = (c) => {
    if (!c) return 'dm';
    if (c.type === 'GROUP' || c.isGroup || String(c.id).startsWith('c_') || c.isCampusGroup) return 'group';
    return 'dm';
  };

  return (
    <div className={styles.page}>
      <div className={`${styles.messagesLayout}${showChatOnMobile ? ` ${styles.showChat}` : ''}`}>
        
        {/* SIDEBAR */}
        <div className={`${sidebarStyles.msgConvList}${showChatOnMobile ? ` ${sidebarStyles.hideOnMobile}` : ''}`} data-slide-list>
          <div className={sidebarStyles.headerWrapper}>
            <div className={sidebarStyles.msgConvHeader}>
              <div className={sidebarStyles.titleGroup}>
                {showRequests && (
                  <button
                    type="button"
                    className={`${sidebarStyles.requestsBack} ${GLASS_CIRCLE}`}
                    data-glass=""
                    onClick={() => slideList('close', () => setShowRequests(false))}
                    aria-label="Back to messages"
                  >
                    <ChevronLeft size={20} />
                  </button>
                )}
                <h2 className={sidebarStyles.msgConvTitle}>{showRequests ? 'Requests' : 'Messages'}</h2>
              </div>
            </div>

            <div className={sidebarStyles.searchRow}>
              <div className={sidebarStyles.msgConvSearch}>
                <Search size={16} className={sidebarStyles.searchIcon} />
                <input 
                  type="text" 
                  className={sidebarStyles.msgSearchInput} 
                  placeholder="Search conversations..." 
                  value={searchVal}
                  onChange={(e) => setSearchVal(e.target.value)}
                />
              </div>
              <button 
                className={`${sidebarStyles.msgNewBtn} ${glassStyles.glass} ${glassStyles.circle} ${glassStyles.primary}`}
                data-glass=""
                title="New Message" 
                onClick={() => setIsModalOpen(true)}
                aria-label="New Message"
              >
                <MessageSquarePlus size={20} />
              </button>
            </div>

          </div>

          {/* data-offline-keep: the avatars drawn here are stored for offline
              (mobile/offlineFeedMedia.js). */}
          <div className={sidebarStyles.msgConvScroll} data-offline-keep="conversations">
            {!showRequests && !searchVal && !isConversationsLoading && (
              <button type="button" className={sidebarStyles.requestsRow} onClick={() => slideList('open', () => setShowRequests(true))}>
                <Inbox size={18} aria-hidden="true" />
                <span className={sidebarStyles.requestsLabel}>Requests</span>
                {newRequests > 0 && (
                  <span className={sidebarStyles.convBadge} aria-label={`${newRequests} new`}>{newRequests}</span>
                )}
                <ChevronRight size={16} aria-hidden="true" />
              </button>
            )}
            {isConversationsLoading ? (
              <ConversationSkeleton count={7} />
            ) : filteredConvs.length === 0 && !online && conversations.length === 0 ? (
              // Offline with no saved inbox: not "no conversations yet".
              <OfflineState message="Your conversations will load when you are back online." />
            ) : filteredConvs.length === 0 && showRequests && !searchVal ? (
              <p className={sidebarStyles.requestsEmpty}>
                No requests. Messages from people you don’t follow wait here until you accept them.
              </p>
            ) : filteredConvs.length === 0 ? (
              <ConversationEmptyState
                searchVal={searchVal}
                onClearSearch={() => setSearchVal('')}
                onNewMessage={() => setIsModalOpen(true)}
              />
            ) : (
              filteredConvs.map((conv) => {
                const type = getConvType(conv);
                if (type === 'group') {
                  return (
                    <GroupItem
                      key={conv.id}
                      conv={conv}
                      activeChatId={activeChatId}
                      onSelect={handleSelectChat}
                      onPrefetch={prefetchChat}
                      onContextMenu={handleContextMenu}
                    />
                  );
                }
                return (
                  <DMItem
                    key={conv.id}
                    conv={conv}
                    activeChatId={activeChatId}
                    onSelect={handleSelectChat}
                    onPrefetch={prefetchChat}
                    onContextMenu={handleContextMenu}
                  />
                );
              })
            )}
            {/* Offline, the device keeps only the first 20 conversations; the
                rest of the list is shown loading until the network is back. */}
            {!online && !isConversationsLoading && !searchVal && filteredConvs.length > 0 && (
              <ConversationSkeleton count={3} />
            )}
          </div>
        </div>

        {/* CHAT AREA */}
        {(() => {
          const type = activeConv ? getConvType(activeConv) : 'dm';
          const paginationProps = {
            hasMore: !!hasNextPage,
            isLoadingMore: isFetchingNextPage,
            onLoadMore: () => {
              if (hasNextPage && !isFetchingNextPage) {
                fetchNextPage();
              }
            },
            onMarkSeen: markSeenIfEligible,
            onRetryUpload: retryUpload,
            onRetrySend: retryFailedMessage,
            onCancelUpload: cancelUpload,
          };

          const activeKey = activeChatId || activeConv?.id || 'chat';

          // The id in the URL is real but this user cannot open it. That is
          // exactly what an invite link looks like before it is accepted, so
          // offer the invite instead of a dead "Chat not found". The panel
          // falls back to the not-found state itself when the id turns out not
          // to be a joinable group.
          if (isChatInvalid) {
            return (
              <GroupInvitePanel
                key={`invite-${activeKey}`}
                groupId={activeChatId}
                showChatOnMobile={showChatOnMobile}
                onBack={handleBack}
              />
            );
          }

          if (type === 'group') {
            return (
              <GroupChatArea
                key={activeKey}
                conversation={activeConv}
                onSendMessage={sendMessageOptimistically}
                onReactMessage={reactToMessage}
                onLeaveGroup={leaveGroup}
                onEndGroup={endGroup}
                onClearChat={clearChat}
                onBack={handleBack}
                onNewMessage={() => setIsModalOpen(true)}
                showChatOnMobile={showChatOnMobile}
                isLoading={isConversationsLoading || (isMessagesLoading && allMessages.length === 0)}
                notFound={isChatInvalid}
                {...paginationProps}
              />
            );
          }
          return (
            <DMChatArea
              key={activeKey}
              conversation={activeConv}
              onSendMessage={handleSendMessage}
              onReactMessage={reactToMessage}
              onClearChat={clearChat}
              onBlockUser={requestBlock}
              onAcceptRequest={acceptRequestFrom}
              onDeleteRequest={handleDeleteConversation}
              onBack={handleBack}
              onNewMessage={() => setIsModalOpen(true)}
              showChatOnMobile={showChatOnMobile}
              isLoading={activeConv?.isDraft ? false : (isConversationsLoading || (isMessagesLoading && allMessages.length === 0))}
              notFound={isChatInvalid}
              {...paginationProps}
            />
          );
        })()}

      </div>

      {/* An invite link (/g/<code>) opened: the group preview over the inbox.
          Closing it drops the code from history, so Back does not reopen it. */}
      {typeof location.state?.groupInvite?.code === 'string' && (
        <GroupPreviewSheet
          key={location.state.groupInvite.code}
          code={location.state.groupInvite.code}
          onClose={() => navigate(`${location.pathname}${location.search}`, { replace: true, state: null })}
        />
      )}

      {/* CONTEXT MENUS & MODALS */}
      {contextMenu && (() => {
        const type = getConvType(contextMenu.conv);
        if (type === 'group') {
          return (
            <GroupContextMenu
              conv={contextMenu.conv}
              position={{ x: contextMenu.x, y: contextMenu.y }}
              onClose={() => setContextMenu(null)}
              onMute={() => requestMute(contextMenu.conv)}
              onPin={() => togglePinConversation(contextMenu.conv.id)}
              onLeave={() => leaveGroup(contextMenu.conv.id)}
            />
          );
        }
        return (
          <DMContextMenu
            conv={contextMenu.conv}
            position={{ x: contextMenu.x, y: contextMenu.y }}
            onClose={() => setContextMenu(null)}
            onMute={() => requestMute(contextMenu.conv)}
            onPin={() => togglePinConversation(contextMenu.conv.id)}
            onDelete={() => handleDeleteConversation(contextMenu.conv)}
          />
        );
      })()}

      {blockTarget && (
        <BlockUserModal
          name={blockTarget.name}
          isBlocked={blockTarget.currentlyBlocked}
          onCancel={() => setBlockTarget(null)}
          onConfirm={() => {
            toggleBlockUser(blockTarget.targetId, blockTarget.currentlyBlocked);
            setBlockTarget(null);
          }}
        />
      )}

      {muteTarget && (
        <MuteAlertsModal
          onCancel={() => setMuteTarget(null)}
          onConfirm={() => {
            toggleMuteConversation(muteTarget.id);
            setMuteTarget(null);
          }}
        />
      )}

      {isModalOpen && (
        <NewMessageModal
          onClose={() => setIsModalOpen(false)}
          onStartChat={handleStartChat}
          onCreateGroup={handleCreateGroup}
        />
      )}
    </div>
  );
}
