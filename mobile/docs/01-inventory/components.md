# Reusable components, overlays, sheets and gates

Every component that more than one screen uses, plus every overlay, sheet,
modal and gate. **Used by** is the number of web files that import it (measured
2026-11-18), which decided where it lives in Flutter:

- **UI** = `packages/meetifyy_ui`, the design system. Knows nothing about the
  API, users or posts; takes plain values.
- **Shared** = `app/lib/shared/`, domain-aware widgets used by two or more
  features (they know what a user or a post is).
- **Feature** = owned by one feature and exported through that feature's public
  barrel when another feature needs it (e.g. the post card).

The Flutter file for each is listed in [04-structure.md](../04-structure.md).

---

## 1. App chrome

| Component | Web source | Used by | Flutter home | Notes |
|---|---|---|---|---|
| Header | `layout/Header.jsx` | shell | App shell | Menu, wordmark, search, bell; auto-hides on Home. |
| Drawer | `layout/Header.jsx`, `CommunitiesBox.jsx` | shell | App shell | Profile card, counts, communities, settings, theme toggle. |
| Bottom nav + nav icons | `layout/BottomNav.jsx`, `NavIcon.jsx`, `CampusIcon.jsx`, `CrewIcon.jsx`, `MessageIcon.jsx` | shell | App shell | Icon pairs, per-icon stroke widths, unread dot, hide with chrome. |
| Page header | `layout/PageHeader.jsx` | many | UI | Back button + title row for inner pages. |
| Collapsing header | `shared/components/CollapsingHeader`, `shared/hooks/useCollapsingHeader.js` | 2 (Profile, Community) | UI | Driven by scroll offset (never a scroll timeline). |
| Header scroll edge | `shared/components/ui/HeaderScrollEdge` | 3 | UI | Fade/edge under a header when content scrolls beneath it. |
| Page background | `shared/components/ui/Background.jsx`, `--page-gradient` | 1 (root) | UI | Radial gradient light; pure black dark. |
| Glass pill | `shared/components/ui/GlassPill` | 16 | UI | Translucent pill/circle buttons over imagery (back, menu, edit on covers). |
| Instant Match FAB | `instant-match/components/InstantMatchFAB.jsx` | shell | Feature (instant_match) | |
| Auto-hide chrome | `shared/hooks/useAutoHideChrome.js` | Home | App shell | Header, status strip and bottom nav slide together. |

## 2. Primitives (design system)

| Component | Web source | Used by | Flutter home | Notes |
|---|---|---|---|---|
| Skeleton | `shared/components/skeletons/Skeleton.jsx` (+ `RowSkeleton`, `PostPreviewSkeleton`, `ProfilePreviewSkeleton`) | 30 | UI (+ Shared for domain skeletons) | Every route skeleton composes it. |
| Empty / error state views | `shared/components/ui/StateViews.jsx` | 14 | UI | |
| Not-found state | `shared/components/ui/NotFoundState.jsx` | 11 | UI | |
| Route error / critical error | `ui/RouteErrorScreen.jsx`, `ui/CriticalErrorScreen.jsx` | 2 / 3 | UI | |
| Menu (popover) | `shared/components/ui/Menu` (`Menu.jsx`, `useMenuPosition.js`) | 16 | UI | Anchored popover with positioning and open animation. |
| Confirm dialog | `shared/components/modals/ConfirmModal.jsx` | 20 | UI | Destructive and neutral variants. |
| Toast | `sonner`, `shared/utils/toast.js`, `ui/Toast.jsx` | app-wide | UI | Position, stacking and timing copied from the sonner config in `mobile/main.jsx`. |
| Pull to refresh | `platform/capacitor/pull-to-refresh/*`, `shared/components/PullToRefresh.jsx` | 6 | UI | The app's own implementation, not the browser's. |
| Action dot (badge) | `shared/components/ActionDot` | 5 | UI | Unread/attention dot. |
| Calendar icon | `shared/components/ui/CalendarIcon.jsx` | 8 | UI | Date tile (month/day). |
| Custom select | `shared/components/ui/CustomSelect.jsx`, `auth/signup/components/CustomSelect.jsx` | 4 | UI (one component, two styles) | |
| OTP code input | `shared/components/OtpCodeInput` | 4 | UI | 6 boxes, paste, autofill (SMS/email code). |
| Password field / toggle | `shared/components/forms/PasswordToggle.jsx`, `auth/shared/ui/PasswordField.jsx` | 2+ | UI | |
| Text field family | `auth/shared/ui/AuthField.jsx`, settings inputs, `forms/useAutofilledValue.js` | many | UI | Autofill hints, error text, counters. |
| Buttons | `auth/shared/ui/AuthButton.jsx`, global button classes in `styles/global.css` | many | UI | Primary (gradient/solid), secondary, ghost, danger, icon circle; loading state. |
| Cover image / blurred cover | `ui/CoverImage.jsx`, `ui/BlurredCover.jsx` | 9 / 3 | UI | |
| Image placeholder | `media/ImagePlaceholder.jsx`, `shared/utils/imagePlaceholder.js` | 1+ | UI | Dominant colour / blur placeholder before the image arrives. |
| Spinner / loading | various CSS spinners | many | UI | |
| Tab strip | Communities, Search, Notifications, Crew tabs; `communities/hooks/useTabSwipe.js` | 4+ | UI | Underline/pill tabs with swipe between panes. |
| Emoji picker | `shared/components/ui/LazyEmojiPicker.jsx` (emoji-mart) | 2 | Shared | Composer and chat. |

## 3. Sheets and dialogs

`DragSheet` (34 importers) is the single source for every bottom sheet in the
app (backdrop, surface, handle, open/close motion, drag-to-dismiss, keyboard
rise). In Flutter it becomes one `DragSheet` route + widget in the design
system, and every sheet below renders only its content inside it.

| Sheet / dialog | Web source | Flutter home |
|---|---|---|
| DragSheet (base) | `shared/components/DragSheet/DragSheet.jsx` | UI |
| Report | `modals/ReportModal/*`, `shared/api/reports/*` | Shared |
| Block user | `modals/BlockUserModal.jsx` | Shared |
| Unfollow | `modals/UnfollowModal.jsx` | Shared |
| User list (followers/following/likes/members) | `modals/UserListModal.jsx` | Shared |
| Invite friends | `modals/InviteFriendsModal.jsx`, `shared/hooks/useInvitablePeople.js` | Shared |
| Image search (covers) | `modals/ImageSearchModal.jsx` | Shared |
| Share sheet + targets + Instagram story panel | `share/ShareSheet.jsx`, `share/ShareTargets.jsx`, `mobile/share/*`, `shared/lib/share/*` | Shared |
| Reauthenticate | `AccountEmail/ReauthModal.jsx`, `withReauth.js` | Shared |
| Personal email form | `AccountEmail/PersonalEmailForm.jsx` | Shared |
| OTP dialog | `OtpDialog` | Shared |
| Profile completion | `ProfileCompletion/ProfileCompletionModal.jsx` | Shared |
| Verification modal | `VerificationGate/VerificationModal.jsx` | Shared |
| Media cropper | `media/MediaCropper.jsx`, `cropImageUtils.js` | Shared |
| Cover editor | `profile/components/CoverEditorSheet.jsx` | Feature (profile) |
| Avatar picker | `auth/signup/components/AvatarPickerModal.jsx` | Feature (auth), reused by settings |
| Create community / admin / members / moderator welcome / promote moderator / share community | `communities/components/modals/*`, `moderation/*` | Feature (communities) |
| New message / invite / clear chat / mute alerts / group preview | `messages/shared/components/modals/*` | Feature (messages) |
| Message context menu, conversation context menus | `MessageContextMenu.jsx`, `DMContextMenu.jsx`, `GroupContextMenu.jsx` | Feature (messages) |
| Activity joined / share activity | `crew/components/modals/*` | Feature (crew) |
| Leave match / request match | `instant-match/components/modals/*` | Feature (instant_match) |
| Reaction counts | `confessions/components/ReactionCountsModal.jsx` | Feature (confessions) |
| Event form | `campus-events/components/CampusEventForm.jsx` | Feature (campus_events) |
| Support request | `info/help/hub/SupportRequestModal.jsx` | Feature (settings/help) |
| Unblock confirm | `settings/panels/UnblockConfirmDialog.jsx` | Feature (settings) |
| Delete post / comment, leave group, end group, … | `ConfirmModal` usages | UI confirm dialog |

## 4. Gates and app-wide overlays

| Component | Web source | Flutter home |
|---|---|---|
| Update gate (wall + nudge) | `mobile/UpdateGate.jsx` | Shared (gates) |
| Legal update gate | `LegalUpdateGate` | Shared (gates) |
| Suspension gate | `SuspensionGate` | Shared (gates) |
| Account deletion gate | `AccountDeletionGate`, `shared/lib/deletionHandoff.js` | Shared (gates) |
| Verification gate | `VerificationGate` (6 importers) | Shared (gates) |
| Verified welcome | `VerifiedWelcome`, `shared/lib/verificationCelebration.js` | Shared (gates) |
| Sign-out overlay | `SignOutOverlay` | Shared (gates) |
| Offline notice | `OfflineNotice.jsx`, `shared/lib/offlineNotice.js` | Shared |
| Notification banner | `shared/notifications/banner/*` | Shared |
| Push opt-in card | `shared/push/PushOptInCard.jsx` | Feature (notifications) |
| Media viewer host (image + video viewers) | `MediaViewer/*` (`MediaViewer.jsx` 1303, `ImageViewer.jsx` 864, `VideoViewer.jsx` 1712, `useViewerFocus.js`, `viewerMotion.js`, `forwardSource.js`) | Shared |

## 5. Domain widgets (shared across features)

| Component | Web source | Used by | Flutter home | Notes |
|---|---|---|---|---|
| Avatar (+ default avatar/glyph, share-modal avatar) | `avatar/*`, `shared/utils/avatar.js`, `dicebear.js`, `generateAvatarImage.js` | 50 | Shared (UI provides the frame) | Size variants, presence dot, verification ring, default glyph, generated avatars. |
| College representative badge | `badges/CollegeRepresentativeBadge.jsx` | 14 | Shared | |
| Follow button | `ui/FollowButton.jsx`, `shared/hooks/useFollowMutation.js`, `useFollowState.js`, `shared/utils/followState.js` | 8 | Shared | Follow / Requested / Following / Unfollow confirm; optimistic. |
| Rich text (mentions, hashtags, links) | `mentions/RichText.jsx`, `shared/utils/postLinks.js`, `hashtags.js`, `inAppLink.js` | 4 | Shared | In-app link routing. |
| Mention input + dropdown | `mentions/MentionInput.jsx`, `MentionDropdown.jsx`, `localMentions.js`, `shared/hooks/useMentionSuggestions.js` | 3 | Shared | Composer, comments, chat. |
| Safe HTML | `richtext/SafeHtml.jsx` | 3 | Shared | Help/support content. |
| Media thumb | `media/MediaThumb.jsx` | 2 | Shared | |
| Users map | `shared/hooks/useUsersMap.jsx` | app-wide | Shared | Stable user identities for rich text and bubbles. |
| Academic selection | `shared/academics/*` | 2 | Shared | Signup and settings. |
| Post card + actions + media grid + poll | `feed/components/post/*` | 5 screens | Feature (posts), exported | |
| Shared previews (post/profile/community/activity/confession) | `messages/shared/previews/*` | chat + share | Feature (messages), exported | |
| Community row / avatar / join action | `communities/components/directory/*` | 4+ | Feature (communities), exported | Rounded-square icons (28% radius). |
| Crew card | `crew/components/cards/CrewCard.jsx` | crew, search, saved | Feature (crew), exported | |
| Notification item / invitation item | `notifications/components/*` | notifications | Feature | |
| Covers (profile/activity/community) | `shared/lib/covers/*`, `shared/constants/activityCovers.js`, `presetMedia.js`, `communities/components/directory/coverSources.js` | 4+ | Shared | |

## 6. Non-visual shared logic (becomes services, notifiers or utilities)

| Concern | Web source | Flutter home |
|---|---|---|
| Socket manager + global socket sync | `shared/components/SocketManager.jsx` (1188), `shared/hooks/useGlobalSocketSync.js` (833), `shared/stores/useGlobalSocketStore.js` | `core/realtime/` |
| Auth context | `shared/context/AuthContext.jsx` (1843) | `core/session/` + `features/auth/` |
| Theme context + transition | `shared/context/ThemeContext.jsx`, `shared/theme/themeTransition.js`, `core/theme/resolveTheme.js` | `core/theme/` |
| Overlay manager / overlay back | `shared/services/OverlayManager.js`, `OverlayHistoryBridge.jsx`, `shared/hooks/useOverlayBack.js` | Navigator routes + `PopScope` (no separate manager needed) |
| Smart navigation / back | `shared/hooks/useSmartNavigation.js`, `useSmartBack.js`, `shared/lib/navigation/*` | `app/router/back_handling.dart` |
| Keyboard inset/room/focus | `shared/hooks/useKeyboardInset.js`, `useKeyboardRoom.js`, `shared/utils/keyboardFocus.js`, `keyboardSheetRise.js`, `keyboardOverlay.js` | `core/system_ui/keyboard.dart` + UI `KeyboardLift` |
| System bars | `mobile/installSystemBars.js`, `shared/hooks/useSystemBars.js`, `mobile/pageEdgeColors.js` | `core/system_ui/system_bars.dart` (`AnnotatedRegion`) |
| Scroll lock | `shared/hooks/useScrollLock.js`, `scrollLockCounter.js` | Not needed (modal routes block scroll) |
| Media pipeline | `shared/utils/mediaPipeline.js` (834), `MediaCacheManager.js`, `posterCheck.js`, `generatedPoster.js`, `missingThumbnails.js`, `draftImageCache.js`, `imageWarmup.js` | `core/media/` |
| Signed media | `shared/hooks/useSignedMediaSrc.js`, `core/api/media.js` | `core/media/signed_media.dart` |
| Video autoplay priority | `shared/utils/feedVideoRegistry.js`, `playbackPriority.js` | `core/media/video_controller_pool.dart` |
| Like sync / follow sync / mutation registry | `shared/utils/likeSync.js`, `followState.js`, `mutationRegistry.js`, `serialToggle.js`, `shared/hooks/useToggleMutation.js`, `useGuardedMutation.js` | `core/query/` + feature notifiers |
| Drafts | `shared/lib/drafts.js`, `useComposerDraft.js` | Drift `drafts` table |
| Offline | `shared/lib/networkStatus.js`, `offlineGuard.js`, `offlineFeed.js`, `mobile/offlineFeedMedia.js` | `core/network/connectivity.dart`, `offline_guard.dart` |
| Clear cached data / storage maintenance | `shared/lib/clearCachedData.js`, `storageMaintenance.js` | `core/session/session_reset.dart`, storage maintenance job |
| Legal consent / account status correction | `shared/lib/legalConsent.js`, `accountStatusCorrection.js` | `core/network` error-code hooks → gates |
| Idempotency keys | `shared/lib/idempotencyKey.js` | `meetifyy_api` |
| Monitoring | `shared/lib/monitoring.js`, `sentryOptions.js`, `sentryScrub.js` | `core/monitoring/` |
| Time, text, validation utilities | `shared/utils/time.js`, `textLimit.js`, `emailValidation.js`, `dateValidation.js`, `slugify.js`, `urlSanitize.js`, `bodyText.js`, `suggestionReason.js`, `memberSort.js`, `messagingEligibility.js` | `core/utils/` or the owning feature's `domain/` |
