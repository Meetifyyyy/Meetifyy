import { useChatAreaState } from '@features/messages/shared/hooks/useChatAreaState';
import { useMessagingEligibility } from '@shared/hooks/useMessagingEligibility';
import { resolveComposerState } from '@shared/utils/messagingEligibility';
import ChatAreaLayout from '@features/messages/shared/components/ChatAreaLayout';
import { useClearChatConfirm } from '@features/messages/shared/components/modals/ClearChatModal';
import DMChatHeader from './DMChatHeader';

export default function DMChatArea({
  conversation,
  onSendMessage,
  onReactMessage,
  onClearChat,
  onBlockUser,
  onAcceptRequest,
  onDeleteRequest,
  onBack,
  onNewMessage,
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
}) {
  const state = useChatAreaState(conversation);
  // Clearing is confirmed first (ClearChatModal); the menus open the dialog.
  const clearChat = useClearChatConfirm(conversation, conversation?.isDraft ? undefined : onClearChat);

  // Mutual: the composer is disabled whichever side placed the block.
  const isBlocked = Boolean(
    conversation?.isBlockedByMe ||
    conversation?.isBlockedByThem ||
    conversation?.blocked ||
    // A deleted partner closes the thread for writes the same way a block
    // does; the history stays readable, which is the whole point.
    conversation?.targetUserUnavailable ||
    conversation?.targetUser?.isDeleted,
  );

  // Messaging requires BOTH people to be verified. The conversation itself
  // still opens and its history still renders — only the composer is replaced,
  // and it comes back on its own the moment both sides are eligible again.
  const { canSend, reason: unavailableReason } = useMessagingEligibility(conversation);

  // One resolver, shared with the group chat area, so the precedence between a
  // block and a verification lapse cannot drift between the two surfaces.
  const composer = resolveComposerState({
    isBlockedByMe: Boolean(conversation?.isBlockedByMe),
    isBlocked,
    canSend,
    verificationReason: unavailableReason,
  });

  // A stranger's chat waiting to be accepted. A block or a deleted account says
  // so instead, as in any other chat.
  const request = conversation?.isRequest && !isBlocked
    ? { onAccept: () => onAcceptRequest?.(conversation), onDelete: () => onDeleteRequest?.(conversation) }
    : null;

  return (
    <>
      <ChatAreaLayout
        {...state}
        conversation={conversation}
        // Block and Clear live in the contact details now, so they are handed down
        // to it. Blocking is about the PERSON and works before a conversation
        // exists; clearing needs a real conversation to act on.
        onBlockUser={onBlockUser}
        onClearChat={clearChat.request}
        showChatOnMobile={showChatOnMobile}
        isLoading={isLoading}
        notFound={notFound}
        hasMore={hasMore}
        isLoadingMore={isLoadingMore}
        onLoadMore={onLoadMore}
        onMarkSeen={onMarkSeen}
        onRetryUpload={onRetryUpload}
        onRetrySend={onRetrySend}
        onCancelUpload={onCancelUpload}
        onSendMessage={onSendMessage}
        onBack={onBack}
        onNewMessage={onNewMessage}
        inputDisabled={composer.disabled}
        inputDisabledReason={composer.reason}
        request={request}
        header={
          <DMChatHeader
            conversation={conversation}
            onBack={onBack}
            /*
             * A draft has no conversation row yet, so its id is the synthetic
             * `draft_<userId>` this screen invents to key the route. Clearing is
             * conversation-scoped: handed that id it called an endpoint that
             * cannot resolve it and silently did nothing, so it is withheld
             * rather than disabled - there is nothing to clear in an empty draft.
             */
            onClearChat={clearChat.request}
            onToggleSearch={conversation?.isDraft ? undefined : () => {
              if (state.showSearch) {
                state.closeSearch();
              } else {
                state.openSearch();
              }
            }}
            onOpenDetails={() => state.setShowDetails(true)}
            profileOnly={!canSend}
          />
        }
      />
      {clearChat.dialog}
    </>
  );
}
