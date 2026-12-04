import { useState, useRef, useEffect, useLayoutEffect, useMemo } from 'react';
import { useAuth } from '@shared/context/AuthContext';
import MentionInput from '@shared/components/mentions/MentionInput';
import LazyEmojiPicker, { preloadEmojiPicker } from '@shared/components/ui/LazyEmojiPicker';
import styles from './ChatInputAreaStyles.module.css';
import { useVoiceRecorder } from '@features/messages/hooks/useVoiceRecorder';
import { showToast } from '@shared/utils/toast';
import { refuseOffline } from '@shared/lib/offlineGuard';
import { ALLOWED_MEDIA_ACCEPT, validateUploadFile } from '@shared/constants/mediaLimits';
import ReplyPreviewContent from './ReplyPreviewContent';
import LiveWaveform from './LiveWaveform';
import VoiceMessagePlayer from './VoiceMessagePlayer';
import { MAX_MESSAGE_TEXT_LENGTH, MESSAGE_LENGTH_WARN_AT } from '@shared/constants/messageLimits';
import { countChars } from '@shared/utils/textLimit';
import { useComposerDraft } from '@shared/hooks/useComposerDraft';
import glassStyles from '@shared/components/ui/GlassPill/GlassPill.module.css';
import { focusText } from '@shared/utils/textFocus';

/**
 * The persistent-draft scope for a chat: one draft per conversation. A thread
 * that does not exist yet is `draft_<userId>` (see draftConversation.js), which
 * already names the recipient, so it is stable across a reload; with no id at
 * all (`new`, the unresolved placeholder) there is nothing to key on, and the
 * composer simply does not persist.
 */
function chatDraftScope(conversation, persistDraft) {
  if (!persistDraft) return null;
  // Instant Match chats end with their session; a draft would outlive them.
  if (conversation?.isInstantMatch || conversation?.type === 'INSTANT_MATCH') return null;
  // The internal id first: a group reached from a link carries its public id
  // in `id`, from the list its internal one, and one thread must be one slot.
  const id = conversation?.internalId || conversation?.id;
  return id && id !== 'new' ? `chat:${id}` : null;
}

export default function ChatInputArea({
  conversation,
  // False keeps nothing typed here on the device (Instant Match passes it).
  persistDraft = true,
  onSendMessage: propOnSendMessage,
  onSend,
  replyingTo,
  onCancelReply,
  onJoinGroup,
  onBlockUser,
  // { onAccept, onDelete } for a message request (see DMChatArea).
  request,
  onTyping,
  keyboardDock = false,
  stopTypingNow,
  disabled,
  disabledReason,
}) {
  const sendMessageFn = propOnSendMessage || onSend;
  const { currentUser } = useAuth();

  // Mentions are a group feature: the group's members and @everyone, from the
  // member list the chat already holds, filtered as you type with no request.
  // In a direct chat "@" is plain text (the other person gets every message
  // anyway, and the old picker offered anyone on the platform).
  const isGroupChat = conversation?.type === 'GROUP' || Boolean(conversation?.isGroup);
  const memberDetails = conversation?.memberDetails;
  const mentionCandidates = useMemo(() => {
    if (!isGroupChat || !Array.isArray(memberDetails)) return [];
    return memberDetails
      .filter((m) => m && m.username && !m.isDeleted && String(m.userId) !== String(currentUser?.id))
      .map((m) => ({ id: m.userId, username: m.username, displayName: m.displayName || m.username, avatar: m.avatar }));
  }, [isGroupChat, memberDetails, currentUser?.id]);
  // Survives leaving the chat, switching chats and the app being killed.
  // Emptying it after a send (below) is what deletes the saved draft.
  const draftScope = chatDraftScope(conversation, persistDraft);

  // The editor is remounted per thread so one chat's text is never left in
  // another's field, EXCEPT when a new conversation gets its real id on the
  // first send: that is the same thread, and remounting there dropped focus
  // and closed the keyboard right after the first message.
  const [editor, setEditor] = useState({ scope: draftScope, key: draftScope ?? 'no-draft' });
  if (editor.scope !== draftScope) {
    const sameThread = typeof editor.scope === 'string' && editor.scope.startsWith('chat:draft_');
    setEditor({ scope: draftScope, key: sameThread ? editor.key : (draftScope ?? 'no-draft') });
  }
  const [inputValue, setInputValue] = useComposerDraft(draftScope, { maxLength: MAX_MESSAGE_TEXT_LENGTH });
  const typedChars = countChars(typeof inputValue === 'string' ? inputValue : inputValue?.text);
  const [showEmojiPicker, setShowEmojiPicker] = useState(false);
  const fileInputRef = useRef(null);
  const inputRef = useRef(null);
  const emojiPickerRef = useRef(null);
  const emojiBtnRef = useRef(null);

  useEffect(() => {
    if (!showEmojiPicker) return undefined;
    const handleOutsideClick = (e) => {
      if (
        emojiPickerRef.current &&
        !emojiPickerRef.current.contains(e.target) &&
        !emojiBtnRef.current?.contains(e.target)
      ) {
        setShowEmojiPicker(false);
      }
    };
    const handleEscape = (e) => {
      if (e.key === 'Escape') {
        setShowEmojiPicker(false);
      }
    };
    document.addEventListener('mousedown', handleOutsideClick);
    document.addEventListener('keydown', handleEscape);
    return () => {
      document.removeEventListener('mousedown', handleOutsideClick);
      document.removeEventListener('keydown', handleEscape);
    };
  }, [showEmojiPicker]);

  useEffect(() => {
    if (replyingTo) {
      requestAnimationFrame(() => {
        if (inputRef.current) {
          inputRef.current.focus({ preventScroll: true });
          try {
            const sel = window.getSelection();
            if (sel && inputRef.current.childNodes.length > 0) {
              const range = document.createRange();
              range.selectNodeContents(inputRef.current);
              range.collapse(false);
              sel.removeAllRanges();
              sel.addRange(range);
            }
          } catch (e) {
            // Ignore selection errors on non-contenteditable elements
          }
        }
      });
    }
  }, [replyingTo]);

  // The reply bar floats above the composer (out of flow), so the composer has
  // to be told how much room to leave for it: see --reply-bar-h in the
  // stylesheet. Measured, because what the bar shows (a quoted photo, a card, a
  // long name) decides its height, and watched, because that can change while
  // it is open (an image arriving).
  const replyBarRef = useRef(null);
  const [replyBarHeight, setReplyBarHeight] = useState(0);
  useLayoutEffect(() => {
    const bar = replyBarRef.current;
    if (!replyingTo || !bar) {
      setReplyBarHeight((h) => (h === 0 ? h : 0));
      return undefined;
    }
    const measure = () => setReplyBarHeight(Math.ceil(bar.getBoundingClientRect().height));
    measure();
    if (typeof ResizeObserver === 'undefined') return undefined;
    const observer = new ResizeObserver(measure);
    observer.observe(bar);
    return () => observer.disconnect();
  }, [replyingTo]);

  /*
   * The composer's height, for toasts: on a chat there is no bottom nav, and a
   * toast at the bottom edge would cover the input. It sits just above the
   * composer instead (`--toast-floor`, see `.custom-toast` in global.css).
   */
  // Callback ref: both shells (the composer, and the "can't send" notice)
  // publish their height, whichever is on screen.
  const [wrapEl, wrapRef] = useState(null);
  useLayoutEffect(() => {
    const wrap = wrapEl;
    if (!wrap) return undefined;
    const root = document.documentElement;
    const measure = () => root.style.setProperty('--toast-floor', `${Math.ceil(wrap.getBoundingClientRect().height)}px`);
    measure();
    const observer = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(measure);
    observer?.observe(wrap);
    return () => {
      observer?.disconnect();
      root.style.removeProperty('--toast-floor');
    };
  }, [wrapEl]);

  const hasText = !!(typeof inputValue === 'string' ? inputValue : (inputValue?.text || '')).trim();

  const {
    isRecording,
    isUploading: isUploadingVoice,
    recordingTime,
    startRecording,
    deleteRecording,
    sendRecording,
    formatDuration,
    levelsRef: voiceLevelsRef,
    take: voiceTake,
    maxSeconds: voiceMaxSeconds,
    secondsLeft: voiceSecondsLeft,
  } = useVoiceRecorder({
    // A recording not yet sent stays with this chat, whatever happens to it.
    keepKey: draftScope,
    // A recording already in flight when the composer is disabled must not
    // land: the upload finishes asynchronously, well after the UI has changed.
    onSend: (audioUrl, mediaType, duration) => !disabled && sendMessageFn && sendMessageFn(conversation.id, '', replyingTo, [], audioUrl, 'audio', null, null, { duration }),
    showToast: (msg) => showToast(msg, 'error'),
  });

  /**
   * Offline, the composer's actions say so instead of starting something that
   * cannot reach the server: the photo picker, a recording, a send. The typed
   * text and a stopped recording are kept, ready for when the network is back.
   */
  const handleAttachClick = () => {
    if (disabled) return;
    if (refuseOffline()) return;
    fileInputRef.current?.click();
  };

  const handleStartRecording = () => {
    if (refuseOffline()) return;
    startRecording();
  };

  const handleSendRecording = () => {
    if (refuseOffline()) return;
    sendRecording();
  };

  const handleFileChange = async (e) => {
    const file = e.target.files?.[0];
    // Reset now: picking the same file again after a refusal must fire again.
    e.target.value = '';
    if (!file) return;
    // Covers a picker that was already open when the composer was disabled.
    if (disabled) return;

    // Per file, against the Messages limits (15 MB video, 5 MB image), and
    // by the file's own bytes as well as its name. Refused here, nothing is
    // uploaded and no bubble appears.
    const checked = await validateUploadFile(file, 'message');
    if (!checked.ok) {
      showToast(checked.error, 'error');
      return;
    }

    const localUrl = URL.createObjectURL(file);

    /*
     * No client id from here. This one was `temp_<time>_<Math.random>`, and it
     * became the message's idempotency key on the server; the sender mints a
     * CSPRNG one when none is passed (see useChatManager).
     */
    if (sendMessageFn) {
      sendMessageFn(
        conversation.id,
        '',
        replyingTo,
        [],
        localUrl,
        checked.kind,
        null,
        null,
        { fileObj: file }
      );
    }

    if (onCancelReply) onCancelReply();
  };

  const handleSend = () => {
    const text = (typeof inputValue === 'string' ? inputValue : (inputValue?.text || '')).trim();
    const mentions = inputValue?.mentions || [];
    // `disabled` is re-checked here, not only at render: MentionInput's own
    // Enter handling calls straight into this, so a composer that becomes
    // unavailable between keystroke and submit must still refuse.
    if (!text || disabled || conversation?.blocked || conversation?.isBlockedByMe || conversation?.isBlockedByThem) return;
    // Belt to the overlay's braces: the overlay replaces the composer, but a
    // queued draft or an offline replay can still reach this handler.
    if (conversation?.targetUserUnavailable || conversation?.targetUser?.isDeleted) return;
    if (refuseOffline()) return;

    if (stopTypingNow) stopTypingNow();

    if (sendMessageFn) {
      sendMessageFn(conversation.id, text, replyingTo, mentions, null, null, null, null);
    }
    setInputValue({ text: '', mentions: [] });
    setShowEmojiPicker(false);
    if (onCancelReply) onCancelReply();

    // Retain cursor inside textbox on mobile and desktop after sending
    requestAnimationFrame(() => {
      focusText(inputRef.current, { preventScroll: true });
    });
  };

  const isClosed = conversation?.status === 'Closed';
  const isNotMember = (conversation?.type === 'GROUP' || conversation?.isGroup) && conversation?.isMember === false;
  // Also respect the parent-level disabled flag (e.g. blocked DM, ended activity)
  const isDisabledByParent = !!disabled;

  if (request) {
    return (
      <div ref={wrapRef} className={styles.msgChatInputWrap}>
        <div className={`${styles.msgBlockedInputOverlay} ${styles.requestBar}`}>
          <span className={styles.requestText}>{disabled ? disabledReason : 'Accept to reply'}</span>
          <button type="button" className={`action-btn action-btn--secondary ${styles.requestBtn}`} onClick={request.onDelete}>
            Delete
          </button>
          {!disabled && (
            <button type="button" className={`action-btn action-btn--primary ${styles.requestBtn}`} onClick={request.onAccept}>
              Accept
            </button>
          )}
        </div>
      </div>
    );
  }

  if (isClosed || isNotMember || isDisabledByParent) {
    // Same shell, same overlay, same typography as the block state below —
    // the chat keeps its shape and only the composer's contents change. The
    // composer is not rendered at all in this branch, which is what makes the
    // restriction complete rather than cosmetic: there is no text box to type
    // in, no Enter to intercept, no attach/emoji/GIF/mic button, and no
    // contenteditable to paste or drop media onto.
    return (
      <div ref={wrapRef} className={styles.msgChatInputWrap}>
        <div className={styles.msgBlockedInputOverlay} role="status">
          <span>
            {disabledReason
              ? disabledReason
              : isClosed
              ? 'This activity/conversation has ended.'
              : "You can't send messages because you're no longer in this group."}
          </span>
        </div>
      </div>
    );
  }

  return (
    /* `data-keyboard-dock` (Messages in the Android app, see ChatAreaLayout):
       this composer rises with the keyboard by itself, so the app-wide "keep
       the focused field visible" pass (keyboardFocus) leaves it alone. */
    <div
      ref={wrapRef}
      className={styles.msgChatInputWrap}
      data-keyboard-dock={keyboardDock ? '' : undefined}
      style={replyBarHeight > 0 ? { '--reply-bar-h': `${replyBarHeight}px` } : undefined}
    >
      {/* Reply preview bar */}
      {replyingTo && (
        <div className={styles.msgReplyPreview} ref={replyBarRef}>
          <div className={styles.msgReplyPreviewDetails}>
            <span className={styles.msgReplyPreviewLabel}>
              Replying to {replyingTo.from === 'me' ? 'yourself' : (replyingTo.senderName || conversation.name)}
            </span>
            {/* Same resolver as the sent bubble, so the quote the sender sees
                while typing matches what everyone sees afterwards. */}
            <ReplyPreviewContent message={replyingTo} textClassName={styles.msgReplyPreviewText} />
          </div>
          <button className={styles.msgReplyPreviewClose} onClick={onCancelReply}>
            <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
              <line x1="18" y1="6" x2="6" y2="18" /><line x1="6" y1="6" x2="18" y2="18" />
            </svg>
          </button>
        </div>
      )}


      
      {(() => {
        const isNotMember = conversation?.isGroup && conversation?.isMember === false;

        const isCampusGroup = String(conversation?.id).startsWith('c_') || conversation?.isCampusGroup;
        if (isNotMember) {
          return (
            <div className={styles.msgBlockedInputOverlay}>
              <span style={{ color: 'var(--color-text-main)', fontWeight: 'bold' }}>
                {isCampusGroup ? 'You are not a member of this campus group.' : 'You are no longer a member of this group.'}
              </span>
              {isCampusGroup && (
                <button 
                  type="button" 
                  className={styles.unblockBannerBtn}
                  onClick={() => onJoinGroup(conversation.id)}
                  style={{ marginLeft: '1rem' }}
                >
                  Join Group
                </button>
              )}
            </div>
          );
        }

        // A deleted partner is checked before the block states: it is the
        // stronger and more permanent condition, and unlike a block it can
        // never be lifted, so offering an Unblock affordance underneath it
        // would be misleading. The server refuses the send either way — this
        // notice exists so the person understands why, not to enforce it.
        if (conversation?.targetUserUnavailable || conversation?.targetUser?.isDeleted) {
          return (
            <div className={styles.msgBlockedInputOverlay}>
              <span>This user is no longer available.</span>
            </div>
          );
        }

        // The two block states are rendered separately and must stay that way.
        //
        // Only the person who placed the block is offered Unblock — showing that
        // button to the other side would both mislead them (they have nothing to
        // unblock) and disclose the block.
        if (conversation.isBlockedByMe) {
          return (
            <div className={styles.msgBlockedInputOverlay}>
              <span>You have blocked this user.</span>
              <button 
                type="button" 
                className={styles.unblockBannerBtn}
                onClick={() => {
                  // Was `onClick={onBlockUser}`, which handed the click Event
                  // in as the target user id.
                  const targetId = conversation.targetUser?.id || conversation.userId;
                  if (onBlockUser && targetId) onBlockUser(targetId, true);
                }}
              >
                Unblock
              </button>
            </div>
          );
        }

        // Shown to the blocked user, and to anyone whose thread is closed for a
        // reason we do not name. Deliberately identical to the message used for
        // restricted and limited accounts, so it reveals nothing about why —
        // and carries no Unblock affordance. "Not available" rather than
        // anything about blocking, because the one thing this state must not do
        // is confirm that a block is what happened.
        if (conversation.isBlockedByThem || conversation.blocked) {
          return (
            <div className={styles.msgBlockedInputOverlay}>
              <span>User not available</span>
            </div>
          );
        }

        if (isRecording || isUploadingVoice || voiceTake) {
          const limitLabel = formatDuration(voiceMaxSeconds).replace(/^0/, '');
          // What the pill says: the countdown while recording, then why it stopped.
          const voicePill = isRecording && voiceSecondsLeft !== null
            ? `Stops at ${limitLabel} · ${voiceSecondsLeft}s left`
            : !isRecording && voiceTake?.reason === 'limit'
              ? `${limitLabel} limit reached. Send or delete it.`
              : !isRecording && voiceTake?.reason === 'error'
                ? 'Recording stopped. Send or delete it.'
                : !isRecording && voiceTake?.reason === 'left'
                  ? 'Unsent voice note'
                  : null;
          return (
            <div className={styles.msgRecordingContainer}>
              {voicePill && (
                <div
                  className={`${styles.msgRecordingPill} ${isRecording ? styles.msgRecordingPillWarn : ''}`}
                  role="status"
                  aria-live="polite"
                >
                  {voicePill}
                </div>
              )}
              {isRecording || !voiceTake ? (
                <>
                  <div className={styles.msgRecordingLeft}>
                    <span className={styles.msgRecordingDot} />
                    <span className={styles.msgRecordingTime}>
                      {isUploadingVoice ? 'Sending…' : formatDuration(recordingTime)}
                    </span>
                  </div>
                  <LiveWaveform
                    levelsRef={voiceLevelsRef}
                    active={isRecording}
                    className={styles.msgRecordingWaveform}
                  />
                </>
              ) : (
                // The stopped recording, playable before deciding.
                <div className={styles.msgRecordingPreview}>
                  {isUploadingVoice
                    ? <span className={styles.msgRecordingTime}>Sending…</span>
                    : <VoiceMessagePlayer src={voiceTake.url} duration={voiceTake.durationSec} isMe />}
                </div>
              )}
              <div className={styles.msgRecordingActions}>
                <button 
                  type="button" 
                  className={styles.msgRecordingDeleteBtn} 
                  onClick={deleteRecording}
                  title={isUploadingVoice ? 'Cancel' : 'Delete Recording'}
                >
                  <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                    <polyline points="3 6 5 6 21 6" /><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" />
                  </svg>
                </button>
                <button 
                  type="button" 
                  className={`${styles.msgRecordingSendBtn} ${glassStyles.glass} ${glassStyles.circle} ${glassStyles.primary}`}
                  data-glass=""
                  onClick={handleSendRecording}
                  disabled={isUploadingVoice}
                  title="Send Voice Message"
                >
                  <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                    <line x1="22" y1="2" x2="11" y2="13" /><polygon points="22 2 15 22 11 13 2 9 22 2" />
                  </svg>
                </button>
              </div>
            </div>
          );
        }

        return (
          <>
            {/* Hidden file input for attachments */}
            <input
              ref={fileInputRef}
              type="file"
              accept={ALLOWED_MEDIA_ACCEPT}
              style={{ display: 'none' }}
              onChange={handleFileChange}
            />

            {showEmojiPicker && (
              <div
                ref={emojiPickerRef}
                data-scroll-lock-ignore="true"
                style={{ position: 'absolute', bottom: '100%', left: '1.25rem', marginBottom: '0.5rem', zIndex: 100 }}
                onWheel={(e) => e.stopPropagation()}
              >
                <LazyEmojiPicker
                  onEmojiSelect={(emoji) => {
                    if (inputRef.current?.insertTextAtCursor) {
                      inputRef.current.insertTextAtCursor(emoji.native);
                    } else {
                      setInputValue(prev => {
                        const curText = typeof prev === 'string' ? prev : (prev?.text || '');
                        return typeof prev === 'string' ? curText + emoji.native : { ...prev, text: curText + emoji.native };
                      });
                      focusText(inputRef.current, { preventScroll: true });
                    }
                  }}
                />
              </div>
            )}

            <div className={styles.leftActions}>
              <button
                ref={emojiBtnRef}
                type="button"
                className={styles.msgEmojiBtn}
                /* Start fetching the picker's chunk on intent rather than on
                   the click itself — hover and focus both precede the open by
                   long enough to hide the download behind them. Idempotent, so
                   repeated hovers cost nothing. */
                onPointerEnter={preloadEmojiPicker}
                onFocus={preloadEmojiPicker}
                title="Emoji"
                onClick={() => setShowEmojiPicker(!showEmojiPicker)}
              >
                <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                  <circle cx="12" cy="12" r="10" /><path d="M8 14s1.5 2 4 2 4-2 4-2" /><line x1="9" y1="9" x2="9" y2="9" /><line x1="15" y1="9" x2="15" y2="9" />
                </svg>
              </button>

              <button 
                type="button"
                className={`${styles.msgAttachBtn} ${hasText ? styles.attachBtnHidden : ''}`} 
                title="Attach image or video" 
                onClick={handleAttachClick}
              >
                <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                  <rect x="3" y="3" width="18" height="18" rx="5" ry="5" />
                  <circle cx="8.5" cy="8.5" r="1.5" />
                  <path d="M21 15l-5-5L5 21" />
                </svg>
              </button>
            </div>

            <div className={styles.inputBar}>
              <div className={styles.inputWrapper}>
                <MentionInput
                  /* Keyed by conversation so switching chats rebuilds the
                     editor: it deliberately leaves a focused field's DOM
                     alone, which would keep the last chat's text on screen
                     over the new chat's draft. */
                  key={editor.key}
                  inputRef={inputRef}
                  className={styles.msgInput}
                  placeholder="Type a message..."
                  mentionMode={isGroupChat ? 'local' : 'off'}
                  mentionCandidates={mentionCandidates}
                  value={inputValue}
                  /*
                   * Capped as it is typed or pasted, rather than refused at send.
                   * The server refuses anything over MAX_MESSAGE_TEXT_LENGTH,
                   * and finding that out only at send time loses a long message
                   * already written. The clamp used to be here, on a string —
                   * but the field reports `{ text, mentions }`, so it never ran
                   * and nothing was capped at all. MentionInput does it now (a
                   * paste keeps the part that fits and says so).
                   */
                  maxChars={MAX_MESSAGE_TEXT_LENGTH}
                  onChange={(val) => {
                    setInputValue(val);
                    if (onTyping) onTyping();
                  }}
                  onSubmit={handleSend}
                  singleLine={true}
                  communityId={(conversation?.type === 'GROUP' || conversation?.isGroup) ? conversation?.id : null}
                />
              </div>
            </div>

            {/* Only once it is nearly relevant: an always-on counter is noise
                in a chat composer. */}
            {/* Counted on the text (the value is `{ text, mentions }`, whose
                own `.length` is undefined, so this never showed), the way the
                server counts it. */}
            {typedChars >= MESSAGE_LENGTH_WARN_AT && (
              <div
                className={styles.charCount}
                aria-live="polite"
                data-at-limit={typedChars >= MAX_MESSAGE_TEXT_LENGTH || undefined}
              >
                {typedChars} / {MAX_MESSAGE_TEXT_LENGTH}
              </div>
            )}

            <div className={styles.rightActionContainer}>
              {hasText ? (
                <button 
                  type="button"
                  className={`${styles.msgSendBtn} ${glassStyles.glass} ${glassStyles.circle} ${glassStyles.primary}`}
                  data-glass=""
                  onClick={handleSend}
                  onMouseDown={(e) => e.preventDefault()}
                  title="Send"
                >
                  <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                    <line x1="22" y1="2" x2="11" y2="13" /><polygon points="22 2 15 22 11 13 2 9 22 2" />
                  </svg>
                </button>
              ) : (
                <button 
                  type="button"
                  className={`${styles.msgMicBtn} ${glassStyles.glass} ${glassStyles.circle} ${glassStyles.primary}`}
                  data-glass="" 
                  onClick={handleStartRecording}
                  title="Record Voice"
                >
                  <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z" />
                    <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
                    <line x1="12" y1="19" x2="12" y2="22" />
                  </svg>
                </button>
              )}
            </div>
          </>
        );
      })()}
    </div>
  );
}
