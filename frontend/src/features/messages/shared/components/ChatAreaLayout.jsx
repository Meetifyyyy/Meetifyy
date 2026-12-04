import { Suspense, lazy, useCallback, useRef, useEffect } from 'react';
import { Plus, Search, Send, X } from '@shared/components/icons';
import { useMediaViewerActions } from '@shared/context/MediaViewerContext';
import { useMessageActions } from '@shared/hooks/useMessageActions';
import ChatMessageList from './ChatMessageList';
import ChatInputArea from './ChatInputArea';
import MessageContextMenu from './MessageContextMenu';
import ChatDetailsPanel from './details/ChatDetailsPanel';
import ConfirmModal from '@shared/components/modals/ConfirmModal';
import NotFoundState from '@shared/components/ui/NotFoundState';
import { useOverlayBack } from '@shared/hooks/useOverlayBack';
import { chatMediaItem } from '../utils/chatMediaItem';
import { forwardedInviteData } from '../utils/forwardDelivery';
import { KEYBOARD_OVERLAYS_PAGE } from '@shared/utils/keyboardOverlay';
import styles from './ChatAreaLayout.module.css';
import { focusText, mayFocusText } from '@shared/utils/textFocus';

const ShareSheet = lazy(() => import('@shared/components/share/ShareSheet'));

export default function ChatAreaLayout({
  conversation,
  currentUser,
  users,
  showChatOnMobile,
  isLoading,
  notFound,
  hasMore,
  isLoadingMore,
  onLoadMore,
  onMarkSeen,
  onRetryUpload,
  onRetrySend,
  onCancelUpload,
  onSendMessage,
  onBack,
  onNewMessage,

  typingUsers,
  isTyping,
  handleKeystroke,
  stopTypingNow,

  replyingTo,
  setReplyingTo,
  contextMenuState,
  openContextMenu,
  closeContextMenu,
  unsendConfirmMsg,
  setUnsendConfirmMsg,
  forwardingMsg,
  setForwardingMsg,
  showDetails,
  setShowDetails,
  showSearch,
  setShowSearch,
  searchQuery,
  setSearchQuery,
  openSearch,
  closeSearch,
  handleCopyMessage,
  handleUnsend,
  handleDeleteForMe,

  header,
  emptyIcon = null,
  emptyLabel = 'Your messages',
  emptyDescription = 'Send a private message to someone on campus, or start a group chat.',
  inputDisabled = false,
  inputDisabledReason = null,
  request,
  extraModals = null,
  // Contact-details actions, supplied by the DM screen.
  onBlockUser = null,
  onClearChat = null,
  // The details page to open on ('requests'), when something asked for it.
  detailsInitialPage = null,
  // A group's requests to join, for its owner and admins (GroupChatArea).
  adminUpdates = null,
  onReviewRequests,

  // Whether to show avatar next to typing bubble (groups only)
  _showTypingAvatar = false,
}) {
  const { openViewer } = useMediaViewerActions();
  const { sendDirectMessage } = useMessageActions();

  const searchInputRef = useRef(null);

  const handleCloseSearch = useCallback(() => {
    if (typeof closeSearch === 'function') {
      closeSearch();
    } else {
      setShowSearch?.(false);
      setSearchQuery?.('');
    }
  }, [closeSearch, setShowSearch, setSearchQuery]);

  const handleOpenSearch = useCallback(() => {
    if (typeof openSearch === 'function') {
      openSearch();
    } else {
      setShowDetails?.(false);
      setShowSearch?.(true);
    }
  }, [openSearch, setShowDetails, setShowSearch]);

  const closeDetails = useCallback(() => setShowDetails?.(false), [setShowDetails]);

  // Use overlay back without pushing synthetic history states to eliminate history racing & flicker
  useOverlayBack(Boolean(showSearch), handleCloseSearch, { pushHistoryState: false });

  // Auto-focus search input whenever search opens
  useEffect(() => {
    if (showSearch) {
      const timer = setTimeout(() => {
        if (!mayFocusText()) return;
        searchInputRef.current?.focus();
        searchInputRef.current?.select();
      }, 30);
      return () => clearTimeout(timer);
    }
  }, [showSearch]);

  const messages = conversation?.messages || [];



  if (notFound) {
    return (
      <div className={`${styles.chatArea} ${showChatOnMobile ? styles.chatAreaVisible : ''}`}>
        <NotFoundState type="chat" coverPage={false} onAction={onBack} actionLabel="Back to Messages" />
      </div>
    );
  }

  if (!conversation) {
    return (
      <div className={`${styles.chatArea} ${showChatOnMobile ? styles.chatAreaVisible : ''}`}>
        <div className={styles.emptyState}>
          <div className={styles.emptyStateIcon} aria-hidden="true">{emptyIcon || <Send size={34} strokeWidth={1.6} className={styles.emptyStatePlane} />}</div>
          <h3 className={styles.emptyStateTitle}>{emptyLabel}</h3>
          {emptyDescription && <p className={styles.emptyStateDesc}>{emptyDescription}</p>}
          {onNewMessage && (
            <button type="button" className={styles.emptyStateBtn} onClick={onNewMessage}>
              <Plus size={18} strokeWidth={2.4} aria-hidden="true" />
              <span>Start a conversation</span>
            </button>
          )}
        </div>
      </div>
    );
  }

  if (showDetails) {
    return (
      <div className={`${styles.chatArea} ${showChatOnMobile ? styles.chatAreaVisible : ''}`}>
        <ChatDetailsPanel
          conversation={conversation}
          initialPage={detailsInitialPage}
          onBack={closeDetails}
          onSearch={handleOpenSearch}
          onBlockUser={onBlockUser}
          onClearChat={onClearChat ? () => onClearChat(conversation.id) : undefined}
        />
      </div>
    );
  }

  return (
    <div className={`${styles.chatArea} ${showChatOnMobile ? styles.chatAreaVisible : ''}`}>
      {header}

      {showSearch && (
        <div className={styles.searchBar}>
          <Search size={16} className={styles.searchIcon} />
          <input
            ref={searchInputRef}
            type="text"
            className={styles.searchInput}
            placeholder="Find in chat..."
            value={searchQuery || ''}
            onChange={(e) => setSearchQuery?.(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Escape') {
                e.preventDefault();
                handleCloseSearch();
              }
            }}
            aria-label="Find in chat"
            autoFocus={mayFocusText()}
          />
          {searchQuery && (
            <button
              type="button"
              className={styles.searchAction}
              onClick={() => {
                setSearchQuery?.('');
                focusText(searchInputRef.current);
              }}
            >
              Clear
            </button>
          )}
          <button
            type="button"
            className={styles.searchAction}
            onClick={handleCloseSearch}
            aria-label="Close search"
          >
            <X size={18} />
          </button>
        </div>
      )}

      <div className={styles.chatBody}>
        <ChatMessageList
          key={conversation?.internalId || conversation?.publicId || conversation?.id || 'chat-list'}
          isLoading={isLoading}
          messages={messages}
          conversation={conversation}
          currentUser={currentUser}
          users={users}
          searchQuery={searchQuery}
          isTyping={isTyping}
          typingUsers={typingUsers}
          hasMore={hasMore}
          isLoadingMore={isLoadingMore}
          onLoadMore={onLoadMore}
          onContextMenu={openContextMenu}
          onReplyTo={setReplyingTo}
          onOpenMediaModal={(url, type, extra) => openViewer([chatMediaItem(url, type, extra)], 0)}
          onMarkSeen={onMarkSeen}
          onRetryUpload={onRetryUpload}
          onRetrySend={onRetrySend}
          onCancelUpload={onCancelUpload}
          adminUpdates={adminUpdates}
          onReviewRequests={onReviewRequests}
        />
      </div>

      <ChatInputArea
        conversation={conversation}
        onSend={onSendMessage}
        onTyping={handleKeystroke}
        stopTypingNow={stopTypingNow}
        replyingTo={replyingTo}
        onCancelReply={() => setReplyingTo(null)}
        disabled={inputDisabled}
        disabledReason={inputDisabledReason}
        onBlockUser={onBlockUser}
        request={request}
        keyboardDock={KEYBOARD_OVERLAYS_PAGE}
      />

      {contextMenuState && (
        <MessageContextMenu
          msg={contextMenuState.msg}
          position={{ x: contextMenuState.x, y: contextMenuState.y }}
          currentUser={currentUser}
          onClose={closeContextMenu}
          onReply={() => { setReplyingTo(contextMenuState.msg); closeContextMenu(); }}
          onCopy={() => { handleCopyMessage(contextMenuState.msg); closeContextMenu(); }}
          onUnsend={() => { setUnsendConfirmMsg(contextMenuState.msg); closeContextMenu(); }}
          onDeleteForMe={() => { handleDeleteForMe(contextMenuState.msg); closeContextMenu(); }}
          onForward={() => { setForwardingMsg(contextMenuState.msg); closeContextMenu(); }}
        />
      )}

      {unsendConfirmMsg && (
        <ConfirmModal
          title="Unsend message"
          desc="This message will be removed for everyone in this chat."
          confirmText="Unsend"
          cancelText="Cancel"
          visible={Boolean(unsendConfirmMsg)}
          onConfirm={handleUnsend}
          onCancel={() => setUnsendConfirmMsg(null)}
          isDestructive={true}
          centered
        />
      )}

      {forwardingMsg && (
        <Suspense fallback={null}>
          <ShareSheet
            isOpen
            onClose={() => setForwardingMsg(null)}
            forward={{
              // Same send as before: the client id comes from the sheet's
              // operation id, so a retry is recognised by the server rather
              // than delivered twice.
              send: (id, clientId, sendOptions) => sendDirectMessage(
                id,
                {
                  text: forwardingMsg.text || forwardingMsg.payload?.text || '',
                  mediaUrl: forwardingMsg.mediaUrl || forwardingMsg.payload?.mediaUrl || null,
                  mediaType: forwardingMsg.mediaType || forwardingMsg.payload?.mediaType || null,
                  inviteData: forwardedInviteData(forwardingMsg),
                },
                undefined, undefined, undefined, undefined, undefined, undefined,
                // The sheet passes `deferListRefresh`: it refreshes the list once.
                { tempId: clientId, ...sendOptions },
              ),
            }}
          />
        </Suspense>
      )}

      {extraModals}
    </div>
  );
}
