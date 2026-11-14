import { useState, memo } from 'react';
import { useAuth } from '@shared/context/AuthContext';
import { useLikePost, readPostLike } from '../../hooks/useLikePost';
import { PAGE_FADE_EARLY } from '@shared/lib/navigation/centreTransition';
import GlassPill from '@shared/components/ui/GlassPill';
import SharePostModal from '../modals/SharePostModal';
import styles from './Post.module.css';

/**
 * A held press state for the action buttons, written straight onto the
 * button (no React render). CSS :active alone is applied by the Android
 * WebView for a single frame on a quick tap, so the press shrink never showed
 * and the release looked like a flicker.
 */
const release = (e) => { delete e.currentTarget.dataset.pressed; };
const PRESS_HANDLERS = {
  onPointerDown: (e) => { e.currentTarget.dataset.pressed = ''; },
  onPointerUp: release,
  onPointerCancel: release,
  onPointerLeave: release,
};

/**
 * The four buttons carry `PAGE_FADE_EARLY`: when the post closes with the centre
 * opening they dissolve before the rest of the page, instead of ghosting over
 * the identical row of the post beneath them in the feed.
 */
function PostActions({
  post,
  onCommentClick,
  className = '',
  style,
  authorOverride,
}) {
  const { currentUser } = useAuth();
  const { toggle: toggleLike } = useLikePost();
  const [showShareModal, setShowShareModal] = useState(false);
  // Likes made from THIS button since it appeared. The pop belongs to that
  // tap only: tied to the liked state, it replayed every time a liked post's
  // button appeared — opening a post, going back, a card scrolling in.
  const [likeTap, setLikeTap] = useState(0);

  if (!post || !post.id) return null;

  const author = authorOverride || post.author || { id: post.authorId, displayName: 'User', username: 'user', avatar: null };

  // Heart and count from one source, so they can never disagree: the tracked
  // state while a like is pending or just settled, otherwise the cache.
  const { liked: isLikedByMe, count: likes } = readPostLike(post, currentUser?.id);

  const comments = post.commentCount !== undefined
    ? post.commentCount
    : (post.commentsCount !== undefined
      ? post.commentsCount
      : (post.comments || 0));

  const toggleLikeHandler = (e) => {
    e.stopPropagation();
    if (!isLikedByMe) setLikeTap((n) => n + 1);
    toggleLike(post, currentUser?.id);
  };

  const handleCommentHandler = (e) => {
    e.stopPropagation();
    if (onCommentClick) {
      onCommentClick(e, post);
    }
  };

  const handleShare = (e) => {
    e.stopPropagation();
    e.preventDefault();
    setShowShareModal(true);
  };

  return (
    <>
      <div className={`${styles.postActions} ${className}`} style={{ marginTop: '0.5rem', paddingTop: '0', ...style }}>
        {/* Like and comment share one glass pill, styled like the menus. */}
        <GlassPill className={styles.engageGroup} {...PAGE_FADE_EARLY}>
        <button
          type="button"
          {...PAGE_FADE_EARLY}
          className={`${styles.postActionBtn} ${isLikedByMe ? styles.liked : ''} ${isLikedByMe && likeTap > 0 ? styles.likePopping : ''}`}
          onClick={toggleLikeHandler}
          {...PRESS_HANDLERS}
          aria-label="Like post"
        >
          <svg
            // A new key per like replays the pop on every like, not only the first.
            key={likeTap}
            width="18"
            height="18"
            viewBox="0 0 24 24"
            fill={isLikedByMe ? 'var(--color-primary)' : 'none'}
            stroke={isLikedByMe ? 'var(--color-primary)' : 'currentColor'}
            strokeWidth="2"
          >
            <path d="M14 9V5a3 3 0 0 0-3-3l-4 9v11h11.28a2 2 0 0 0 2-1.7l1.38-9a2 2 0 0 0-2-2.3H14zM7 22H4a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2h3" />
          </svg>
          <span className={styles.postActionCount}>{likes}</span>
        </button>

        <button
          type="button"
          {...PAGE_FADE_EARLY}
          className={styles.postActionBtn}
          onClick={handleCommentHandler}
          {...PRESS_HANDLERS}
          aria-label="Comment on post"
        >
          <svg
            width="18"
            height="18"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            strokeLinecap="round"
            strokeLinejoin="round"
          >
            <path d="M7.9 20A9 9 0 1 0 4 16.1L2 22Z" />
          </svg>
          <span className={styles.postActionCount}>{comments}</span>
        </button>
        </GlassPill>

        <GlassPill
          as="button"
          shape="circle"
          type="button"
          {...PAGE_FADE_EARLY}
          className={`${styles.postActionBtn} ${styles.glassIconBtn} ${styles.pushRight}`}
          onClick={handleShare}
          {...PRESS_HANDLERS}
          aria-label="Share post"
        >
          <svg
            width="18"
            height="18"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            strokeLinecap="round"
            strokeLinejoin="round"
          >
            {/* Curved forward arrow: pass this post on. */}
            <path d="m15 5 6 6-6 6" />
            <path d="M21 11H11a7 7 0 0 0-7 7v2" />
          </svg>
        </GlassPill>

      </div>

      {showShareModal && (
        <SharePostModal
          isOpen={showShareModal}
          onClose={() => setShowShareModal(false)}
          post={post}
          author={author}
        />
      )}
    </>
  );
}

export default memo(PostActions);
