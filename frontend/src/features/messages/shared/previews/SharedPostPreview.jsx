import { useState } from 'react';
import { useAuth } from '@shared/context/AuthContext';
import { hasVotedIn, pollOptionVotes, pollPercentages } from '@features/feed/utils/pollView';
import { useNavigate } from 'react-router-dom';
import Avatar from '@shared/components/avatar/Avatar';
import PostPreviewSkeleton from '@shared/components/skeletons/PostPreviewSkeleton';
import { BarChart2, FileX, Play } from '@shared/components/icons';
import styles from './SharedPostPreview.module.css';
import PreviewImage from './PreviewImage';
import { usePostLookup } from '@shared/hooks/usePostLookup';
import { useIsGone } from '@shared/hooks/useIsGone';
import { useUsersMap } from '@shared/hooks/useUsersMap';
import { getMediaUrl } from '@shared/api/apiClient';


export function SharedPostPreview({ post, isLoading = false, isMe = false }) {
  const { currentUser } = useAuth();
  const navigate = useNavigate();
  const getPostById = usePostLookup();
  const usersMap = useUsersMap();
  const getUserById = (id) => usersMap[id] || null;
  const [naturalAspects, setNaturalAspects] = useState({});
  const isGone = useIsGone(post?.id);

  if (isLoading) {
    return <PostPreviewSkeleton />;
  }

  const livePost = post ? getPostById(post.id) : null;
  const isPostUnavailable =
    !post || post.isDeleted || isGone || (livePost && livePost.deleted);

  if (isPostUnavailable) {
    return (
      <div className={styles.unavailable} role="alert">
        <FileX size={14} />
        <span>This post is no longer available</span>
      </div>
    );
  }

  const authorId = livePost?.authorId;
  const liveAuthor = authorId ? getUserById(authorId) : null;

  const authorName = liveAuthor?.displayName || liveAuthor?.username || post.authorName || 'Someone';
  const authorUsername = liveAuthor?.username || post.authorUsername || post.username || null;
  const authorAvatar = liveAuthor?.avatar || post.authorAvatar;
  const contentText = livePost?.text || post.text || '';

  // Extract media items reliably with aspect ratio & type preservation
  const resolveMediaList = () => {
    let list = [];
    const rawMedia = (Array.isArray(livePost?.media) && livePost.media.length > 0) ? livePost.media : post?.media;
    if (Array.isArray(rawMedia) && rawMedia.length > 0) {
      list = rawMedia.map(m => {
        if (typeof m === 'string') return { url: getMediaUrl(m), type: 'image' };
        const rawUrl = m.url || (m.objectKey ? `/api/media/${m.objectKey}` : null) || (m.storageKey ? `/api/media/${m.storageKey}` : null) || (m.path ? `/api/media/${m.path}` : null);
        const width = Number(m.width || m.raw?.width || m.originalWidth) || null;
        const height = Number(m.height || m.raw?.height || m.originalHeight) || null;
        const aspectRatio = Number(m.aspectRatio || m.raw?.aspectRatio) || (width && height ? width / height : null);
        const isVideo = m.type === 'video' || m.isVideo || (typeof rawUrl === 'string' && (rawUrl.endsWith('.mp4') || rawUrl.endsWith('.webm')));
        return {
          ...m,
          url: getMediaUrl(rawUrl),
          width,
          height,
          aspectRatio,
          isVideo,
          type: isVideo ? 'video' : (m.type || 'image'),
        };
      }).filter(m => m.url);
    } else if (Array.isArray(livePost?.images) && livePost.images.length > 0) {
      list = livePost.images.map(img => {
        const rawUrl = typeof img === 'string' ? img : (img.url || (img.objectKey ? `/api/media/${img.objectKey}` : null) || (img.storageKey ? `/api/media/${img.storageKey}` : null));
        const width = Number(img?.width) || null;
        const height = Number(img?.height) || null;
        const aspectRatio = Number(img?.aspectRatio) || (width && height ? width / height : null);
        return {
          url: getMediaUrl(rawUrl),
          type: 'image',
          width,
          height,
          aspectRatio,
        };
      }).filter(m => m.url);
    } else if (Array.isArray(post?.images) && post.images.length > 0) {
      list = post.images.map(img => {
        const rawUrl = typeof img === 'string' ? img : (img.url || (img.objectKey ? `/api/media/${img.objectKey}` : null) || (img.storageKey ? `/api/media/${img.storageKey}` : null));
        const width = Number(img?.width) || null;
        const height = Number(img?.height) || null;
        const aspectRatio = Number(img?.aspectRatio) || (width && height ? width / height : null);
        return {
          url: getMediaUrl(rawUrl),
          type: 'image',
          width,
          height,
          aspectRatio,
        };
      }).filter(m => m.url);
    } else {
      const singleUrl = post?.image || post?.mediaUrl || post?.mediaKey || livePost?.image || livePost?.mediaUrl || livePost?.mediaKey || (typeof rawMedia === 'string' ? rawMedia : (rawMedia?.url || rawMedia?.objectKey || rawMedia?.storageKey || rawMedia?.path));
      if (singleUrl) {
        const rawUrl = typeof singleUrl === 'string' ? singleUrl : (singleUrl.url || (singleUrl.objectKey ? `/api/media/${singleUrl.objectKey}` : null) || (singleUrl.storageKey ? `/api/media/${singleUrl.storageKey}` : null));
        if (rawUrl) {
          const width = Number(post?.width || livePost?.width || rawMedia?.width) || null;
          const height = Number(post?.height || livePost?.height || rawMedia?.height) || null;
          const aspectRatio = Number(post?.aspectRatio || livePost?.aspectRatio || rawMedia?.aspectRatio) || (width && height ? width / height : null);
          const isVideo = post?.mediaType === 'video' || livePost?.mediaType === 'video' || (typeof rawUrl === 'string' && (rawUrl.endsWith('.mp4') || rawUrl.endsWith('.webm')));
          list = [{
            url: getMediaUrl(rawUrl),
            type: isVideo ? 'video' : (post?.mediaType || livePost?.mediaType || 'image'),
            width,
            height,
            aspectRatio,
            isVideo,
          }];
        }
      }
    }
    return list;
  };

  const rawMediaList = resolveMediaList();
  // Every picture keeps its box: one that cannot load shows a photo icon in
  // its place (PreviewImage) rather than disappearing from the card.
  const mediaList = rawMediaList;

  // Extract poll data reliably
  const getOptionText = (o) => {
    if (!o) return '';
    if (typeof o === 'string') return o;
    if (typeof o === 'number') return String(o);
    if (typeof o === 'object') {
      if (typeof o.text === 'string') return o.text;
      if (typeof o.label === 'string') return o.label;
      if (typeof o.title === 'string') return o.title;
      if (typeof o.question === 'string') return o.question;
      if (o.text && typeof o.text === 'object') return getOptionText(o.text);
      if (o.label && typeof o.label === 'object') return getOptionText(o.label);
      if (o.title && typeof o.title === 'object') return getOptionText(o.title);
    }
    return '';
  };

  const getOptionVotes = (o) => {
    if (!o || typeof o !== 'object') return 0;
    const count = o.voteCount !== undefined ? o.voteCount : (o.votes !== undefined ? o.votes : (o._count?.votes || 0));
    return Number(count) || 0;
  };

  const resolvePollData = () => {
    const livePollValid = livePost?.poll && Array.isArray(livePost.poll.options) && livePost.poll.options.length > 0;
    const postPollValid = post?.poll && Array.isArray(post.poll.options) && post.poll.options.length > 0;

    if (livePollValid) return livePost.poll;
    if (postPollValid) return post.poll;

    const optionsSrc = (Array.isArray(livePost?.pollOptions) && livePost.pollOptions.length > 0)
      ? livePost.pollOptions
      : (Array.isArray(post?.pollOptions) && post.pollOptions.length > 0 ? post.pollOptions : null);

    if (optionsSrc) {
      const options = optionsSrc.map(opt => ({
        id: typeof opt === 'object' ? opt?.id : undefined,
        text: getOptionText(opt),
        votes: getOptionVotes(opt)
      }));
      const questionRaw = livePost?.pollQuestion || post?.pollQuestion || livePost?.text || post?.text || 'Poll';
      return {
        question: typeof questionRaw === 'string' ? questionRaw : getOptionText(questionRaw),
        options,
        totalVotes: options.reduce((sum, o) => sum + o.votes, 0)
      };
    }
    return null;
  };

  const pollData = resolvePollData();
  const pollShowsResults = Boolean(pollData) && (pollData.totalVotes || 0) > 0
    && hasVotedIn(pollData, currentUser?.id);
  const pollPcts = pollData ? pollPercentages((pollData.options || []).map(pollOptionVotes)) : [];

  const rawDate = livePost?.createdAt || post.createdAt || post.timestamp || livePost?.timestamp;
  const formatExactDateTime = (ts) => {
    if (!ts) return post.time || 'Recent';
    const date = new Date(ts);
    if (isNaN(date.getTime())) return post.time || String(ts);
    const timeStr = date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit', hour12: true });
    const dateStr = date.toLocaleDateString([], { month: 'short', day: 'numeric', year: 'numeric' });
    return `${dateStr} • ${timeStr}`;
  };

  const exactDateTime = formatExactDateTime(rawDate);

  const handleCardClick = (e) => {
    e.preventDefault();
    e.stopPropagation();
    navigate(`/post/${post.id}`, { state: { from: 'chat' } });
  };

  const hasMedia = mediaList.length > 0;
  const hasPoll = Boolean(pollData);
  const mediaCount = mediaList.length;

  // Determine layout class
  let layoutClass = styles.layoutTextOnly;
  if (hasMedia && hasPoll) {
    layoutClass = mediaCount === 1 ? styles.layoutImagePoll : styles.layoutMultiImagePoll;
  } else if (hasMedia) {
    if (mediaCount === 1) layoutClass = styles.layoutSingleImage;
    else if (mediaCount === 2) layoutClass = styles.layoutTwoImages;
    else if (mediaCount === 3) layoutClass = styles.layoutThreeImages;
    else layoutClass = styles.layoutFourImages;
  } else if (hasPoll) {
    layoutClass = styles.layoutPollOnly;
  }

  // Render media layout with preserved aspect ratio
  const renderMedia = () => {
    if (!hasMedia) return null;

    if (mediaCount === 1) {
      const item = mediaList[0];
      const rawAspect = item.aspectRatio || naturalAspects[0] || null;
      // Clamp aspect ratio between 0.65 (portrait) and 2.2 (wide landscape)
      const clampedAspect = rawAspect ? Math.max(0.65, Math.min(2.2, rawAspect)) : null;
      const isVideo = item.type === 'video' || item.isVideo;

      return (
        <div
          className={styles.mediaSingle}
          style={clampedAspect ? { aspectRatio: `${clampedAspect}` } : { aspectRatio: '16 / 9' }}
          data-aspect-ratio={clampedAspect || '16 / 9'}
        >
          <PreviewImage
            src={item.url}
            alt=""
            className={styles.mediaCoverImg}
            loading="lazy"
            onLoad={(e) => {
              const nw = e.target.naturalWidth;
              const nh = e.target.naturalHeight;
              if (nw && nh && !naturalAspects[0]) {
                setNaturalAspects(prev => ({ ...prev, 0: nw / nh }));
              }
            }}
          />
          {isVideo && (
            <div className={styles.videoPlayOverlay} aria-label="Video">
              <Play size={16} fill="currentColor" />
            </div>
          )}
        </div>
      );
    }

    if (mediaCount === 2) {
      return (
        <div className={styles.mediaTwo}>
          {mediaList.slice(0, 2).map((item, idx) => (
            <div key={idx} className={styles.mediaGridItem}>
              <PreviewImage
                src={item.url}
                alt=""
                className={styles.mediaCoverImg}
                loading="lazy"
              />
              {(item.type === 'video' || item.isVideo) && (
                <div className={styles.videoPlayOverlay} aria-label="Video">
                  <Play size={14} fill="currentColor" />
                </div>
              )}
            </div>
          ))}
        </div>
      );
    }

    if (mediaCount === 3) {
      return (
        <div className={styles.mediaThree}>
          <div className={styles.mediaThreeLeft}>
            <PreviewImage
              src={mediaList[0].url}
              alt=""
              className={styles.mediaCoverImg}
              loading="lazy"
            />
            {(mediaList[0].type === 'video' || mediaList[0].isVideo) && (
              <div className={styles.videoPlayOverlay} aria-label="Video">
                <Play size={14} fill="currentColor" />
              </div>
            )}
          </div>
          <div className={styles.mediaThreeRight}>
            {mediaList.slice(1, 3).map((item, idx) => (
              <div key={idx + 1} className={styles.mediaGridItem}>
                <PreviewImage
                  src={item.url}
                  alt=""
                  className={styles.mediaCoverImg}
                  loading="lazy"
                />
                {(item.type === 'video' || item.isVideo) && (
                  <div className={styles.videoPlayOverlay} aria-label="Video">
                    <Play size={14} fill="currentColor" />
                  </div>
                )}
              </div>
            ))}
          </div>
        </div>
      );
    }

    // 4+ images: 2x2 grid with +N on 4th image
    const overflowCount = mediaCount - 4;
    return (
      <div className={styles.mediaFour}>
        {mediaList.slice(0, 4).map((item, idx) => (
          <div key={idx} className={styles.mediaGridItem}>
            <PreviewImage
              src={item.url}
              alt=""
              className={styles.mediaCoverImg}
              loading="lazy"
            />
            {(item.type === 'video' || item.isVideo) && (
              <div className={styles.videoPlayOverlay} aria-label="Video">
                <Play size={14} fill="currentColor" />
              </div>
            )}
            {idx === 3 && overflowCount > 0 && (
              <div className={styles.moreOverlay}>
                <span>+{overflowCount}</span>
              </div>
            )}
          </div>
        ))}
      </div>
    );
  };

  const rawPollQuestion = pollData ? (typeof pollData.question === 'string' ? pollData.question : getOptionText(pollData.question) || 'Poll') : '';
  // A poll made in the composer uses the post text as its question; the text
  // is already shown above, so the header then just says "Poll".
  const sameWords = (a, b) => {
    const norm = (v) => String(v || '').toLowerCase().replace(/\s+/g, ' ').replace(/[\s.?!:;,…]+$/u, '').trim();
    return norm(a) !== '' && norm(a) === norm(b);
  };
  const pollQuestionText = sameWords(rawPollQuestion, contentText) ? 'Poll' : rawPollQuestion;

  return (
    <div
      className={`${styles.container} ${layoutClass} ${isMe ? styles.containerMe : styles.containerThem}`}
      onClick={handleCardClick}
      role="article"
      aria-label={`Post by ${authorName}`}
    >
      <div className={styles.authorRow}>
        <Avatar src={authorAvatar} name={authorName} size="38px" />
        <div className={styles.authorMeta}>
          <span className={styles.authorName}>{authorName}</span>
          {authorUsername && (
            <span className={styles.authorUsername}>@{authorUsername.replace(/^@/, '')}</span>
          )}
        </div>
        {hasPoll && (
          <div className={styles.pollBadgeTop} title="Poll" aria-label="Poll">
            <BarChart2 size={15} className={styles.pollBadgeIcon} />
          </div>
        )}
      </div>

      {contentText && (
        <div className={styles.threeLineContent} title={contentText}>
          {contentText}
        </div>
      )}

      {renderMedia()}

      {pollData && !hasMedia && (
        /* Poll-only: compact poll preview with option bars */
        <div className={styles.pollPreviewWidget}>
          <div className={styles.pollHeader}>
            <BarChart2 size={13} className={styles.pollIcon} />
            <span className={styles.pollQuestion}>
              {pollQuestionText}
            </span>
          </div>
          <div className={styles.pollOptionsList}>
            {pollData.options.slice(0, 4).map((opt, idx) => {
              const optText = getOptionText(opt);
              // Results only for someone who has voted, as on the post itself.
              const pct = pollShowsResults ? pollPcts[idx] : 0;
              return (
                <div key={opt.id || idx} className={styles.pollOptionItem}>
                  {pollShowsResults && <div className={styles.pollOptionFill} style={{ width: `${pct}%` }} />}
                  <span className={styles.pollOptionText}>{optText}</span>
                  {pollShowsResults && <span className={styles.pollOptionVotes}>{pct}%</span>}
                </div>
              );
            })}
          </div>
          {pollData.options.length > 4 && (
            <span className={styles.pollOptionText}>
              +{pollData.options.length - 4} more {pollData.options.length - 4 === 1 ? 'option' : 'options'}
            </span>
          )}
        </div>
      )}

      <div className={styles.metaRow}>
        <span className={styles.timestampText}>{exactDateTime}</span>
      </div>
    </div>
  );
}
