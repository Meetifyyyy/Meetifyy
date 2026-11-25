import { useState, useRef, useEffect, useMemo } from 'react';
import { useNavigate, Link } from 'react-router-dom';
import { useAuth } from '@shared/context/AuthContext';

import Avatar from '@shared/components/avatar/Avatar';
import ConfirmModal from '@shared/components/modals/ConfirmModal';
import styles from './ChatDetailsPanel.module.css';
import { useAcademicSummary } from '@shared/academics/useAcademicSummary';
import { Pin, Trash2, User, Search, Ban, UserPlus, UserCheck, UserX, Shield, Flag, ChevronLeft, MoreVertical } from '@shared/components/icons';
import Menu, { MenuItem, useMenu } from '@shared/components/ui/Menu';
import InviteModal from '../modals/InviteModal';
import ReportModal from '@shared/components/modals/ReportModal/LazyReportModal';
import { showToast } from '@shared/utils/toast';

import ChatGalleryPage from './ChatGalleryPage';
import { GalleryPreview } from './galleryShared';
import GroupChangeOwnerPage from './GroupChangeOwnerPage';
import GroupEditPage from './GroupEditPage';
import GroupSettingsPage from './GroupSettingsPage';
import GroupJoinRequestsPage from './GroupJoinRequestsPage';
import { useSlidePage } from '../../hooks/useSlidePage';
import { useUsersMap } from '@shared/hooks/useUsersMap';
import { useGroupActions } from '@shared/hooks/useGroupActions';
import { useMessageActions } from '@shared/hooks/useMessageActions';
import { normalizeEditPermission, normalizeWhoCanJoin, EDIT_PERMISSION, WHO_CAN_JOIN } from '../../utils/groupSettings';
import { processAndUploadImage } from '@shared/utils/mediaPipeline';
import {
  MAX_COVERED_IMAGE_SIZE_BYTES,
  COVERED_IMAGE_SIZE_ERROR_MESSAGE,
} from '@shared/constants/mediaLimits';
import { commitDraftImage } from '@shared/utils/draftImageCache';
import { sortGroupMembers } from '@shared/utils/memberSort';
import { useQuery } from '@tanstack/react-query';
import { groupApi } from '@shared/api/apiClient';
import { GLASS_CIRCLE } from '@shared/components/ui/GlassPill';

export default function ChatDetailsPanel({
  conversation, onBack, onBlockUser, onClearChat, onSearch, initialPage = null,
}) {
  const navigate = useNavigate();
  const { currentUser } = useAuth();
  const users = useUsersMap();
  const {
    leaveGroup, updateGroupInfo, updateGroupEditPermission, updateGroupSettings,
    removeGroupMember, changeGroupOwner, promoteToAdmin, demoteFromAdmin, endGroup,
    acceptGroupJoinRequest, declineGroupJoinRequest, togglePinConversation,
    resetInviteLinks,
  } = useGroupActions();
  const { toggleMuteConversation } = useMessageActions();

  // General States
  const [showConfirm, setShowConfirm] = useState(false);
  const [confirmType, setConfirmType] = useState(''); // 'leaveGroup' | 'removeMember' | 'changeOwner' | 'endGroup'
  const [targetUserId, setTargetUserId] = useState(null);
  
  // Modal States
  const [showInviteModal, setShowInviteModal] = useState(false);
  const [reportUserTarget, setReportUserTarget] = useState(null);
  
  // Header menu — owns its own dismissal, see `Menu`.
  const menu = useMenu();

  // Member Menu States
  const [activeMemberMenu, setActiveMemberMenu] = useState(null);
  const memberMenuRef = useRef(null);

  // Both menus are <Menu>s now and own their own dismissal, so the shared
  // outside-click listener this component used to run is gone entirely.

  // Group Settings Edit States
  const [editName, setEditName] = useState(conversation.name || '');
  const [editDesc, setEditDesc] = useState(conversation.description || '');
  const [editAvatar, setEditAvatar] = useState(conversation.avatar || '');
  const fileInputRef = useRef(null);

  // Settings page states
  // Settings and the gallery are pages of their own (?page=…): they slide in
  // and out like any page, and Back steps out of them one at a time.
  const [showSettingsPage, openSettingsPage, closeSettingsPage] = useSlidePage('page', 'settings');
  const [showEditGroupPage, setShowEditGroupPage] = useState(false);
  const [showGalleryPage, openGalleryPage, closeGalleryPage] = useSlidePage('page', 'gallery');
  const [showChangeOwnerPage, setShowChangeOwnerPage] = useState(false);
  // Opened on the Join requests page by an admin's push for a request, or
  // the Review on a request line in the timeline.
  const [showRequestsPage, setShowRequestsPage] = useState(initialPage === 'requests');
  const shownConversationRef = useRef(conversation.id);
  const [showImageSearch, setShowImageSearch] = useState(false);

  useEffect(() => {
    setEditName(conversation.name || '');
    setEditDesc(conversation.description || '');
    setEditAvatar(conversation.avatar || conversation.avatarKey || '');
  }, [conversation.id, conversation.name, conversation.description, conversation.avatar, conversation.avatarKey]);

  // Another conversation: back to its details' front page. Only on a change:
  // on mount the pages already start closed (or on the page asked for), and
  // running this then (twice, in development) closed the page asked for.
  useEffect(() => {
    if (shownConversationRef.current === conversation.id) return;
    shownConversationRef.current = conversation.id;
    setShowEditGroupPage(false);
    setShowChangeOwnerPage(false);
    setShowRequestsPage(false);
  }, [conversation.id]);

  // Hooks must run on every render, so this sits ABOVE the early return below.
  // It reads the DM partner's academic fields straight off the conversation
  // rather than from the `targetUser` memo, which is computed further down.
  const targetAcademicSummary = useAcademicSummary(
    conversation && conversation.type !== 'GROUP' && conversation.type !== 'group'
      ? conversation
      : null,
  );

  // `conversation` is required, and this component must not try to defend
  // against its absence with an early return: five hooks are declared below
  // this point, so returning here changed the hook count between renders — the
  // exact thing that corrupts hook state.
  //
  // The guard that used to sit here was dead twice over. ChatAreaLayout already
  // returns an empty state when there is no conversation before it ever renders
  // this panel, and the useState calls near the top of this component read
  // `conversation.name`, so a null value would have thrown long before reaching
  // this line.

  // Determine chat type
  const isGroup = conversation.type === 'GROUP' || !!conversation.isGroup;
  const isOneOnOne = !isGroup;

  // Activity group chats have been removed.

  const { data: groupDetails } = useQuery({
    queryKey: ['groupDetails', conversation?.id || conversation?.publicId],
    queryFn: async () => {
      const idToFetch = conversation.id || conversation.publicId;
      if (!idToFetch) return null;
      return await groupApi.getDetails(idToFetch);
    },
    // Not for a group the viewer has left or been removed from: the server
    // refuses it, and its old copy was dropped on purpose (groupMembership.js).
    enabled: Boolean(isGroup && (conversation?.id || conversation?.publicId) && conversation?.isMember !== false),
    staleTime: 1000 * 60 * 5, // 5 mins
  });

  const memberMap = useMemo(() => {
    if (!groupDetails?.memberDetails) return {};
    return groupDetails.memberDetails.reduce((acc, m) => {
      acc[m.userId] = m;
      return acc;
    }, {});
  }, [groupDetails]);

  // Derived Values

  const myRole = isGroup
    ? (memberMap[currentUser?.id]?.role || (conversation.ownerId === currentUser?.id || conversation.hostId === currentUser?.id ? 'OWNER' : ((conversation.admins || []).includes(currentUser?.id) ? 'ADMIN' : (conversation.isMember !== false ? 'MEMBER' : null))))
    : null;
  const isOwner = isGroup
    ? (myRole === 'OWNER' || conversation.ownerId === currentUser?.id || conversation.hostId === currentUser?.id)
    : (conversation.hostId === currentUser?.id);
  const isAdmin = isGroup
    ? (isOwner || myRole === 'ADMIN' || (conversation.admins || []).includes(currentUser?.id))
    : isOwner;
  const isMember = isGroup ? (conversation.isMember !== false && Boolean(memberMap[currentUser?.id] || conversation.isMember || isOwner || isAdmin)) : true;
  const isClosed = conversation.status === 'Closed';
  // As the server last sent them; a change patches both caches (useGroupActions).
  const whoCanJoin = normalizeWhoCanJoin(groupDetails?.whoCanJoin ?? conversation.whoCanJoin);
  const editPermission = normalizeEditPermission(groupDetails?.editGroupPermission ?? conversation.editGroupPermission);
  const canEditGroupInfo = isAdmin || editPermission === EDIT_PERMISSION.EVERYONE;
  const isMuted = Boolean(conversation.muted ?? conversation.isMuted);
  const pendingRequests = groupDetails?.pendingRequests ?? conversation.pendingRequests ?? [];
  const sortedParticipants = useMemo(() => {
    const rawParticipants = isGroup ? (groupDetails?.memberDetails || []) : (conversation.members || conversation.participants || []);
    return sortGroupMembers(rawParticipants, {
      ownerId: isGroup ? groupDetails?.ownerId : conversation.ownerId,
      hostId: conversation.hostId || null,
      admins: isGroup ? groupDetails?.admins : conversation.admins,
      users
    });
  }, [isGroup, groupDetails?.memberDetails, groupDetails?.ownerId, groupDetails?.admins, conversation.members, conversation.participants, conversation.ownerId, conversation.hostId, conversation.admins, users]);
  const memberIds = sortedParticipants.map(p => p?.userId || p?.id || (typeof p === 'string' ? p : ''));
  /**
   * A member as the group's own details describe them (name, handle, photo,
   * role), with the app's users map only filling gaps. Rows used to come from
   * that map alone, and anyone it did not hold (people the app had not loaded
   * elsewhere, the viewer included) was skipped: "Members (3)" over one row.
   */
  const memberOf = (uid) => {
    const detail = sortedParticipants.find((p) => String(p?.userId || p?.id) === String(uid)) || {};
    const known = Object.values(users).find((u) => String(u.id) === String(uid)) || {};
    return {
      id: uid,
      role: detail.role || null,
      username: detail.username || known.username || '',
      displayName: detail.displayName || known.displayName || known.name || detail.username || known.username || 'Member',
      avatar: detail.avatar ?? known.avatar ?? null,
      profileAvailable: detail.profileAvailable !== false && !detail.isDeleted,
    };
  };

  // Formatted date for group creation
  const createdAt = groupDetails?.createdAt || conversation.createdAt;
  const formattedDate = createdAt 
    ? new Date(createdAt).toLocaleDateString(undefined, { year: 'numeric', month: 'long', day: 'numeric' })
    : null;

  // Handlers
  const handleAvatarClick = () => {
    if (canEditGroupInfo) {
      setShowImageSearch(true);
    }
  };



  const [isUploadingAvatar, setIsUploadingAvatar] = useState(false);

  const handleFileChange = (e) => {
    const file = e.target.files?.[0];
    if (file) {
      if (file.size > MAX_COVERED_IMAGE_SIZE_BYTES) {
        showToast(COVERED_IMAGE_SIZE_ERROR_MESSAGE, 'error');
        e.target.value = '';
        return;
      }
      const originalAvatar = conversation.avatarKey || conversation.avatar || '';
      const tempUrl = URL.createObjectURL(file);
      setEditAvatar(tempUrl);
      
      // Optimistically update the cache without waiting
      updateGroupInfo(conversation.id, undefined, tempUrl, undefined, originalAvatar);

      // Perform heavy compression and upload in the background
      (async () => {
        try {
          const { publicUrl } = await processAndUploadImage(file, 'avatars', { maxWidthOrHeight: 512 });
          setEditAvatar(publicUrl);
          await updateGroupInfo(conversation.id, undefined, publicUrl, undefined, originalAvatar);
        } catch {
          showToast('Failed to upload avatar');
          setEditAvatar(originalAvatar);
          updateGroupInfo(conversation.id, undefined, originalAvatar, undefined);
        }
      })();
    }
    e.target.value = '';
  };

  const handleRemoveMember = (userId) => {
    setTargetUserId(userId);
    setConfirmType('removeMember');
    setShowConfirm(true);
  };

  const handleLeaveGroup = () => {
    setConfirmType('leaveGroup');
    setShowConfirm(true);
  };

  const handleEndGroup = () => {
    setConfirmType('endGroup');
    setShowConfirm(true);
  };

  const handleConfirmAction = async () => {
    setShowConfirm(false);
    if (confirmType === 'leaveGroup') {
      await leaveGroup(conversation.id);
      onBack();
    } else if (confirmType === 'endGroup') {
      await endGroup(conversation.id);
    } else if (confirmType === 'removeMember' && targetUserId) {
      await removeGroupMember(conversation.id, targetUserId);
      setTargetUserId(null);
    } else if (confirmType === 'changeOwner' && targetUserId) {
      await changeGroupOwner(conversation.id, targetUserId);
      setTargetUserId(null);
      setShowChangeOwnerPage(false);
      showToast('Ownership transferred', 'success');
    }
  };

  // Find target user for one-on-one
  const targetUser = useMemo(() => {
    if (!isOneOnOne) return null;
    if (conversation.targetUser) return conversation.targetUser;
    const found = Object.values(users).find(u => 
      (conversation.username && u.username === conversation.username) || 
      (conversation.userId && u.id === conversation.userId) ||
      u.id === conversation.id
    );
    if (found) return found;
    return {
      id: conversation.id,
      name: conversation.name || 'User',
      displayName: conversation.name || 'User',
      username: conversation.name ? conversation.name.toLowerCase().replace(/\s+/g, '') : 'user',
      avatar: conversation.avatar || '',
      bio: conversation.bio || null,
      course: conversation.course || null,
      branch: conversation.branch || null,
      passingYear: Number.isInteger(conversation.passingYear ?? conversation.currentYear)
        ? (conversation.passingYear ?? conversation.currentYear)
        : null,
      university: conversation.university || conversation.college || null
    };
  }, [isOneOnOne, conversation, users]);

  if (showRequestsPage) {
    return (
      <GroupJoinRequestsPage
        pendingRequests={pendingRequests}
        onAccept={(reqUserId) => acceptGroupJoinRequest(conversation.id, reqUserId)}
        onDecline={(reqUserId) => declineGroupJoinRequest(conversation.id, reqUserId)}
        onBack={() => setShowRequestsPage(false)}
      />
    );
  }

  if (showGalleryPage) {
    return (
      <ChatGalleryPage
        conversationId={conversation.id}
        onBack={closeGalleryPage}
      />
    );
  }

  if (showChangeOwnerPage) {
    return (
      <GroupChangeOwnerPage
        members={sortedParticipants}
        ownerId={groupDetails?.ownerId || conversation.ownerId}
        onBack={() => setShowChangeOwnerPage(false)}
        onInvite={!isClosed && isMember ? () => { setShowChangeOwnerPage(false); closeSettingsPage(); setShowInviteModal(true); } : undefined}
        targetUserId={targetUserId}
        showConfirm={showConfirm && confirmType === 'changeOwner'}
        onChoose={(uid) => {
          setTargetUserId(uid);
          setConfirmType('changeOwner');
          setShowConfirm(true);
        }}
        onCancelConfirm={() => setShowConfirm(false)}
        onConfirmAction={handleConfirmAction}
      />
    );
  }

  if (showEditGroupPage) {
    return (
      <GroupEditPage
        conversation={conversation}
        editName={editName}
        setEditName={setEditName}
        editDesc={editDesc}
        setEditDesc={setEditDesc}
        editAvatar={editAvatar}
        setEditAvatar={setEditAvatar}
        isUploadingAvatar={isUploadingAvatar}
        isAdmin={isAdmin}
        canEditGroupInfo={canEditGroupInfo}
        isGroup={isGroup}
        fileInputRef={fileInputRef}
        showImageSearch={showImageSearch}
        setShowImageSearch={setShowImageSearch}
        onBack={() => {
          setEditName(conversation.name || '');
          setEditDesc(conversation.description || '');
          setEditAvatar(conversation.avatar || '');
          setShowEditGroupPage(false);
        }}
        onSave={async () => {
          const trimmedName = editName.trim();
          if (!trimmedName) return;

          const nameChanged = trimmedName !== conversation.name;
          const descChanged = editDesc.trim() !== (conversation.description || '');
          const originalAvatar = conversation.avatar || conversation.avatarKey || '';
          
          const isBlob = typeof editAvatar === 'string' && editAvatar.startsWith('blob:');
          const avatarChanged = editAvatar && (isBlob || editAvatar !== originalAvatar);

          if (!nameChanged && !descChanged && !avatarChanged) {
            setShowEditGroupPage(false);
            return;
          }

          setIsUploadingAvatar(true);
          let finalAvatarUrl = isBlob ? undefined : (editAvatar || undefined);

          try {
            if (isBlob) {
              const uploadedUrl = await commitDraftImage(editAvatar, 'avatars');
              if (uploadedUrl) {
                finalAvatarUrl = uploadedUrl;
              }
            }

            await updateGroupInfo(
              conversation.id,
              nameChanged ? trimmedName : undefined,
              finalAvatarUrl,
              descChanged ? editDesc.trim() : undefined
            );
            const changes = [];
            if (nameChanged) changes.push('group name');
            if (avatarChanged) changes.push('avatar');
            if (descChanged) changes.push('description');

            if (changes.length > 0) {
              showToast('Group updated', 'success');
            }
          } catch (err) {
            showToast("Couldn't update group", 'error');
          } finally {
            setIsUploadingAvatar(false);
            setShowEditGroupPage(false);
          }
        }}
        handleAvatarClick={handleAvatarClick}
        handleFileChange={handleFileChange}
      />
    );
  }

  if (showSettingsPage) {
    return (
      <GroupSettingsPage
        isAdmin={isAdmin}
        isOwner={isOwner}
        isMember={isMember}
        isClosed={isClosed}
        canEditGroupInfo={canEditGroupInfo}
        whoCanJoin={whoCanJoin}
        editPermission={editPermission}
        isMuted={isMuted}
        onToggleMute={() => toggleMuteConversation(conversation.id, isMuted)}
        onChangeWhoCanJoin={(value) => updateGroupSettings(conversation.id, { whoCanJoin: value })}
        onChangeEditPermission={(value) => updateGroupEditPermission(conversation.id, value)}
        onResetInviteLinks={() => resetInviteLinks(conversation.id)}
        onBack={closeSettingsPage}
        onGoToEdit={() => setShowEditGroupPage(true)}
        onGoToChangeOwner={() => setShowChangeOwnerPage(true)}
      />
    );
  }

  return (
    <div className={styles.container}>
      {/* Header */}
      <div className={styles.header}>
        <button className={`${styles.backBtn} ${GLASS_CIRCLE}`} data-glass="" onClick={onBack} title="Back to Chat">
          <ChevronLeft size={20} />
        </button>
        <h2 className={styles.headerTitle}>
          {isOneOnOne ? 'Chat details' : 'Group info'}
        </h2>
        <div className={styles.headerRight}>
          {!isOneOnOne && (
            <div className={styles.menuContainer}>
              <button
                type="button"
                {...menu.triggerProps}
                className={`${styles.moreBtn} ${GLASS_CIRCLE}`}
                data-glass=""
                title="Options"
                aria-label="Group options"
              >
                <MoreVertical size={20} />
              </button>
              <Menu {...menu.menuProps} size="md" ariaLabel="Group options">
                <MenuItem
                  icon={Pin}
                  onSelect={() => togglePinConversation?.(conversation.id)}
                  onClose={menu.close}
                >
                  {conversation?.pinned || conversation?.isPinned ? 'Unpin group' : 'Pin group'}
                </MenuItem>
                <MenuItem
                  icon={Trash2}
                  tone="danger"
                  onSelect={() => { onClearChat?.(); onBack(); }}
                  onClose={menu.close}
                >
                  Clear chat
                </MenuItem>
              </Menu>
            </div>
          )}
          {isOneOnOne && <div style={{ width: '40px' }} />}
        </div>
      </div>

      <div className={styles.scrollBody} key="details-scroll">
        <div className={styles.avatarSection}>
          <div style={{ position: 'relative', display: 'inline-block' }}>
            <Avatar
              src={isGroup ? (groupDetails?.avatar || groupDetails?.avatarKey || conversation.avatarKey || conversation.avatar || null) : (conversation.avatar || targetUser?.avatar || conversation.otherUser?.avatar || conversation.targetUser?.avatar)}
              name={conversation.name || targetUser?.displayName}
              size="120px"
              isGroup={isGroup}
              onClick={!isClosed && isMember ? handleAvatarClick : undefined}
              disableHover={isClosed || !isMember}
              className={`${isGroup && canEditGroupInfo && !isClosed && isMember ? styles.avatarWrapperClickable : ''}`}
            >
              {isGroup && canEditGroupInfo && !isClosed && isMember && (
                <div className={styles.avatarOverlay}>Change photo</div>
              )}
            </Avatar>
          </div>
          
          <h1 className={styles.primaryName}>
            {isOneOnOne && targetUser ? (targetUser.displayName || targetUser.name || conversation.name) : conversation.name}
            {isClosed && <span style={{ marginLeft: '10px', fontSize: '0.85rem', backgroundColor: '#ef4444', color: 'white', padding: '2px 8px', borderRadius: '12px', verticalAlign: 'middle', fontWeight: 'bold' }}>Closed</span>}
          </h1>

          {isOneOnOne && targetUser && (
            <>
              <div className={styles.secondaryName}>@{targetUser.username}</div>
              <div className={styles.actionButtonsRow}>
                <div className={styles.actionIconContainer}>
                  <button
                    type="button"
                    className={styles.actionIconButton}
                    onClick={() => navigate(`/profile/${targetUser.username}`, { state: { from: window.location.pathname } })}
                    title="View profile"
                  >
                    <User size={24} />
                  </button>
                  <span className={styles.actionIconLabel}>Profile</span>
                </div>

                <div className={styles.actionIconContainer}>
                  <button
                    type="button"
                    className={styles.actionIconButton}
                    onClick={() => {
                      if (onSearch) onSearch();
                    }}
                    title="Search messages"
                  >
                    <Search size={24} />
                  </button>
                  <span className={styles.actionIconLabel}>Search</span>
                </div>

                <div className={styles.actionIconContainer}>
                  <button
                    type="button"
                    className={`${styles.actionIconButton} ${conversation.isBlockedByMe ? styles.blockedBtn : ''}`}
                    onClick={() => {
                      // Must name the target and the current state: calling
                      // this bare sent a request for user "undefined".
                      const targetId = conversation.targetUser?.id || conversation.userId;
                      // Only raises the question (see MessagesLayout.requestBlock). It used to
                      // close the details straight after, which suited an instant block but
                      // not a confirmation: cancelling would have dropped you into the chat.
                      if (onBlockUser && targetId) {
                        onBlockUser(targetId, Boolean(conversation.isBlockedByMe));
                      }
                    }}
                    title={conversation.isBlockedByMe ? "Unblock contact" : "Block contact"}
                  >
                    <Ban size={24} />
                  </button>
                  <span className={`${styles.actionIconLabel} ${conversation.isBlockedByMe ? styles.blockedLabel : ''}`}>
                    {conversation.isBlockedByMe ? 'Unblock' : 'Block'}
                  </span>
                </div>
              </div>
            </>
          )}

          {isGroup && (() => {
            // Owners and admins only: they review requests (and only they are
            // sent the list). Shown while any are pending, even after joining
            // was opened to anyone, so none is left unanswered out of sight.
            const pendingCount = pendingRequests.length;
            const showRequests = isAdmin && (whoCanJoin === WHO_CAN_JOIN.APPROVAL || pendingCount > 0);

            return (
              <div className={styles.actionButtonsRow}>
                {!isClosed && isMember && (
                  <div className={styles.actionIconContainer}>
                    <button
                      type="button"
                      className={styles.actionIconButton}
                      onClick={() => setShowInviteModal(true)}
                      title="Invite"
                    >
                      <UserPlus size={24} />
                    </button>
                    <span className={styles.actionIconLabel}>Invite</span>
                  </div>
                )}

                <div className={styles.actionIconContainer}>
                  <button
                    type="button"
                    className={styles.actionIconButton}
                    onClick={() => {
                      if (onSearch) onSearch();
                    }}
                    title="Search messages"
                  >
                    <Search size={24} />
                  </button>
                  <span className={styles.actionIconLabel}>Search</span>
                </div>

                {!isClosed && isMember && showRequests && (
                  <div className={styles.actionIconContainer}>
                    <button
                      type="button"
                      className={styles.actionIconButton}
                      onClick={() => setShowRequestsPage(true)}
                      title="Join requests"
                      style={{ position: 'relative' }}
                    >
                      <UserCheck size={24} />
                      {pendingCount > 0 && (
                        <span className={styles.requestBadge}>
                          {pendingCount}
                        </span>
                      )}
                    </button>
                    <span className={styles.actionIconLabel}>Requests</span>
                  </div>
                )}
              </div>
            );
          })()}
        </div>

        {/* Dynamic Details depending on style */}

        {/* 1. ONE-ON-ONE CHAT DETAILS */}
        {isOneOnOne && targetUser && (
          <div className={styles.detailsList}>
            {targetUser.bio && (
              <div className={styles.section}>
                <h3 className={styles.sectionTitle}>Bio</h3>
                <p className={styles.sectionValue}>{targetUser.bio}</p>
              </div>
            )}

            {targetAcademicSummary && (
              <div className={styles.section}>
                <h3 className={styles.sectionTitle}>Academics</h3>
                <p className={styles.sectionValue}>{targetAcademicSummary}</p>
              </div>
            )}


            <GalleryPreview
              conversationId={conversation.id}
              onOpen={openGalleryPage}
            />
          </div>
        )}

        {/* 2. GROUP & EVENT CHAT DETAILS */}
        {isGroup && (
          <div className={styles.detailsList}>
            {conversation.description && (
              <div className={styles.section}>
                <h3 className={styles.sectionTitle}>Description</h3>
                <p className={styles.sectionValue}>{conversation.description}</p>
              </div>
            )}

            <GalleryPreview
              conversationId={conversation.id}
              onOpen={openGalleryPage}
            />

            {isMember && (
              <button
                type="button"
                className={styles.settingsBtn}
                onClick={openSettingsPage}
              >
                <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" style={{ marginRight: '6px' }}>
                  <circle cx="12" cy="12" r="3" />
                  <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06-.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" />
                </svg>
                <span>Group settings</span>
              </button>
            )}

            <div className={`${styles.section} ${styles.membersSection}`}>
              <h3 className={styles.sectionTitle}>Members ({memberIds.length})</h3>
              <div className={styles.memberList}>
                {memberIds.map(uid => {
                  const userObj = memberOf(uid);

                  const isMe = uid === currentUser?.id;
                  const isUserOwner = userObj.role === 'OWNER' || uid === conversation.ownerId || uid === conversation.hostId;
                  const isUserAdmin = userObj.role === 'ADMIN' || (conversation.admins || []).includes(uid);
                  
                  const canPromote = isOwner && !isMe && !isUserOwner && !isUserAdmin;
                  const canDemote = isOwner && !isMe && !isUserOwner && isUserAdmin;
                  const canRemove = !isMe && !isClosed && isMember && !isUserOwner && (isOwner || (isAdmin && !isUserAdmin));
                  const canReport = !isMe;
                  
                  return (
                    <div key={uid} className={styles.memberItem}>
                      {(() => {
                        const who = (
                          <>
                            <Avatar src={userObj.avatar} name={userObj.displayName} size="38px" />
                            <div className={styles.memberMeta}>
                              <span className={styles.memberName}>
                                {userObj.displayName} {isMe && '(You)'}
                              </span>
                              {userObj.username && userObj.profileAvailable && (
                                <span className={styles.memberUsername}>@{userObj.username}</span>
                              )}
                            </div>
                          </>
                        );
                        // A deleted account has no profile to open.
                        return userObj.username && userObj.profileAvailable ? (
                          <Link to={`/profile/${userObj.username}`} className={styles.memberLink}>{who}</Link>
                        ) : (
                          <div className={styles.memberLink}>{who}</div>
                        );
                      })()}

                      <div className={styles.memberRight}>
                        {isUserOwner && <span className={styles.roleTag}>Owner</span>}
                        {isUserAdmin && !isUserOwner && <span className={styles.roleTag} style={{ background: 'rgba(99, 102, 241, 0.1)', color: '#6366f1' }}>Admin</span>}
                        
                        <div className={styles.menuContainer}>
                          <button
                            type="button"
                            /*
                             * One ref for the whole list, assigned to whichever
                             * row is open. This menu is inside a `.map()`, so
                             * `useMenu()` cannot be called per row — hooks
                             * cannot run in a loop. Only one member menu is
                             * ever open, so a single shared ref is enough, and
                             * it is the same trick the old code used for its
                             * outside-click container.
                             */
                            ref={activeMemberMenu === uid ? memberMenuRef : null}
                            className={styles.moreBtn}
                            style={{ marginLeft: '4px' }}
                            onClick={(e) => {
                              e.preventDefault();
                              e.stopPropagation();
                              setActiveMemberMenu(activeMemberMenu === uid ? null : uid);
                            }}
                            title="Member actions"
                            aria-haspopup="menu"
                            aria-expanded={activeMemberMenu === uid}
                          >
                            <MoreVertical size={18} />
                          </button>

                          <Menu
                            open={activeMemberMenu === uid}
                            onClose={() => setActiveMemberMenu(null)}
                            anchorRef={memberMenuRef}
                            size="md"
                            ariaLabel="Member actions"
                          >
                            <MenuItem
                              icon={User}
                              onSelect={() => navigate(`/profile/${userObj.username}`, { state: { from: window.location.pathname } })}
                              onClose={() => setActiveMemberMenu(null)}
                            >
                              View profile
                            </MenuItem>
                            {canPromote && (
                              <MenuItem
                                icon={Shield}
                                onSelect={() => promoteToAdmin(conversation.id, uid)}
                                onClose={() => setActiveMemberMenu(null)}
                              >
                                Promote to admin
                              </MenuItem>
                            )}
                            {canDemote && (
                              <MenuItem
                                icon={UserCheck}
                                onSelect={() => demoteFromAdmin(conversation.id, uid)}
                                onClose={() => setActiveMemberMenu(null)}
                              >
                                Demote to member
                              </MenuItem>
                            )}
                            {canRemove && (
                              <MenuItem
                                icon={UserX}
                                tone="danger"
                                onSelect={() => handleRemoveMember(uid)}
                                onClose={() => setActiveMemberMenu(null)}
                              >
                                Remove from group
                              </MenuItem>
                            )}
                            {canReport && (
                              <MenuItem
                                icon={Flag}
                                tone="danger"
                                onSelect={() => setReportUserTarget(userObj)}
                                onClose={() => setActiveMemberMenu(null)}
                              >
                                Report user
                              </MenuItem>
                            )}
                          </Menu>
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>

            {!isClosed && isMember && (
              <div className={styles.actionSection}>
                {isOwner ? (
                  <button 
                    className={`${styles.actionBtn} ${styles.actionBtnDanger}`}
                    onClick={handleEndGroup}
                  >
                    End group
                  </button>
                ) : (
                  <button 
                    className={`${styles.actionBtn} ${styles.actionBtnDanger}`}
                    onClick={handleLeaveGroup}
                  >
                    Leave group
                  </button>
                )}
              </div>
            )}
          </div>
        )}

        {isGroup && (
          formattedDate && <div className={styles.dateInfo}>Created on {formattedDate}</div>
        )}
      </div>

      <ConfirmModal
        title={
          confirmType === 'endGroup' ? 'End group' :
          confirmType === 'leaveGroup' ? 'Leave group' :
          confirmType === 'changeOwner' ? 'Transfer ownership' :
          'Remove member'
        }
        desc={
          confirmType === 'endGroup' ? 'This will close the group permanently for all members.' :
          confirmType === 'leaveGroup' ? 'You will stop receiving messages from this group.' :
          confirmType === 'changeOwner' ? `${targetUserId ? memberOf(targetUserId).displayName : 'This member'} will become the new group owner.` :
          `${targetUserId ? memberOf(targetUserId).displayName : 'This member'} will be removed from this group.`
        }
        visible={showConfirm}
        onCancel={() => setShowConfirm(false)}
        onConfirm={handleConfirmAction}
        confirmText={
          confirmType === 'endGroup' ? 'End group' :
          confirmType === 'leaveGroup' ? 'Leave' :
          confirmType === 'changeOwner' ? 'Transfer' :
          'Remove'
        }
        cancelText={
          confirmType === 'leaveGroup' ? 'Stay' :
          'Cancel'
        }
        isDestructive={true}
        centered
      />
      
      <InviteModal 
        isOpen={showInviteModal} 
        onClose={() => setShowInviteModal(false)} 
        group={{ ...conversation, ...groupDetails }} 
      />

      {reportUserTarget && (
        <ReportModal
          isOpen={!!reportUserTarget}
          onClose={() => setReportUserTarget(null)}
          targetType="USER"
          targetId={reportUserTarget.id}
          targetName={reportUserTarget.displayName || reportUserTarget.name || reportUserTarget.username}
          targetAvatar={reportUserTarget.avatar}
          reportedFrom="group_chat_members"
        />
      )}
    </div>
  );
}
