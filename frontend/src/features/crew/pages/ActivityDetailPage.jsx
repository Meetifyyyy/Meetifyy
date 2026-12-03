import { useState, useMemo, useEffect, useRef, lazy, Suspense } from 'react';
import { createPortal } from 'react-dom';
import { useLocation, useParams, useNavigate } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useAuth } from '@shared/context/AuthContext';
import { CollegeRepresentativeBadge } from '@shared/components/badges/CollegeRepresentativeBadge';
import { useSmartBack } from '@shared/hooks/useSmartBack';
import { useMediaQuery } from '@shared/hooks/useMediaQuery';
import Avatar from '@shared/components/avatar/Avatar';
import ConfirmModal from '@shared/components/modals/ConfirmModal';
import ShareActivityModal from '../components/modals/ShareActivityModal';
import InviteFriendsModal from '@shared/components/modals/InviteFriendsModal';
import CalendarIcon from '@shared/components/ui/CalendarIcon';
import styles from './ActivityDetailPage.module.css';
import { Bookmark, UserPlus, CircleXIcon, ChevronLeft } from '@shared/components/icons';
import { showToast } from '@shared/utils/toast';
import { useSavedActivitiesStore } from '@shared/stores/savedActivitiesStore';
import { useActivityRsvp, rsvpFromActivity } from '../hooks/useActivityRsvp';
import { useNotGoingAttendees } from '../hooks/useNotGoingAttendees';
import RsvpButtons from '../components/RsvpButtons';
import { useActivityLifecycle } from '../hooks/useActivityLifecycle';
import { useActivityById, useActivityAttendees } from '@shared/hooks/useCrew';
import { useAmbientTint } from '@shared/hooks/useAmbientTint';
import { useSystemBars } from '@shared/hooks/useSystemBars';
// Deferred: the discussion pulls its own message page and joins a socket room.
// Loading it with the route made the detail page wait on a module and a request
// that nothing above the fold needs. It mounts once the core content has
// painted and the panel is near the viewport.
const ActivityDiscussion = lazy(() =>
  import('../components/ActivityDiscussion').then(m => ({ default: m.ActivityDiscussion })),
);
import ActivityDetailSkeleton from '../components/ActivityDetailSkeleton';
import NotFoundState from '@shared/components/ui/NotFoundState';
import { ErrorState, OfflineScreen } from '@shared/components/ui/StateViews';
import { useOnlineStatus } from '@shared/lib/networkStatus';
import { OfflineError, blockIfOffline } from '@shared/lib/offlineGuard';
import { isNetworkLevelFailure } from '@shared/utils/networkErrors';
import { activitiesApi, getMediaUrl } from '@shared/api/apiClient';

/* ── Access denied ─────────────────────────────────────────────
 * The server decides access and answers 403 with a code; these are the
 * matching UI states. The copy is intentionally generic — the response the
 * client receives carries no title, description, location, host or attendees
 * for an activity the viewer may not see.
 * ─────────────────────────────────────────────────────────── */
const ACCESS_DENIED_COPY = {
  COLLEGE_RESTRICTED: {
    title: 'This activity is from another college',
    message: "You can't access this activity because it's from another college. Ask the host for an invite if you'd like to join.",
  },
  PRIVATE: {
    title: 'This activity is private',
    message: 'This activity is private and you do not have access. Only people the host invites can view or join it.',
  },
  DEFAULT: {
    title: "You don't have access to this activity",
    message: 'You do not have permission to view this activity.',
  },
};

function LockIcon() {
  return (
    <svg width="42" height="42" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <rect x="3" y="11" width="18" height="11" rx="2" ry="2" />
      <path d="M7 11V7a5 5 0 0 1 10 0v4" />
    </svg>
  );
}

import {
  DEFAULT_ACTIVITY_COVERS,
  getDefaultActivityCover as getDefaultCover,
} from '@shared/utils/activityCover';
import { useGuardedMutation } from '@shared/hooks/useGuardedMutation';


function formatDateTime(activity) {
  if (!activity) return '';
  const startRaw = activity.startDate || activity.date || activity.createdAt;
  if (!startRaw) return '';
  
  const startD = new Date(startRaw);
  if (isNaN(startD.getTime())) return '';

  const endRaw = activity.endDate;
  const endD = endRaw ? new Date(endRaw) : new Date(startD.getTime() + 60 * 60 * 1000);

  const startDateFormatted = startD.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
  const startTimeStr = activity.time || startD.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });

  if (endD && !isNaN(endD.getTime())) {
    const endDateFormatted = endD.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
    const endTimeStr = activity.endTime || endD.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });

    if (startDateFormatted === endDateFormatted) {
      return `${startDateFormatted} • ${startTimeStr} – ${endTimeStr}`;
    } else {
      return `${startDateFormatted} • ${startTimeStr} - ${endDateFormatted} • ${endTimeStr}`;
    }
  }

  return `${startDateFormatted} • ${startTimeStr}`;
}


/**
 * Tail control for the attendee list.
 *
 * The detail payload embeds only the first page of attendees, so a large
 * activity opens fast; the rest are fetched here, on request, one cursor page
 * at a time. Renders nothing when everything is already on screen.
 */
function AttendeesMore({ canExpand, total, shown, onExpand, hasNextPage, isFetching, onLoadMore }) {
  if (isFetching) {
    return (
      <div className={styles.attendeesMore}>
        <span className={`spinner ${styles.attendeesMoreSpinner}`} role="status" aria-label="Loading attendees" />
      </div>
    );
  }
  if (canExpand) {
    const remaining = Math.max((total || 0) - shown, 0);
    return (
      <button type="button" className={styles.attendeesMoreBtn} onClick={onExpand}>
        {remaining > 0 ? `Show all ${total} attendees` : 'Show all attendees'}
      </button>
    );
  }
  if (hasNextPage) {
    return (
      <button type="button" className={styles.attendeesMoreBtn} onClick={() => onLoadMore()}>
        Load more
      </button>
    );
  }
  return null;
}

/** Host first, then the expanded pages, then anything only the embed has. */
function mergeAttendees(embedded, fetched, { hostLeads = false } = {}) {
  if (!fetched.length) return embedded;
  const byId = new Map();
  if (hostLeads) embedded.slice(0, 1).forEach(u => { if (u?.id) byId.set(String(u.id), u); });
  fetched.forEach(u => { if (u?.id && !byId.has(String(u.id))) byId.set(String(u.id), u); });
  embedded.forEach(u => { if (u?.id && !byId.has(String(u.id))) byId.set(String(u.id), u); });
  return Array.from(byId.values());
}

function AttendeeRow({ person, isHost, onOpen }) {
  return (
    <div className={styles.attendeeRow} onClick={() => onOpen(person)}>
      <Avatar
        src={person.avatar}
        name={person.displayName || person.username}
        size="44px"
        className={styles.attendeeAvatar}
      />
      <div className={styles.attendeeMeta}>
        <div className={styles.attendeeNameRow}>
          <span className={styles.attendeeName}>{person.displayName || person.username}</span>
          <CollegeRepresentativeBadge isCampusRep={person.isCampusRep} user={person} size="md" />
        </div>
        <span className={styles.attendeeRole}>@{person.username}{isHost ? ' (Host)' : ''}</span>
      </div>
    </div>
  );
}

/**
 * The Attendees card's body: "Going" (host first, then members) and
 * "Not going". Rendered twice by the page (desktop column, phone column), so
 * it is one component rather than two copies of the markup.
 */
function AttendeeGroups({ hostId, going, goingTotal, goingMore, notGoing, notGoingTotal, notGoingMore, onOpen }) {
  return (
    <>
      <section className={styles.attendeeGroup} aria-label={`Going (${goingTotal})`}>
        <h4 className={styles.attendeeGroupTitle}>Going ({goingTotal})</h4>
        <div className={styles.attendeesList}>
          {going.map((person) => person && (
            <AttendeeRow key={person.id} person={person} isHost={person.id === hostId} onOpen={onOpen} />
          ))}
          {goingMore}
        </div>
      </section>
      <section className={styles.attendeeGroup} aria-label={`Not going (${notGoingTotal})`}>
        <h4 className={styles.attendeeGroupTitle}>Not going ({notGoingTotal})</h4>
        <div className={styles.attendeesList}>
          {notGoing.length === 0 && !notGoingMore ? (
            <span className={styles.attendeeGroupEmpty}>No one yet</span>
          ) : notGoing.map((person) => person && (
            <AttendeeRow key={person.id} person={person} isHost={false} onOpen={onOpen} />
          ))}
          {notGoingMore}
        </div>
      </section>
    </>
  );
}

/* ── Main component ────────────────────────────────────────── */
export default function ActivityDetailPage() {
  // Fixed edge to edge on a phone, over the activity's own imagery: both system
  // bars are drawn over by the page, with light icons.
  useSystemBars({ status: 'transparent', statusIcons: 'light', navigation: 'transparent', navigationIcons: 'light', canvas: true });
  const { id } = useParams();
  const cleanId = useMemo(() => id ? id.replace(/^(act_)+/, '') : id, [id]);
  const location = useLocation();
  const { currentUser } = useAuth();
  const goBack = useSmartBack();
  const queryClient = useQueryClient();
  const {
    data: rawActivity,
    isLoading: isActivityLoading,
    isError: isActivityError,
    error: activityError,
    refetch: refetchActivity,
    isAccessDenied,
    accessDeniedCode,
    accessDeniedMessage,
  } = useActivityById(cleanId);
  const online = useOnlineStatus();

  const activity = useMemo(() => {
    // rawActivity is the authoritative server data (patched optimistically by useActivityRsvp).
    // location.state?.activity is only used as visual scaffolding (title, cover, etc.) while
    // the network request is in-flight — it MUST NOT drive join-sensitive state, and it is
    // discarded outright once the server denies access, so navigation state can never be
    // used to render a restricted activity.
    const baseAct = isAccessDenied ? null : (rawActivity || location.state?.activity);
    if (!baseAct) return null;

    const hostUser = baseAct.creator || baseAct.members?.find(m => m.userId === baseAct.creatorId)?.user;
    const hostId = baseAct.creatorId || hostUser?.id;
    const hostName = hostUser?.displayName || baseAct.members?.find(m => m.userId === baseAct.creatorId)?.user?.displayName || 'Host';
    const hostUsername = hostUser?.username || baseAct.members?.find(m => m.userId === baseAct.creatorId)?.user?.username || 'host';
    const hostAvatar = hostUser?.avatar || baseAct.members?.find(m => m.userId === baseAct.creatorId)?.user?.avatar || '';
    const hostIsCampusRep = hostUser?.isCampusRep || baseAct.members?.find(m => m.userId === baseAct.creatorId)?.user?.isCampusRep || false;

    // Members with status MEMBER (rich objects for the attendee list)
    const memberObjs = baseAct.members?.filter(m => m.status === 'MEMBER').map(m => m.user).filter(Boolean) || [];

    // Ensure host is included in _membersData if missing
    const allMembersData = [...memberObjs];
    if (hostUser && !allMembersData.some(u => u.id === hostUser.id)) {
      allMembersData.unshift(hostUser);
    } else if (!allMembersData.some(u => u.id === hostId)) {
      allMembersData.unshift({
        id: hostId,
        displayName: hostName,
        username: hostUsername,
        avatar: hostAvatar,
      });
    }

    // ── Participant IDs: union of members array AND the preserved participants field ──
    // patchActivity preserves baseAct.participants on every optimistic update so it always
    // reflects the full attendee set even when members is sparse (list-cache shape).
    const memberIds = baseAct.members?.filter(m => m.status === 'MEMBER').map(m => m.userId) || [];
    const preservedIds = (Array.isArray(baseAct.participants) ? baseAct.participants : [])
      .map(p => String(typeof p === 'object' ? (p.id || p.userId || p.user?.id || '') : (p || '')))
      .filter(Boolean);
    const participantIds = Array.from(new Set([
      ...(hostId ? [hostId] : []),
      ...memberIds,
      ...preservedIds,
    ]));

    // ── Build _membersData from participantIds so it always reflects optimistic joins ──
    // The members array may be sparse (list-cache only has take:5). Build the display
    // list from participantIds so any user added optimistically via patchActivity appears
    // immediately, even if their server-side member row isn't loaded yet.
    const memberUserMap = new Map();
    allMembersData.forEach(u => { if (u?.id) memberUserMap.set(String(u.id), u); });

    const enrichedMembersData = participantIds.map(pid => {
      const pidStr = String(pid);
      const known = memberUserMap.get(pidStr);
      if (known) return known;
      // Emit a minimal placeholder for IDs we don't have rich user data for yet.
      // The count will be correct immediately; the name/avatar fills in on next refetch.
      return { id: pidStr, displayName: 'Participant', username: 'participant', avatar: null };
    });

    const goingIds = new Set(participantIds.map(String));
    const notGoingUsers = (Array.isArray(baseAct.notGoing) ? baseAct.notGoing : [])
      .map(m => m?.user)
      .filter(u => u?.id && !goingIds.has(String(u.id)));

    const startRaw = baseAct.startDate || baseAct.date || baseAct.createdAt;
    const startD = startRaw ? new Date(startRaw) : null;
    const endD = baseAct.endDate ? new Date(baseAct.endDate) : null;

    return {
      ...baseAct,
      date: startRaw || null,
      endDate: baseAct.endDate || null,
      dateFormatted: startD ? startD.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : null,
      dateLabel: startD ? startD.toLocaleDateString('en-US', { month: 'short', day: 'numeric' }) : null,
      time: startD ? startD.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' }) : null,
      endTime: endD ? endD.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' }) : null,
      hostId,
      hostName,
      hostUsername,
      hostAvatar,
      hostIsCampusRep,
      participants: participantIds,
      // The server is authoritative for the total: `members` in the detail
      // payload is only the first page of attendees, so counting the ids we
      // happen to hold would under-report a large activity.
      slotsFilled: typeof baseAct.memberCount === 'number'
        ? baseAct.memberCount
        : participantIds.length,
      memberCount: baseAct.memberCount,
      hasMoreMembers: Boolean(baseAct.hasMoreMembers),
      slotsNeeded: baseAct.maxMembers || 999,
      _membersData: enrichedMembersData,
      // "Not going" — absent from a server older than "I'm out", hence the
      // fallbacks to an empty list.
      _notGoingData: notGoingUsers,
      notGoingCount: typeof baseAct.notGoingCount === 'number' ? baseAct.notGoingCount : notGoingUsers.length,
      hasMoreNotGoing: Boolean(baseAct.hasMoreNotGoing),
    };
  }, [rawActivity, location.state, isAccessDenied]);

  // Attendees past the embedded first page load only when asked for.
  // Declared here rather than further down because useActivityAttendees below
  // and the attendeeList memo both read it -- when it lived below them the
  // component threw "Cannot access 'showAllAttendees' before initialization".
  const [showAllAttendees, setShowAllAttendees] = useState(false);

  const {
    attendees: fetchedAttendees,
    hasNextPage: hasMoreAttendees,
    isFetchingNextPage: isFetchingAttendees,
    fetchNextPage: fetchMoreAttendees,
  } = useActivityAttendees(cleanId, { enabled: showAllAttendees });

  // Embedded first page until the user expands, then the paginated list. Both
  // are host-first and share the server's ordering, so expanding does not
  // reshuffle what is already on screen.
  const attendeeList = useMemo(() => {
    const embedded = activity?._membersData || [];
    if (!showAllAttendees) return embedded;
    return mergeAttendees(embedded, fetchedAttendees, { hostLeads: true });
  }, [activity?._membersData, showAllAttendees, fetchedAttendees]);

  const canExpandAttendees =
    !showAllAttendees && Boolean(activity?.hasMoreMembers) && attendeeList.length < (activity?.slotsFilled || 0);

  // "Not going" pages in the same way, on its own request.
  const [showAllNotGoing, setShowAllNotGoing] = useState(false);
  const {
    people: fetchedNotGoing,
    hasNextPage: hasMoreNotGoingPages,
    isFetchingNextPage: isFetchingNotGoing,
    fetchNextPage: fetchMoreNotGoing,
  } = useNotGoingAttendees(cleanId, { enabled: showAllNotGoing });

  const notGoingList = useMemo(() => {
    const embedded = activity?._notGoingData || [];
    if (!showAllNotGoing) return embedded;
    const goingIds = new Set((activity?.participants || []).map(String));
    return mergeAttendees(embedded, fetchedNotGoing).filter(u => !goingIds.has(String(u.id)));
  }, [activity?._notGoingData, activity?.participants, showAllNotGoing, fetchedNotGoing]);

  const canExpandNotGoing =
    !showAllNotGoing && Boolean(activity?.hasMoreNotGoing) && notGoingList.length < (activity?.notGoingCount || 0);

  const [showOutConfirm, setShowOutConfirm] = useState(false);
  const { answer: sendRsvp, isPending: isRsvpPending } = useActivityRsvp(cleanId, {
    currentUser,
    // Declining an invitation to a private activity ends access to it: leave
    // the page rather than let it turn into "not found" underneath the user.
    onLostAccess: () => {
      showToast("You're out. Ask the host if you'd like to be invited again.", 'success');
      goBack('/crew');
    },
  });

  const endMutation = useGuardedMutation(useMutation({
    mutationFn: (actId) => activitiesApi.cancelCrewActivity(actId),
    onMutate: async (actId) => {
      await queryClient.cancelQueries({ queryKey: ['activity', actId] });
      const previousActivity = queryClient.getQueryData(['activity', actId]);
      if (previousActivity) {
        queryClient.setQueryData(['activity', actId], {
          ...previousActivity,
          status: 'CANCELLED',
        });
      }
      return { previousActivity };
    },
    onError: (err, actId, context) => {
      if (context?.previousActivity) {
        queryClient.setQueryData(['activity', actId], context.previousActivity);
      }
    },
    onSettled: (data, err, actId) => {
      queryClient.invalidateQueries({ queryKey: ['activities'] });
      if (actId) queryClient.invalidateQueries({ queryKey: ['activity', actId] });
    },
  }), 'action');

  const endCrewActivity = (actId) => endMutation.mutateAsync(actId);

  const { savedActivities, toggleSaveActivity } = useSavedActivitiesStore();
  const navigate = useNavigate();
  const containerRef = useRef(null);

  useAmbientTint(containerRef, {
    coverImage: activity?.coverImage,
    coverColor: activity?.coverColor,
    coverMode: activity?.coverMode || (activity?.coverColor ? 'color' : 'image'),
  });

  const [showShareModal, setShowShareModal] = useState(false);
  const [showEndConfirm, setShowEndConfirm] = useState(false);
  const [showInviteModal, setShowInviteModal] = useState(false);
  const isSaved = savedActivities?.includes(activity?.id);

  // The discussion is the heaviest module on the page (its own paginated fetch
  // plus a realtime subscription), and it sits below the fold. An observer
  // mounts it just before it scrolls into view; `rootMargin` gives it a head
  // start so it is ready by the time it is actually visible.
  // The attendee list exists twice — a desktop copy and a mobile copy, one of
  // which the stylesheet always hides — so every attendee row was built twice.
  // This gates each copy on the SAME 900px breakpoint the stylesheet switches
  // at (NOT the app-wide 768px `useIsMobile`, which would blank the list
  // between 769px and 900px). When the query can't be evaluated, both render,
  // exactly as before.
  const isNarrowLayout = useMediaQuery('(max-width: 900px)');
  const renderDesktopAttendees = isNarrowLayout !== true;
  const renderMobileAttendees = isNarrowLayout !== false;

  const discussionSlotRef = useRef(null);
  const [discussionVisible, setDiscussionVisible] = useState(false);
  useEffect(() => {
    if (discussionVisible) return;
    const node = discussionSlotRef.current;
    if (!node) return;
    if (typeof IntersectionObserver === 'undefined') {
      setDiscussionVisible(true);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some(e => e.isIntersecting)) setDiscussionVisible(true);
      },
      { rootMargin: '300px' },
    );
    observer.observe(node);
    return () => observer.disconnect();
  }, [discussionVisible, activity?.id]);

  // Time-based lifecycle. `onBoundary` revalidates against the server at the
  // crossing, because the stored status (ENDED, CANCELLED) is the server's to
  // decide even though the *timing* is derived locally.
  const lifecycle = useActivityLifecycle(activity, {
    onBoundary: () => {
      if (!cleanId) return;
      queryClient.invalidateQueries({ queryKey: ['activity', cleanId] });
    },
  });




  if (isAccessDenied) {
    const denied = ACCESS_DENIED_COPY[accessDeniedCode] || ACCESS_DENIED_COPY.DEFAULT;
    return (
      <main style={{ gridColumn: '2 / -1', width: '100%', maxWidth: 'none', margin: 0, padding: 0 }}>
        <NotFoundState
          type="activity"
          title={denied.title}
          message={accessDeniedMessage || denied.message}
          icon={<LockIcon />}
          onAction={() => goBack('/home')}
          coverPage={true}
        />
      </main>
    );
  }

  // Offline with no copy of this activity on the device (not the one handed
  // over by the page it was opened from, not a list card): the query is paused,
  // which is neither loading nor an answer, so it would otherwise fall through
  // to "not found" below.
  if (!activity && !online) {
    return (
      <main style={{ gridColumn: '2 / -1', width: '100%', maxWidth: 'none', margin: 0, padding: 0 }}>
        <OfflineScreen message="Connect to the internet to see this activity." onBack={() => goBack('/crew')} />
      </main>
    );
  }

  if (isActivityLoading && !activity) {
    return <ActivityDetailSkeleton />;
  }

  // The request never reached the server: not the same as the activity not
  // existing.
  if (!activity && isActivityError && isNetworkLevelFailure(activityError)) {
    return (
      <main style={{ gridColumn: '2 / -1', width: '100%', maxWidth: 'none', margin: 0, padding: 0 }}>
        <ErrorState onRetry={refetchActivity} />
      </main>
    );
  }

  if (!activity) {
    return (
      <main style={{ gridColumn: '2 / -1', width: '100%', maxWidth: 'none', margin: 0, padding: 0 }}>
        <NotFoundState
          type="activity"
          onAction={() => goBack('/home')}
          coverPage={true}
        />
      </main>
    );
  }

  const {
    title, description,
    location: actLocation, isOnline,
    slotsNeeded, slotsFilled,
    hostName, hostAvatar, hostIsCampusRep,
  } = activity;

  // The answer is read EXCLUSIVELY from rawActivity — the server's record,
  // patched optimistically by useActivityRsvp. Never from the location.state
  // snapshot, which would flicker the old answer back after a change.
  const rsvp = rsvpFromActivity(rawActivity);
  const isJoined = rsvp === 'in';
  // memberCount is patched along with the answer, so it is already current.
  const spotsLeft = slotsNeeded - slotsFilled;
  const isFull = spotsLeft <= 0;
  const isHost = !!(currentUser?.id && (activity.hostId === currentUser.id || activity.creatorId === currentUser.id));
  // Start/end are derived by useActivityLifecycle (declared above the early
  // returns, since hooks cannot live down here). It re-renders this page at the
  // exact boundary, so an open page flips to "Already started!" on its own.
  const { isCancelled, hasStarted, hasEnded } = lifecycle;
  // Anyone who can see the activity can read its discussion; posting is for the
  // host and members, and stops once the activity is over. An accepted invitee
  // is a member (accepting joins them, so the server reports isJoined for them).
  const canPostDiscussion = (isHost || isJoined) && !isCancelled && !hasEnded;
  const discussionClosedNote = isCancelled
    ? 'This activity was cancelled.'
    : hasEnded
      ? 'This activity has ended.'
      : 'Join this activity to take part in the discussion.';

  const handleRsvp = (choice) => {
    if (isHost || isRsvpPending) return;
    // Saying no to a private activity's invitation costs the page: ask first.
    if (choice === 'out' && rawActivity?.notGoingRemovesAccess) {
      setShowOutConfirm(true);
      return;
    }
    sendRsvp(choice);
  };

  const openProfile = (person) => navigate(`/profile/${person.username}`);
  const attendeeGroupProps = {
    hostId: activity.hostId,
    going: attendeeList,
    goingTotal: activity.slotsFilled || activity.participants?.length || 0,
    goingMore: (
      <AttendeesMore
        canExpand={canExpandAttendees}
        total={activity.slotsFilled}
        shown={attendeeList.length}
        onExpand={() => setShowAllAttendees(true)}
        hasNextPage={showAllAttendees && hasMoreAttendees}
        isFetching={isFetchingAttendees}
        onLoadMore={fetchMoreAttendees}
      />
    ),
    notGoing: notGoingList,
    notGoingTotal: Math.max(activity.notGoingCount || 0, notGoingList.length),
    notGoingMore: (canExpandNotGoing || (showAllNotGoing && (hasMoreNotGoingPages || isFetchingNotGoing))) ? (
      <AttendeesMore
        canExpand={canExpandNotGoing}
        total={activity.notGoingCount}
        shown={notGoingList.length}
        onExpand={() => setShowAllNotGoing(true)}
        hasNextPage={showAllNotGoing && hasMoreNotGoingPages}
        isFetching={isFetchingNotGoing}
        onLoadMore={fetchMoreNotGoing}
      />
    ) : null,
    onOpen: openProfile,
  };

  const handleEndActivity = () => {
    setShowEndConfirm(true);
  };

  const confirmEndActivity = async () => {
    setShowEndConfirm(false);
    await endCrewActivity(activity.id);
    goBack('/crew');
  };

  const handleSave = () => {
    // The store refuses it offline (one toast, nothing flipped).
    toggleSaveActivity(activity.id);
  };

  const handleSendInvites = async (userIds) => {
    // Refused with the reason; the sheet stays open with its selection.
    if (blockIfOffline('action')) throw new OfflineError('action');
    try {
      const { results = [] } = (await activitiesApi.inviteFriends(activity.id, userIds)) || {};
      queryClient.invalidateQueries({ queryKey: ['activity-invitation-statuses', activity.id] });
      const skipped = results.filter((r) => r.status !== 'INVITED');
      const sent = results.length - skipped.length;
      if (skipped.length === 0) showToast('Invitations sent successfully!', 'success');
      else if (sent === 0) showToast(skipped[0].message || "Couldn't send the invitation", 'error');
      else showToast(`${sent} invite${sent === 1 ? '' : 's'} sent, ${skipped.length} skipped`, 'success');
    } catch (err) {
      console.error('Failed to invite friends', err);
      showToast(err?.response?.data?.message || err?.message || 'Failed to send invitations', 'error');
      throw err;
    }
  };

  const coverColor = activity?.coverColor || null;
  const coverImgUrl = activity?.coverImage ? getMediaUrl(activity.coverImage) : getDefaultCover(title || cleanId);


  return (
    <div ref={containerRef} data-theme="dark" className={styles.root}>
        {/* Ambient Blurred Background */}
        <div className={styles.ambientBg}>
          {coverColor ? (
            <div className={styles.ambientImg} style={{ background: coverColor }} />
          ) : (
            <img 
              src={coverImgUrl} 
              alt="" 
              className={styles.ambientImg} 
              onError={(e) => {
                e.target.onerror = null;
                e.target.src = DEFAULT_ACTIVITY_COVERS[0];
              }}
            />
          )}
        </div>

        <div className={styles.glass}>
        {/* Top Bar */}
        <div className={styles.topBar}>
          <div className={styles.headerLeft}>
            <button className={styles.backBtn} onClick={() => goBack('/crew')} aria-label="Go back">
              <ChevronLeft size={20} style={{ flexShrink: 0 }} />
            </button>
          </div>

          <div className={styles.rightActions}>
            <button className={styles.actionBtn} onClick={() => setShowShareModal(true)} aria-label="Share Activity">
              <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                <circle cx="18" cy="5" r="3"></circle><circle cx="6" cy="12" r="3"></circle><circle cx="18" cy="19" r="3"></circle><line x1="8.59" y1="13.51" x2="15.42" y2="17.49"></line><line x1="15.41" y1="6.51" x2="8.59" y2="10.49"></line>
              </svg>
            </button>
            <button className={`${styles.actionBtn} ${isSaved ? styles.saved : ''}`} aria-label={isSaved ? "Unsave" : "Save"} onClick={handleSave}>
              <Bookmark size={18} strokeWidth={2} fill={isSaved ? 'currentColor' : 'none'} />
            </button>
            {isHost && !hasStarted && !isCancelled && !hasEnded && (
              <>
                <button
                  className={styles.actionBtn}
                  onClick={() => setShowInviteModal(true)}
                  aria-label="Invite Friends"
                  title="Invite Friends"
                >
                  <UserPlus size={18} strokeWidth={2} />
                </button>
                <button
                  className={styles.actionBtn}
                  onClick={handleEndActivity}
                  aria-label="Cancel Activity"
                  title="Cancel Activity"
                >
                  <CircleXIcon size={18} strokeWidth={2} />
                </button>
              </>
            )}
          </div>
        </div>

        {/* Scroll Area */}
        <div className={styles.scrollArea}>
          {/* Content */}
          <div className={styles.contentRow}>
            {/* Left: Image & Info */}
            <div className={styles.imgCol}>
              <h1 className={styles.mainTitle}>{title?.length > 30 ? title.slice(0, 30) + '...' : title}</h1>
              <div className={styles.imgSquare}>
                {coverColor ? (
                  <div
                    className={styles.coverImg}
                    style={{ background: coverColor }}
                    role="img"
                    aria-label={title || 'Activity'}
                  />
                ) : (
                  <img 
                    src={coverImgUrl} 
                    alt={title || 'Activity'} 
                    className={styles.coverImg} 
                    onError={(e) => {
                      e.target.onerror = null;
                      e.target.src = DEFAULT_ACTIVITY_COVERS[0];
                    }}
                  />
                )}
              </div>

              {renderDesktopAttendees && (
              <div className={`${styles.attendeesSection} ${styles.desktopOnlyAttendees}`}>
                <h3 className={styles.attendeesTitle}>Attendees</h3>
                <AttendeeGroups {...attendeeGroupProps} />
              </div>
              )}
            </div>

            {/* Right: Details */}
            <div className={styles.detailsCol}>
              <div className={styles.leftInfoBlock} style={{ marginTop: 0, marginBottom: '2rem' }}>
                <div className={styles.calendarBox}>
                  <CalendarIcon
                    date={activity?.startDate || activity?.date || activity?.createdAt}
                    dateLabel={activity?.dateLabel}
                    variant="glass"
                    style={{ width: '32px', height: '32px', borderRadius: '6px', boxShadow: 'none' }}
                    className={styles.noRings}
                  />
                  <div className={styles.timeText}>
                    {formatDateTime(activity)}
                  </div>
                </div>

                <div className={styles.locationBox}>
                  <div className={styles.locIconWrap}>
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className={styles.locIcon}>
                      <path d="M21 10c0 7-9 13-9 13s-9-6-9-13a9 9 0 0 1 18 0z" />
                      <circle cx="12" cy="10" r="3" />
                    </svg>
                  </div>
                  <span className={styles.locText}>{actLocation}{isOnline ? ' (Online)' : ''}</span>
                </div>
              </div>

              <div className={styles.hostRow}>
                <div 
                  className={styles.hostLink}
                  onClick={(e) => { e.stopPropagation(); navigate(`/profile/${activity.hostUsername}`); }}
                >
                  <Avatar
                    src={hostAvatar}
                    name={hostName}
                    size="44px"
                  />
                  <div className={styles.hostMeta}>
                    <span className={styles.hostedBy}>Hosted by</span>
                    <div className={styles.hostNameRow}>
                      <span className={styles.hostName}>{hostName}</span>
                      <CollegeRepresentativeBadge 
                        isCampusRep={hostIsCampusRep} 
                        collegeName={activity.hostCollege?.name || activity.hostCollege || activity.collegeName || activity.college?.name} 
                        user={activity.creator} 
                        size="md" 
                      />
                    </div>
                  </div>
                </div>
              </div>

              {description && description.trim() && (
                <p className={styles.description}>{description}</p>
              )}

              {/* Mobile Attendees Section */}
              {renderMobileAttendees && (
              <div className={`${styles.attendeesSection} ${styles.mobileOnlyAttendees}`}>
                <h3 className={styles.attendeesTitle}>Attendees</h3>
                <AttendeeGroups {...attendeeGroupProps} />
              </div>
              )}

              {/* Discussion — mounted only once it is near the viewport. */}
              <div ref={discussionSlotRef}>
                {discussionVisible && (
                  <Suspense fallback={<div className={styles.discussionPlaceholder} aria-hidden="true" />}>
                    <ActivityDiscussion
                      variant="inline"
                      activityId={activity.id}
                      canPost={canPostDiscussion}
                      closedNote={discussionClosedNote}
                    />
                  </Suspense>
                )}
              </div>
            </div>
          </div>
        </div>



        {/* Sticky Action Bar */}
        {typeof document !== 'undefined' && createPortal(
          <div className={styles.stickyJoinWrap}>
            {isCancelled ? (
              <button className={`${styles.joinBtn} ${styles.endedBtn}`} disabled style={{ background: 'rgba(239, 68, 68, 0.15)', color: '#ef4444', border: '1px solid rgba(239, 68, 68, 0.4)', flex: 1 }}>
                Cancelled
              </button>
            ) : hasEnded ? (
              <button className={`${styles.joinBtn} ${styles.endedBtn}`} disabled style={{ flex: 1 }}>
                Ended
              </button>
            ) : hasStarted ? (
              <button className={`${styles.joinBtn} ${styles.startedBtn}`} disabled>
                Already started!
              </button>
            ) : isHost ? (
              <button
                type="button"
                className={styles.joinBtn}
                onClick={() => setShowInviteModal(true)}
                style={{
                  background: 'linear-gradient(135deg, #6366f1 0%, #4f46e5 100%)',
                  color: '#fff',
                  border: 'none',
                  flexDirection: 'row',
                  gap: '0.5rem',
                }}
              >
                <UserPlus size={18} />
                <span>Invite Friends</span>
              </button>
            ) : !isJoined && rsvp !== 'out' && activity?.canJoin === false && activity?.joinRestrictionCode === 'COLLEGE_RESTRICTED' ? (
              <button className={`${styles.joinBtn} ${styles.endedBtn}`} disabled style={{ background: 'rgba(239, 68, 68, 0.12)', color: '#f87171', border: '1px solid rgba(239, 68, 68, 0.3)' }} title={activity.joinRestrictionReason}>
                Restricted to College
              </button>
            ) : !isJoined && rsvp !== 'out' && activity?.canJoin === false && activity?.joinRestrictionCode === 'PRIVATE' ? (
              <button className={`${styles.joinBtn} ${styles.endedBtn}`} disabled style={{ background: 'rgba(107, 114, 128, 0.12)', color: '#9ca3af', border: '1px solid rgba(107, 114, 128, 0.3)' }} title={activity.joinRestrictionReason}>
                Invitation Only
              </button>
            ) : (
              <RsvpButtons
                value={rsvp}
                onChange={handleRsvp}
                busy={isRsvpPending}
                // Going back in runs the join rules again: a full or closed
                // activity offers only "I'm out".
                joinDisabled={!isJoined && (isFull || activity?.canJoin === false)}
                joinLabel={!isJoined && isFull ? 'Activity Full' : "I'm in"}
              />
            )}
          </div>,
          document.body
        )}

        {/* Modals */}
        <ShareActivityModal isOpen={showShareModal} onClose={() => setShowShareModal(false)} activity={activity} />
        {showInviteModal && (
          <InviteFriendsModal
            activityId={activity.id}
            onSendInvites={handleSendInvites}
            onClose={() => setShowInviteModal(false)}
          />
        )}
        <ConfirmModal
          title="Not going?"
          desc="You can see this activity because you were invited. Once you're out, you won't be able to open it again unless the host invites you again."
          visible={showOutConfirm}
          onCancel={() => setShowOutConfirm(false)}
          onConfirm={() => { setShowOutConfirm(false); sendRsvp('out'); }}
          confirmText="I'm out"
          cancelText="Keep it"
          isDestructive={true}
        />
        <ConfirmModal 
          title="Cancel Activity" 
          desc="This will cancel the activity and notify all participants." 
          visible={showEndConfirm} 
          onCancel={() => setShowEndConfirm(false)} 
          onConfirm={confirmEndActivity} 
          confirmText="Yes" 
          cancelText="No" 
          isDestructive={true} 
        />
      </div>
    </div>
  );
}
