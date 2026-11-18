# Screens

Every route from `frontend/src/App.jsx` that the installed app can reach, plus
the sub-views inside each screen. Paths are the app's routes; the Flutter router
keeps the same paths so deep links, push intents and in-app links map 1:1.

Legend for **Size**: S (< 300 lines of web source), M (300–800), L (800–1500),
XL (> 1500 or many sub-views). Used to plan phases, not to estimate days.

---

## 1. Signed out

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/` | **App opening screen** | `mobile/AppOpenScreen.jsx` + `.module.css`, `mobile/openScreenMotion.js` | M | Mobile-only; replaces the website's landing page. A three-slide carousel that auto-advances every **4 s** (swipeable, page dots): "Find your **people** on campus." (tiles Communities, Friends, Chats, Campus), "Never miss what's **happening**." (Events, Fests, Meetups, Reminders), "Make a **plan**, bring your crew." (Activities, Crews, Match, Chat). Each slide: headline with an underlined accent word, a stack of three photos with a badge chip on the front one, four icon tiles. Ambient purple blobs, "Create your account" and "Log in". Staggered entrance (0 / 120 / 180 ms) that starts from the splash exit (see K-01). |
| `/login` | **Log in** | `features/auth/pages/LoginPage.jsx`, `auth/shared/ui/*` (AuthShell, AuthField, PasswordField, AuthButton, AuthAlert, AuthHeading, BackButton) | S | Username or email + password, "Forgot password", inline error alert, returns to the intended route after sign-in (`shared/utils/redirectIntent.js`). |
| `/signup` | **Sign up** (6 steps + finishing) | `auth/signup/SignupFlow.jsx`, `Step1Intro`…`Step6Photo`, `SignupFinishing`, `AvatarPickerModal`, `CustomSelect`, `LegalLink`, `AnimatedStep`, `context/SignupContext.jsx`, `signupResume.js`, `avatarHandoff.js`, `hooks/useAvailabilityCheck.js`, `shared/passwordRules.js`, `ui/StepProgress.jsx`, `ui/signupSteps.js` | XL | Steps: intro → profile (first/last name, username with live availability, birthday, gender) → college (optional hint) → password (rules meter) → verify (6-digit emailed code, resend) → photo (generated avatar / upload, crop) → finishing. Resumable after the app is killed mid-signup. |
| `/forgot-password` | **Reset your password** | `auth/pages/ForgotPasswordPage.jsx` | S | Email field, "Send Reset Link", "Remembered it? Back to login". Always answers "sent" (no account enumeration). The emailed link opens the **website** reset page (`/reset-password` is not an App Link), so the app has no reset screen. |
| `/about` | About | `features/info/pages/AboutPage.jsx`, `StaticDocLayout.jsx` | S | Static page, reachable while signed in or out. |
| `/privacy-policy`, `/terms-and-conditions`, `/community-guidelines`, `/cookie-policy`, `/help-and-support` (+ `/terms`, `/support`, `/help`, `/contact` redirects) | Open on website | `features/info/pages/OpenLegalOnWebsite.jsx` | S | In the app these hand off to the system browser on the site URL; the documents are not bundled. |
| unmatched (signed out) | Public not found | `shared/components/PublicNotFound.jsx` | S | |

## 2. Signed-in shell (wraps every screen below)

`layout/DashboardLayoutWrapper.jsx` at phone width:

| Part | Web source | Behaviour |
|---|---|---|
| Header | `layout/Header.jsx` + `.module.css` | Menu (opens drawer), MEETIFYY wordmark (tap = scroll Home to top / go Home), search, notification bell with unread dot. On Home it slides away on scroll down and back on scroll up, together with the status-bar strip (0.26 s). |
| Drawer | `layout/Header.jsx` (mobile drawer), `layout/CommunitiesBox.jsx` | Slides in from the left over a scrim; profile card (avatar, name, @username, Followers / Following counts → user lists), "Your communities" box, Settings, theme toggle (light/dark with the circle reveal). Back closes it. Scroll lock while open. |
| Bottom nav | `layout/BottomNav.jsx`, `NavIcon.jsx`, `CampusIcon.jsx`, `CrewIcon.jsx`, `MessageIcon.jsx` | 5 icon-only tabs: Home, Campus, Messages (unread dot), Crew, Profile (avatar when available). Outline/solid icon pairs with per-icon stroke widths. Hides with the chrome on Home. Paints its own strip under the system navigation bar. |
| Instant Match FAB | `features/instant-match/components/InstantMatchFAB.jsx` | Blue circular lightning button above the bottom nav on Home (and where the FAB applies); opens the Instant Match sheet. |
| Global mounts | `App.jsx` root | Socket manager, offline notice, push sync, sign-out overlay, campus warm-up, notification island, toasts, media viewer host, gates. |
| Tab prefetch | `layout/tabPrefetch.js` | Warms tab data on idle. |

## 3. Main screens

### Home and posts

| Route | Screen | Web source | Size | Sub-views / notes |
|---|---|---|---|---|
| `/home` | **Home feed** | `features/feed/pages/FeedRoute.jsx`, `components/Feed.jsx`, `VirtualFeedList.jsx`, `utils/feedQuery.js`, `feedScrollMemory.js`, `hooks/useViewedPosts.js`, `communities/components/home/HomeCommunities.jsx`, `mobile/feedSnapshot.js` | L | Collapsed composer card ("What's on your mind?") that expands into the full composer; "Your communities" strip with "See all"; ranked "For You" feed with post cards; pull-to-refresh; new posts appear only where they belong and the feed reorders only when asked; scroll position kept across tabs; first page restored from a snapshot at launch (≤ 12 posts, ≤ 3 days, user-scoped). Skeleton: `skeletons/HomeSkeleton.jsx`, `HomePostSkeleton.jsx`. |
| (overlay on Home) | **Post composer** | `feed/components/composer/PostComposer.jsx`, `useExpandFlip.js`, `PollEditor.jsx`, `shared/hooks/useComposerDraft.js`, `shared/lib/drafts.js` | L | Text with mentions/hashtags, media attach (images/video, limits), poll editor, community target, draft persistence, expand/collapse FLIP animation. |
| `/post/:id` | **Post detail** | `feed/pages/PostDetailRoute.jsx`, `components/post/PostView.jsx`, `CommentNode.jsx`, `ReplyDock.jsx`, hooks `useAddComment`, `useDeleteComment`, `useLikeComment` | L | Opened with the **centre** transition from a card. Full post, threaded comments (replies, likes, delete own), reply dock that rises with the keyboard. Signed-out deep link → login, then back here. |
| — | **Post card** (used by Home, Profile, Community, Saved, Search) | `feed/components/post/Post.jsx`, `PostActions.jsx`, `MediaGrid.jsx`, `PollCard.jsx`, `utils/pollView.js`, `postCache.js`, hooks `useLikePost`, `useSavePost`, `useVotePoll`, `useDeletePost` | XL | Author row (avatar, name, verified/rep badges, community link, time), options menu, rich text, media grid (1–N images/videos, autoplay, posters), poll, link preview, like/comment pills, share. |
| `/saved` | **Saved** | `feed/pages/SavedPage.jsx`, `skeletons/SavedPageSkeleton.jsx` | M | Bookmarked posts (and saved activities via `savedActivitiesStore`). |

### Search

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| (header overlay) | **Global search** | `features/search/components/GlobalSearch.jsx`, `hooks/useGlobalSearch.js`, `useSearchSuggestions.js`, `useDelayedFlag.js` | M | Recent searches (add/remove/clear), live suggestions, submit opens results. |
| `/search` | **Search results** | `search/pages/SearchResultsRoute.jsx`, `components/SearchLayout.jsx`, `skeletons/SearchSkeleton.jsx` | M | Tabs: All, People, Posts, Communities, Activities; paged; trending hashtags (`layout/TrendingHashtags.jsx`). |

### Communities

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/communities` | **Communities** | `communities/pages/CommunitiesRoute.jsx`, `components/directory/*` (YourCommunities, ExploreCommunities, CommunityRow, CommunityAvatar, JoinAction, SectionHeading, CommunitiesPageSkeleton, CommunityRowSkeleton, coverSources, communityMeta), `hooks/useTabSwipe.js` | M | Tabs "Yours" / "Explore", swipeable; recommendations; join/leave/request. |
| `/communities/search` | Community search | `communities/pages/CommunitySearchRoute.jsx` | S | |
| `/communities/:id` | **Community** | `communities/pages/CommunityDetailRoute.jsx`, `components/view/CommunityView.jsx` | XL | Cover + collapsing header, icon, name, member count, join state (public/private request), posts feed, about/rules, members; admin and moderator entry points. |
| (sheets) | Create / admin / members / moderation / share | `components/modals/CreateCommunityModal.jsx`, `CommunityAdminModal.jsx`, `CommunityMembersModal.jsx`, `ShareCommunityModal.jsx`, `moderation/ModeratorWelcomeModal.jsx`, `PromoteModeratorModal.jsx`, `ModeratorPermissionList.jsx` | XL | Create (name, description ≤ 250, visibility, cover/icon), admin (edit info, requests, roles, transfer ownership, delete), members (search, roles, remove), moderator welcome notice. |

### Messages

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/messages` | **Conversations** | `messages/pages/MessagesRoute.jsx`, `components/layout/MessagesLayout.jsx`, `direct-messages/components/sidebar/DMItem.jsx`, `DMContextMenu.jsx`, `group-chats/components/sidebar/GroupItem.jsx`, `GroupContextMenu.jsx`, `shared/components/sidebar/ConversationEmptyState.jsx`, `skeletons/*`, `shared/utils/conversationList.js`, `unreadSummary.js` | L | DMs and groups in one list; pinned, muted, unread; long-press context menu (pin, mute, clear, delete); new message button. |
| `/messages/:param1/:param2` | **Chat** (DM or group) | `shared/components/ChatAreaLayout.jsx`, `ChatMessageList.jsx`, `MessageBubble.jsx`, `ChatInputArea.jsx`, `MessageContextMenu.jsx`, `ReplyPreviewContent.jsx`, `reply/PostReplyPreview`, `VoiceMessagePlayer.jsx`, `LiveWaveform.jsx`, `MediaUnavailable.jsx`, `AdminJoinRequestLine.jsx`, `previews/*`, `direct-messages/components/chat/DMChatArea.jsx`, `DMChatHeader.jsx`, `group-chats/components/chat/GroupChatArea.jsx`, `GroupChatHeader.jsx`, hooks `useChatManager.js`, `useChatAreaState.js`, `useTypingIndicator.js`, `useVoiceRecorder.js`, utils (outbox, idbMessages, messageSync, scrollAnchor, messageRuns, replyPreview, unsendWindow, sendFailure, forwardDelivery) | XL | Reverse-anchored history with paging and catch-up, date chips, bubble runs, swipe-to-reply, long-press menu (react, reply, forward, copy, unsend within 15 min, delete for me), shared post/profile/community/activity/confession previews, images/videos/voice (tap to record, live waveform, delete or send; 5-min cap), typing indicator, read/seen state, offline outbox with retry, blocked/ineligible states, jump to a highlighted message. |
| (slide pages in a chat) | Chat details, gallery, group settings, edit group, change owner, join requests | `shared/components/details/ChatDetailsPanel.jsx`, `ChatGalleryPage.jsx`, `galleryShared.jsx`, `GroupSettingsPage.jsx`, `GroupEditPage.jsx`, `GroupChangeOwnerPage.jsx`, `GroupJoinRequestsPage.jsx`, `hooks/useSlidePage.js` | XL | Members and roles, mute, invite link (create/reset), permissions, leave/end group, media gallery grid. |
| `/g/:code` | **Group invite preview** | `messages/pages/GroupInviteLinkRoute.jsx`, `shared/components/GroupPreview.jsx`, `modals/GroupPreviewSheet.jsx`, `GroupInvitePanel.jsx`, `hooks/useGroupInvite.js` | M | Sheet over Messages: group info, join or request to join, verification requirement. |
| `/inbox/*` | Redirect to `/messages/*` | `shared/components/LegacyPathRedirect.jsx` | S | |
| (sheets) | New message, invite, clear chat, mute alerts | `modals/NewMessageModal.jsx`, `InviteModal.jsx`, `ClearChatModal.jsx`, `MuteAlertsModal.jsx` | L | New DM or group (people picker), invite people to a group. |

### Profile

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/profile/:username?` | **Profile** (own and other) | `profile/pages/ProfilePage.jsx`, `components/ProfileRightSidebar.jsx` (desktop only), `CoverEditorSheet.jsx`, `ArrivalReveal.jsx`, `ShareProfileModal.jsx`, `skeletons/ProfilePageSkeleton.jsx`, `shared/hooks/useProfile.js` | L | Cover image (preset or upload) with back/menu glass buttons, avatar with edit, name, @username, bio, college chip, interest chips, Posts / Followers / Following counts, Edit Profile / Share Profile (own) or Follow / Message (other), private-account state, posts list. Followers/Following open as a user-list sheet linked by `?tab=`. |

### Notifications

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/notifications` | **Notifications** | `notifications/pages/NotificationsRoute.jsx`, `components/NotificationList.jsx`, `NotificationItem.jsx`, `InvitationList.jsx`, `InvitationItem.jsx`, `FollowRequestsRow.jsx`, `NotificationsLoading.jsx`, `NotificationsPageFallback.jsx`, `utils/groupNotifications.js`, `inviteLifecycle.js`, `shared/push/PushOptInCard.jsx` | L | Tabs "All notifications" / "Invitations"; grouped Today / Yesterday / This week / Earlier; follow-requests row; mark read / all read / delete; push opt-in card. |
| `/notifications/follow-requests` | Follow requests | `notifications/pages/FollowRequestsRoute.jsx` | S | Accept / decline. |

### Campus

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/campus` | **Campus hub** | `campus/pages/CampusPage.jsx`, `components/Campus3DIcon.jsx`, `CampusBannerBars.jsx`, `skeletons/CampusSkeleton.jsx`, `lib/heroPreload.js`, `campus-events/components/CampusEventSection.jsx` | L | Hero image, entry cards for Directory, Communities, Events, Confessions; gated by an active college affiliation. |
| (gate) | **Join your campus** | `campus/components/affiliation/CampusAffiliationGate.jsx`, `CampusHero.jsx`, `CampusJoinFlow.jsx`, `CollegePicker.jsx`, `CollegeEmailVerify.jsx`, `CollegeLogo.jsx`, `RequestCollege.jsx`, `collegeEmail.js` | L | Pick college → verify college email by OTP (reauth when changing) → or request a missing college. |
| `/campus/directory` | **Directory** | `campus/pages/DirectoryPage.jsx` | M | Search + course/branch/year filters, paged people list. Online-only. |
| `/campus/communities` | Campus communities | `campus/pages/CampusCommunitiesPage.jsx` | S | Online-only. |
| `/campus/events` | **Campus events** | `campus-events/pages/CampusEventsPage.jsx`, `components/CampusEventCard.jsx`, `CampusEventCardView.jsx`, `CampusEventSkeleton.jsx`, `Event3DIcons.jsx`, `utils/formatEvent.js` | M | Upcoming/past, campus reps create. Online-only. |
| `/campus/events/:id` | Event detail | `campus-events/pages/CampusEventDetailPage.jsx` | S | Online-only. |
| (sheet) | Event form | `campus-events/components/CampusEventForm.jsx`, `EventDateTimeFields.jsx`, `useKeyboardOverlayForm.js`, `utils/eventDateTime.js` | L | Create/edit/publish/delete (campus reps). |
| `/campus/confessions`, `/campus/confessions/:id` | **Confessions** | `confessions/pages/ConfessionsPage.jsx`, `components/ConfessionsDeck.jsx`, `ConfessionCard.jsx`, `ConfessionComposer.jsx`, `ConfessionReactions.jsx`, `ReactionCountsModal.jsx`, `HandleSetup.jsx`, `HandleMark.jsx`, `RollingCount.jsx`, `hooks/useSwipeDeck.js`, `shared/hooks/useConfessions.js`, `shared/lib/confessionHandle.js`, `confessionReactions.js` | L | Anonymous handle setup, swipeable card deck, reactions with rolling counts, composer, delete own. Online-only. |

### Crew and Instant Match

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/crew` | **Find your crew** | `crew/pages/FindYourCrewPage.jsx`, `components/cards/CrewCard.jsx`, `CreateActivityCard.jsx`, `InstantMatchCard.jsx`, `CrewCardSkeleton.jsx`, `skeletons/CrewSkeleton.jsx`, `layout/CrewRightPanel.jsx` (desktop), `utils/crewTabs.js`, `shared/hooks/useCrew.js` | L | Tabs All / College / 1-on-1 / My Activities / Saved (slugs in the URL); "sections" and "for-you" views. |
| `/crew/:id` | **Activity detail** | `crew/pages/ActivityDetailPage.jsx`, `components/ActivityDiscussion.jsx`, `RsvpButtons.jsx`, `ActivityDetailSkeleton.jsx`, `modals/ActivityJoinedModal.jsx`, `ShareActivityModal.jsx`, hooks `useActivityDiscussion`, `useActivityLifecycle`, `useActivityRsvp`, `useJoinActivity`, `useNotGoingAttendees` | L | Cover, details, RSVP, attendees, discussion thread, invites, visibility, cancel/end, bookmark. |
| `/crew/create` | **Create activity** | `crew/pages/CreateActivityPage.jsx`, `components/DateTimeDropdown.jsx`, `utils/activityDateOptions.js` | XL | Multi-section form: type, title, cover, date/time, place, capacity, visibility, invites. |
| `/crew/search` | Crew search | `crew/pages/CrewSearchRoute.jsx` | S | |
| (global) | **Instant Match** | `instant-match/components/InstantMatchSheet.jsx`, `steps/*` (People, Activity, Time, Details, Location), `queue/SearchingScreen.jsx`, `match/MatchPopup.jsx`, `MatchedPanel.jsx`, `EndedPanel.jsx`, `Countdown.jsx`, `modals/LeaveMatchModal.jsx`, `RequestMatchModal.jsx`, `people/PeopleList.jsx`, `PeopleSummary.jsx`, `chat/InstantMatchChat.jsx`, `InstantMatchChatSurface.jsx`, `art/*`, `decor/Decor.jsx`, `context/InstantMatchContext.jsx`, hooks (`useAnimatedHeight`, `useCountdown`, `useFocusTrap`, `useGPSLocation`, `useInstantMatchChatState`, `useMatchTimer`, `useSearchingNow`), `utils/matchSocketClient.js`, constants | XL | Step sheet with directional slides, live people browsing, queue search, match popup with accept/decline countdown, temporary match chat, leave/end. Own Changa One display type system. |

### Settings

| Route | Screen | Web source | Size | Notes |
|---|---|---|---|---|
| `/settings` | **Settings home** | `settings/pages/SettingsRoute.jsx` (1889 lines), `useSettingsBack.js`, `components/skeletons/SettingsSkeleton.jsx` | XL | Sections: Account (Edit Profile, Email, Academic Info, Account Verification), Interests & Topics, Privacy & Security (Blocked Contacts, Change Password, Devices, Clear cached data, Delete Account), Visibility, Notifications, Help & Support, Log Out. Profile-completion hints on rows. |
| `/settings/profile` | Edit profile | `SettingsRoute.jsx` | M | Display name, username, bio, gender, birthday (month/day/year), avatar/cover. |
| `/settings/email` | Email | `panels/SettingsEmailPanel.jsx`, `shared/components/AccountEmail/*` | M | Add/change personal email with OTP + reauth. |
| `/settings/academic` | Academic info | `shared/academics/*` | M | College affiliation, course/branch/year. |
| `/settings/verification` | Account verification | `panels/SettingsVerificationPanel.jsx`, `VerificationCameraCapture.jsx`, `cameraAccess.js` | L | Live selfie capture with the front camera + ID; status. |
| `/settings/interests` | Interests & topics | `SettingsRoute.jsx`, `shared/constants/interestsData.js` | S | |
| `/settings/blocked-contacts` | Blocked contacts | `panels/BlockedContacts.jsx`, `BlockedContactRow.jsx`, `UnblockConfirmDialog.jsx` | M | |
| `/settings/security` | Change password | `SettingsRoute.jsx` | S | Signs out other sessions. |
| `/settings/devices` | Devices | `panels/DevicesPanel.jsx` | M | Sessions list, sign out one / all others. |
| `/settings/privacy` | Visibility | `SettingsRoute.jsx`, `shared/utils/profilePrivacy.js` | S | Private account, presence visibility. |
| `/settings/notifications` | Notifications | `SettingsRoute.jsx`, `panels/PushNotificationsSettings.jsx` | M | In-app categories; push switch with permission states and per-category switches; "Open settings" when blocked. |
| `/settings/help` | Help & support | `panels/SettingsHelpPanel.jsx`, `info/help/hub/*` (HelpView, HelpActions, HelpFooter, MyRequests, SafetyCentre, ServiceStatus, SupportRequestModal, useSupportAttachments, diagnostics, helpHub) | L | Report a problem / idea with attachments, my requests, safety centre, service status; "Browse all help" opens the website. |
| (actions) | Clear cached data, Delete account, Log out | `shared/lib/clearCachedData.js`, `settings/components/DeletionScheduledNotice.jsx`, `shared/components/AccountDeletionGate`, `shared/lib/signOutFlow.js`, `SignOutOverlay` | M | Delete = OTP confirm + 30-day recovery. |

## 4. Global overlays and gates (not routes)

| Overlay | Web source | When |
|---|---|---|
| Update gate (wall + nudge banner) | `mobile/UpdateGate.jsx` | Version below MIN (blocking) / below LATEST (dismissible). |
| Legal update gate | `shared/components/LegalUpdateGate` | API says acknowledgement required. |
| Suspension gate | `shared/components/SuspensionGate` | Account suspended/banned; status + appeal. |
| Account deletion gate | `shared/components/AccountDeletionGate` | Pending deletion; recover with OTP. |
| Verification gate / modal, verified welcome | `shared/components/VerificationGate`, `VerifiedWelcome`, `shared/stores/verificationModalStore.js` | Gated action by an unverified user; celebration once verified. |
| Profile completion prompt | `shared/components/ProfileCompletion` | Needs personal email or gender; "Later" snoozes. |
| Offline notice / online-only page | `shared/components/OfflineNotice.jsx`, `OnlineOnlyPage.jsx` | Network lost; campus sub-pages need the network. |
| Sign-out cover | `shared/components/SignOutOverlay` | While signing out; lands on the opening/login screen. |
| Notification island | `shared/notifications/island/*` | In-app banner for live notifications/messages. |
| Toasts | `sonner` via `shared/utils/toast.js` | Short confirmations and errors. |
| Media viewer | `shared/components/MediaViewer/*`, `shared/context/MediaViewerContext.jsx` | Full-screen images/videos from any screen. |
| Cookie preferences | `shared/components/CookieBanner` | Has an app-specific copy branch; to be confirmed on device whether it ever shows in the app (R-11). |

## 5. Route-level states (every screen)

Loading skeleton (per-route skeleton components listed above), empty state
(`shared/components/ui/StateViews.jsx`), route error with retry
(`RouteErrorScreen.jsx`, error boundary per route so the shell survives), not
found (`NotFoundState.jsx`), offline (`OnlineOnlyPage`), critical error
(`CriticalErrorScreen.jsx`).

## 6. Excluded (website-only)

Landing page and its components (`features/auth/landing/*`), legal document
pages and `LegalDocumentPage`, `HelpSupportPage` (website), desktop sidebars and
right panels (`Sidebar.jsx`, `RightPanel.jsx`, `ProfileRightSidebar.jsx`,
`CrewRightPanel.jsx`, `CommunitiesAside.jsx`, `UserSidebarCard.jsx`), service
worker and web push, Vercel analytics, the web version gate, SEO metadata, and
dev-only routes (`/dev/*`, `/logo-animation`). The dev-only previews return as a
dev-flavour **Component Lab** in the Flutter app.
