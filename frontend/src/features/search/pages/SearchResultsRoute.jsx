import { useMemo, useState, useEffect, useRef, useCallback, memo } from 'react';
import { toSummaryText } from '@shared/utils/communityText';
import { useSearchParams, useNavigate, useLocation } from 'react-router-dom';
import { useUrlState } from '@shared/hooks/useUrlState';
import { Search, Clock, X, RefreshCw, AlertCircle, ChevronLeft, Loader2, Users, Activity, Globe2, FileText } from '@shared/components/icons';
import { useGlobalSearch } from '@features/search/hooks/useGlobalSearch';
import { useDelayedFlag } from '@features/search/hooks/useDelayedFlag';
import Avatar from '@shared/components/avatar/Avatar';
import { CollegeRepresentativeBadge } from '@shared/components/badges/CollegeRepresentativeBadge';
import { isImageUrl } from '@shared/utils/avatar';
import { getProcessedAvatarUrl } from '@shared/components/avatar/Avatar';
import Skeleton from '@shared/components/skeletons/Skeleton';
import SearchLayout from '../components/SearchLayout';
import FollowButton from '@shared/components/ui/FollowButton';
import { useCrewActivities } from '@shared/hooks/useCrew';
import { useDebouncedState } from '@shared/hooks/useDebounce';
import { useSmartBack } from '@shared/hooks/useSmartBack';
import { searchApi } from '@shared/api/apiClient';
import Post from '@features/feed/components/post/Post';
import CrewCard from '@features/crew/components/cards/CrewCard';
import styles from './SearchResultsRoute.module.css';
import { useWhiteSurface } from '@shared/hooks/useWhiteSurface';
import { afterPageTransition, hasPageTransitionDriver, keepPageTransition } from '@shared/lib/navigation/pageTransition';
import { usePageTransition } from '@shared/hooks/usePageTransition';
import { CENTRE_EFFECT } from '@shared/lib/navigation/centreTransition';
import { mayFocusText } from '@shared/utils/textFocus';

const QUICK_CHIPS = [
  { id: 'all', label: 'All', Icon: null },
  { id: 'people', label: 'People', Icon: Users },
  { id: 'activities', label: 'Activities', Icon: Activity },
  { id: 'communities', label: 'Communities', Icon: Globe2 },
  { id: 'posts', label: 'Posts', Icon: FileText },
];

// ── Memoized row components ──────────────────────────────────────────────────
// memo + stable props (data refs are stable between renders via the query
// cache; onOpen is a useCallback) means unchanged rows skip re-rendering entirely
// when the user types or a background refetch resolves.

const UserRow = memo(function UserRow({ data, onOpen }) {
  return (
    <div className={`${styles.resultItem} ${styles.resultCard}`} onClick={() => onOpen('user', data)}>
      <Avatar src={data.avatar} name={data.displayName} size="44px" disableHover />
      <div className={styles.feedInfo}>
        <span className={styles.feedName} style={{ display: 'inline-flex', alignItems: 'center', gap: '4px' }}>
          {data.displayName}
          <CollegeRepresentativeBadge isCampusRep={data.isCampusRep} user={data} size="sm" />
        </span>
        <span className={styles.feedSub}>@{data.username}</span>
      </div>
      <div onClick={(e) => e.stopPropagation()}>
        <FollowButton targetUsername={data.username} initialFollowing={data.isFollowing} size="sm" />
      </div>
    </div>
  );
});

const CommunityRow = memo(function CommunityRow({ data, onOpen }) {
  const [imgError, setImgError] = useState(false);
  const avatar = data.avatarKey || data.avatar;
  const memberCount = data.memberCount || data.membersCount || data.members || 0;
  const summary = toSummaryText(data.description);
  const hasDescription = Boolean(summary && summary.toLowerCase() !== data.name?.toLowerCase());

  return (
    <div className={`${styles.resultItem} ${styles.resultCard}`} onClick={() => onOpen('community', data)}>
      <div className={styles.communityIconBox}>
        {avatar && isImageUrl(avatar) && !imgError ? (
          <img
            src={getProcessedAvatarUrl(avatar)}
            alt={data.name || 'Community'}
            className={styles.communityAvatarImg}
            onError={() => setImgError(true)}
          />
        ) : (
          <span>{data.name?.charAt(0).toUpperCase()}</span>
        )}
      </div>
      <div className={styles.feedInfo}>
        <div className={styles.rowHeaderTitle}>
          <span className={styles.feedName}>{data.name}</span>
        </div>
        {hasDescription && (
          <span className={styles.feedDesc}>
            {summary}
          </span>
        )}
        <span className={styles.feedSub}>
          <Users size={13} /> {memberCount} {memberCount === 1 ? 'member' : 'members'}
        </span>
      </div>
    </div>
  );
});

export default function SearchResultsRoute() {
  const crewActivities = useCrewActivities();
  // Light theme on a phone: white behind the page, not the blue gradient.
  useWhiteSurface();
  const [searchParams, setSearchParams] = useSearchParams();
  const rawQ = searchParams.get('q') || '';
  const navigate = useNavigate();
  // Whatever a result opens (a person, a community, an activity, a post) opens
  // out of the centre of the screen in the app. The search page's own
  // navigations (below) stay plain.
  const { open: openPage } = usePageTransition({ effect: CENTRE_EFFECT });
  const location = useLocation();
  const goBack = useSmartBack();
  const containerRef = useRef(null);
  const searchInputRef = useRef(null);
  const loadMoreRef = useRef(null);

  const {
    value: inputVal,
    debouncedValue: debouncedQuery,
    setValue: setInputVal,
    resetValue: resetInputVal,
    setImmediateValue: setImmediateInputVal,
  } = useDebouncedState(rawQ, 200);

  // The result-type filter is part of what the URL describes, so a shared or
  // reloaded /search link comes back showing the same filtered results.
  // Replace rather than push: a filter is a refinement of the same search, not
  // a separate place to press Back to.
  const [activeChip, setActiveChip] = useUrlState('type', 'all', {
    allowed: ['all', 'people', 'activities', 'communities', 'posts'],
  });

  // Arrived here via the mobile header hand-off (first keystroke there navigates here).
  const [shouldAutoFocus] = useState(() => Boolean(location.state?.autoFocus) && mayFocusText());

  useEffect(() => {
    if (location.state?.autoFocus) {
      // Keeps only the page-transition mark, so a search opened with the
      // app's slide still closes with it.
      navigate(location.pathname + location.search, { replace: true, state: keepPageTransition(location.state) });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (shouldAutoFocus) {
      // After the app's slide has landed: the keyboard resizes the page, and
      // raising it mid-motion moved the page under its own slide.
      let cancelled = false;
      const focusTimer = setTimeout(() => {
        afterPageTransition(() => {
          if (!cancelled) searchInputRef.current?.focus();
        });
      }, 50);
      return () => {
        cancelled = true;
        clearTimeout(focusTimer);
      };
    }
  }, [shouldAutoFocus]);

  const [recentSearches, setRecentSearches] = useState(() => {
    try {
      const saved = localStorage.getItem('meetifyy_recent_searches');
      const parsed = saved ? JSON.parse(saved) : [];
      return Array.isArray(parsed) ? parsed.filter(s => typeof s === 'string' && s.length >= 2).slice(0, 10) : [];
    } catch {
      return [];
    }
  });

  // Load persisted recent searches from backend on boot
  useEffect(() => {
    let mounted = true;
    searchApi.getRecentSearches()
      .then((serverRecents) => {
        if (mounted && Array.isArray(serverRecents) && serverRecents.length > 0) {
          const validRecents = serverRecents.filter(s => typeof s === 'string' && s.length >= 2);
          setRecentSearches(validRecents);
          localStorage.setItem('meetifyy_recent_searches', JSON.stringify(validRecents));
        }
      })
      .catch(() => {});
    return () => { mounted = false; };
  }, []);

  // Track the raw URL search parameter to prevent circular update loops
  const prevRawQRef = useRef(rawQ);
  // Track the last debounced value we acted on. The write-to-URL effect below
  // depends on both `debouncedQuery` AND `rawQ`, so it re-runs whenever the URL
  // changes too — even when the change came from OUTSIDE this input (back/forward
  // nav, or the header GlobalSearch on desktop). In that case `debouncedQuery` is
  // stale, and writing it back to the URL clobbers the newer value → a ping-pong
  // that flickers the search bar and breaks the clear button. This ref lets the
  // effect write ONLY when the debounced value itself actually moved (user typed).
  const prevDebouncedRef = useRef(debouncedQuery);

  // Synchronize inputVal from rawQ when rawQ changes externally (back/forward
  // navigation, deep link, initial load). Never while this input is focused —
  // the field the user is typing in is the source of truth, and echoing a
  // slightly-stale URL value back into it is what made the text jump/revert.
  useEffect(() => {
    if (rawQ === prevRawQRef.current) return;
    prevRawQRef.current = rawQ;
    if (document.activeElement === searchInputRef.current) return;
    setImmediateInputVal(rawQ);
  }, [rawQ, setImmediateInputVal]);

  // Sync debounced query to URL searchParams without ping-ponging.
  // Guard: act only when the DEBOUNCED value genuinely changed (the user typed).
  // If this effect re-ran only because `rawQ` changed externally, `debouncedQuery`
  // still equals what we last saw, so we bail out instead of writing a stale value
  // back over the fresher URL.
  useEffect(() => {
    if (debouncedQuery === prevDebouncedRef.current) return;
    prevDebouncedRef.current = debouncedQuery;
    const trimmed = debouncedQuery.trim();
    if (trimmed !== rawQ) {
      prevRawQRef.current = trimmed;
      setSearchParams(trimmed ? { q: trimmed } : {}, { replace: true });
    }
  }, [debouncedQuery, rawQ, setSearchParams]);

  const {
    results,
    isLoading,
    isSearching,
    isError,
    refetch,
    fetchNextPage,
    hasNextPage,
    isFetchingNextPage,
  } = useGlobalSearch(debouncedQuery, 30, activeChip);
  // The in-field "updating" spinner waits out quick round trips instead of
  // blinking on every keystroke.
  const showUpdating = useDelayedFlag(isSearching && !isLoading, 300);

  // Stable identity (functional setState, no dependency on recentSearches) so the
  // memoized row `onOpen` handler below never changes ref while typing — rows stay memoized.
  const addRecentSearch = useCallback((term) => {
    if (!term || typeof term !== 'string') return;
    const cleanTerm = term.trim();
    if (cleanTerm.length < 2) return;
    setRecentSearches((prev) => {
      const updated = [cleanTerm, ...prev.filter(s => typeof s === 'string' && s.length >= 2 && s.toLowerCase() !== cleanTerm.toLowerCase())].slice(0, 10);
      localStorage.setItem('meetifyy_recent_searches', JSON.stringify(updated));
      return updated;
    });
    searchApi.addRecentSearch(cleanTerm).catch(() => {});
  }, []);

  const handleSelectSearch = useCallback((term) => {
    const trimmed = term.trim();
    if (trimmed) {
      setImmediateInputVal(trimmed);
      prevRawQRef.current = trimmed;
      setSearchParams({ q: trimmed }, { replace: true });
      if (trimmed.length >= 2) {
        addRecentSearch(trimmed);
      }
    } else {
      resetInputVal('');
      prevRawQRef.current = '';
      setSearchParams({}, { replace: true });
    }
  }, [addRecentSearch, resetInputVal, setImmediateInputVal, setSearchParams]);


  const removeRecentSearch = (e, term) => {
    e.stopPropagation();
    e.preventDefault();
    const updated = recentSearches.filter(s => s !== term);
    setRecentSearches(updated);
    localStorage.setItem('meetifyy_recent_searches', JSON.stringify(updated));
    searchApi.removeRecentSearch(term).catch(() => {});
  };

  const clearAllRecent = (e) => {
    if (e) {
      e.stopPropagation();
      e.preventDefault();
    }
    setRecentSearches([]);
    localStorage.setItem('meetifyy_recent_searches', JSON.stringify([]));
    searchApi.clearRecentSearches().catch(() => {});
  };

  const activitiesById = useMemo(() => {
    const m = new Map();
    (crewActivities || []).forEach((a) => { if (a?.id != null) m.set(String(a.id), a); });
    return m;
  }, [crewActivities]);

  // Single stable open handler for all memoized rows.
  const openEntity = useCallback((kind, data) => {
    if (kind === 'user') {
      addRecentSearch(data.username);
      openPage(`/profile/${data.username}`);
    } else if (kind === 'community') {
      if (data.name) addRecentSearch(data.name);
      openPage(`/communities/${data.id}`);
    } else if (kind === 'activity') {
      if (data.title) addRecentSearch(data.title);
      openPage(`/crew/${data.id}`);
    } else if (kind === 'post') {
      openPage(`/post/${data.id}`);
    }
  }, [addRecentSearch, openPage]);

  const handlePostClick = useCallback((data, options) => {
    if (options?.focusComment) {
      openPage(`/post/${data.id}`, { state: { post: data, focusComment: true, from: location.pathname } });
    } else {
      openEntity('post', data);
    }
  }, [openEntity, openPage, location.pathname]);

  const handleCommentClick = useCallback((data) => {
    handlePostClick(data, { focusComment: true });
  }, [handlePostClick]);

  // Interleave search & discovery feed evenly across entity categories
  const activeFeed = useMemo(() => {
    const uList = (results.users || []).map(r => ({ kind: 'user', data: r.item, id: `su-${r.item.id}` }));
    const cList = (results.communities || []).map(r => ({ kind: 'community', data: r.item, id: `sc-${r.item.id}` }));
    const aList = (results.crew || []).map(r => ({ kind: 'activity', data: r.item, id: `sa-${r.item.id}` }));
    const pList = (results.posts || []).map(r => ({ kind: 'post', data: r.item, id: `sp-${r.item.id}` }));

    const feed = [];
    const maxItems = Math.max(uList.length, cList.length, aList.length, pList.length);

    for (let i = 0; i < maxItems; i++) {
      if (uList[i]) feed.push(uList[i]);
      if (aList[i]) feed.push(aList[i]);
      if (cList[i]) feed.push(cList[i]);
      if (pList[i]) feed.push(pList[i]);
    }

    return feed;
  }, [results]);

  // Auto-fetch the next page when the sentinel row scrolls into view.
  useEffect(() => {
    const el = loadMoreRef.current;
    if (!el || !hasNextPage) return;
    const observer = new IntersectionObserver((entries) => {
      if (entries[0]?.isIntersecting && !isFetchingNextPage) {
        fetchNextPage();
      }
    }, { rootMargin: '200px' });
    observer.observe(el);
    return () => observer.disconnect();
  }, [hasNextPage, isFetchingNextPage, fetchNextPage]);

  const filteredFeed = useMemo(() => {
    if (activeChip === 'all') return activeFeed;
    if (activeChip === 'people') return activeFeed.filter(item => item.kind === 'user');
    if (activeChip === 'activities') return activeFeed.filter(item => item.kind === 'activity');
    if (activeChip === 'communities') return activeFeed.filter(item => item.kind === 'community');
    if (activeChip === 'posts') return activeFeed.filter(item => item.kind === 'post');
    return activeFeed;
  }, [activeFeed, activeChip]);

  const hasQuery = inputVal.trim().length > 0;
  const sectionLabel = hasQuery
    ? `Showing results for "${inputVal.trim()}"`
    : 'Suggested for you';

  return (
    <>
      <SearchLayout section={activeChip} mainRef={containerRef}>
        <div className={styles.searchShell}>
        {/* Sticky Search Header */}
        <div className={styles.header} role="search">
          <div className={styles.topRow}>
            <button
              className={styles.backBtn}
              aria-label="Go back"
              onClick={() => goBack('/home')}
            >
              <ChevronLeft size={20} />
            </button>
            <div className={styles.searchPill}>
              <Search size={18} className={styles.searchPillIcon} aria-hidden="true" />
              <input
                ref={searchInputRef}
                type="text"
                autoFocus={shouldAutoFocus && !hasPageTransitionDriver()}
                className={styles.searchInput}
                placeholder="Search..."
                value={inputVal}
                aria-label="Search field"
                onChange={(e) => setInputVal(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' && inputVal.trim()) {
                    addRecentSearch(inputVal);
                  }
                }}
              />
              {showUpdating && (
                <Loader2 size={16} className={styles.updatingSpinner} aria-label="Updating results" />
              )}
              {inputVal && (
                <button
                  type="button"
                  className={styles.clearBtn}
                  aria-label="Clear search text"
                  onMouseDown={(e) => e.preventDefault()}
                  onClick={() => handleSelectSearch('')}
                >
                  <X size={16} />
                </button>
              )}
            </div>
          </div>

          {/* Quick Filter Chips — shown only when user has typed search query */}
          {hasQuery && (
            <div className={styles.filterRow} role="tablist" aria-label="Search entity filters">
              {QUICK_CHIPS.map(({ id, label, Icon }) => (
                <button
                  key={id}
                  role="tab"
                  aria-selected={activeChip === id}
                  className={`${styles.filterChip} ${activeChip === id ? styles.filterChipActive : ''}`}
                  onClick={() => setActiveChip(id)}
                >
                  {Icon && <Icon size={14} />}
                  <span>{label}</span>
                </button>
              ))}
            </div>
          )}

          {/* Recent searches Bar */}
          {!hasQuery && recentSearches.length > 0 && (
            <div className={styles.recentRow}>
              <div className={styles.recentLabel}>
                <Clock size={13} />
                <span>Recent searches</span>
                <button className={styles.clearAllBtn} onClick={clearAllRecent}>
                  Clear all
                </button>
              </div>
              <div className={styles.recentList}>
                {recentSearches.map((term) => (
                  <span key={term} className={styles.recentChip} onClick={() => handleSelectSearch(term)}>
                    {term}
                    <X size={11} aria-label={`Remove recent search ${term}`} onClick={(e) => removeRecentSearch(e, term)} />
                  </span>
                ))}
              </div>
            </div>
          )}
        </div>

        {/* Scrollable Results Body */}
        <div className={styles.body}>
          {isLoading ? (
            <div className={styles.resultsList}>
              {[1, 2, 3, 4, 5, 6].map((i) => (
                <div key={i} className={styles.skeletonCard}>
                  <Skeleton type="circle" width="46px" height="46px" />
                  <div className={styles.skeletonCol}>
                    <Skeleton type="text" width="40%" height="16px" />
                    <Skeleton type="text" width="65%" height="13px" />
                  </div>
                </div>
              ))}
            </div>
          ) : isError && filteredFeed.length === 0 ? (
            <div className={styles.stateContainer}>
              <div className={`${styles.stateIconRing} ${styles.stateIconRingDanger}`}>
                <AlertCircle size={28} />
              </div>
              <h3 className={styles.stateTitle}>Network error</h3>
              <p className={styles.stateSub}>Could not load search results. Check your connection and try again.</p>
              <button className={styles.stateBtn} onClick={() => refetch()}>
                <RefreshCw size={14} /> Retry
              </button>
            </div>
          ) : filteredFeed.length === 0 ? (
            <div className={styles.stateContainer}>
              <div className={styles.stateIconRing}>
                <Search size={28} />
              </div>
              <h3 className={styles.stateTitle}>No results found</h3>
              <p className={styles.stateSub}>Try searching for another keyword or browse popular communities.</p>
              <button className={styles.stateBtn} onClick={() => handleSelectSearch('')}>
                Show all items
              </button>
            </div>
          ) : (
            <div className={styles.resultsList}>
              <div className={styles.sectionLabel}>{sectionLabel}</div>
              {filteredFeed.map(({ kind, data, id }) => {
                if (kind === 'user') {
                  return <UserRow key={id} data={data} onOpen={openEntity} />;
                }
                if (kind === 'activity') {
                  const activityData = activitiesById.get(String(data.id)) || data;
                  return (
                    <div key={id} className={`${styles.resultItem} ${styles.crewCardWrapper}`}>
                      <CrewCard
                        activity={activityData}
                        onClick={() => openEntity('activity', activityData)}
                      />
                    </div>
                  );
                }
                if (kind === 'community') {
                  return <CommunityRow key={id} data={data} onOpen={openEntity} />;
                }
                if (kind === 'post') {
                  return (
                    <div key={id} className={`${styles.resultItem} ${styles.postWrapper}`}>
                      <Post postData={data} onClick={handlePostClick} onCommentClick={handleCommentClick} />
                    </div>
                  );
                }
                return null;
              })}

              {hasNextPage && (
                <div ref={loadMoreRef} className={styles.loadMoreRow}>
                  {isFetchingNextPage ? (
                    <div className="spinner" aria-label="Loading more results" />
                  ) : (
                    <button className={styles.loadMoreBtn} onClick={() => fetchNextPage()}>
                      Load more
                    </button>
                  )}
                </div>
              )}
            </div>
          )}
        </div>
      </div>
      </SearchLayout>
    </>
  );
}
