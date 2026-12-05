import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/dev/dev_tools.dart';
import '../../core/session/introduction_due.dart';
import '../../core/session/redirect_intent.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';
import '../../core/session/signup_in_progress.dart';
import '../../features/auth/auth.dart';
import '../../features/campus/campus.dart';
import '../../features/campus_events/campus_events.dart';
import '../../features/communities/communities.dart';
import '../../features/confessions/confessions.dart';
import '../../features/crew/crew.dart';
import '../../features/dev_lab/dev_lab.dart';
import '../../features/feed/feed.dart';
import '../../features/info/info.dart';
import '../../features/messages/messages.dart';
import '../../features/notifications/notifications.dart';
import '../../features/posts/posts.dart';
import '../../features/profile/profile.dart';
import '../../features/search/search.dart';
import '../../features/settings/settings.dart';
import '../shell/app_drawer.dart';
import '../shell/app_shell.dart';
import '../shell/nav_chrome.dart';
import 'route_guards.dart';
import 'routes.dart';
import 'transitions/meetifyy_page.dart';

/// The navigator above the tab shell: pages pushed here cover the whole
/// screen, chrome included (D-045).
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

/// The app's router (App.jsx). Rebuilt never; it re-runs the guards when the
/// session status changes.
final appRouterProvider = Provider<GoRouter>((ref) {
  final status = ValueNotifier<SessionStatus>(ref.read(sessionStatusProvider));
  final refreshTick = ValueNotifier<int>(0);
  ref.listen(sessionStatusProvider, (_, next) {
    status.value = next;
    refreshTick.value++;
  });
  ref.listen(signupInProgressProvider, (_, _) => refreshTick.value++);
  final intent = ref.read(redirectIntentProvider);
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: Routes.opening,
    refreshListenable: refreshTick,
    redirect: (context, state) {
      final inSignup = ref.read(signupInProgressProvider);
      return guardRedirect(
        status.value,
        inSignup ? Uri.parse(Routes.signup) : state.uri,
        rememberIntent: intent.remember,
        // Kept for the end of the introduction, which shows before any page.
        takeIntent: ref.read(introductionDueProvider) > 0 ? null : intent.take,
        signupInProgress: inSignup,
      );
    },
    errorBuilder: (context, state) => const _NotFound(),
    routes: buildAppRoutes(devTools: ref.read(devToolsProvider)),
  );
  ref.onDispose(() {
    router.dispose();
    status.dispose();
    refreshTick.dispose();
  });
  return router;
});

/// Every route, with the screen that answers it. Screens not built yet are
/// [PlaceholderScreen]s naming the phase that delivers them (listed in
/// mobile/docs/PROGRESS.md). [devTools] adds the Component Lab
/// ([Routes.devLab]); without it the path is not found.
List<RouteBase> buildAppRoutes({bool devTools = false}) => [
      if (devTools)
        GoRoute(
          path: Routes.devLab,
          pageBuilder: (context, state) => MeetifyyPage.of(state, const ComponentLabScreen()),
        ),
      // Signed out.
      GoRoute(
        path: Routes.opening,
        pageBuilder: (context, state) => MeetifyyPage.of(state, const AppOpenScreen()),
      ),
      GoRoute(
        path: Routes.login,
        pageBuilder: (context, state) => MeetifyyPage.of(state, const LoginScreen()),
      ),
      GoRoute(
        path: Routes.signup,
        pageBuilder: (context, state) => MeetifyyPage.of(state, const SignupScreen()),
      ),
      GoRoute(
        path: Routes.forgotPassword,
        pageBuilder: (context, state) => MeetifyyPage.of(state, const ForgotPasswordScreen()),
      ),

      // Signed in or out.
      for (final path in Routes.websiteDocuments)
        GoRoute(
          path: path,
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            OpenWebsiteDocumentScreen(
              path: path,
              query: state.uri.query,
            ),
          ),
        ),

      // The five tabs.
      StatefulShellRoute.indexedStack(
        pageBuilder: (context, state, navigationShell) =>
            MeetifyyPage.shell(state, AppShell(navigationShell: navigationShell)),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.home,
                pageBuilder: (context, state) => MeetifyyPage.of(
                  state,
                  Builder(
                    builder: (context) => HomeScreen(
                      onMenu: () => AppDrawerScope.maybeOf(context)?.open(),
                      onMenuPressDown: () => AppDrawerScope.maybeOf(context)?.warmUp(),
                    ),
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.campus,
                pageBuilder: (context, state) => MeetifyyPage.of(
                  state,
                  CampusScreen(
                    verifyMode: state.uri.queryParameters['verify'],
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.messages,
                pageBuilder: (context, state) => MeetifyyPage.of(
                  state,
                  const ConversationsScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.crew,
                pageBuilder: (context, state) => MeetifyyPage.of(
                  state,
                  CrewScreen(
                    initialTabQuery: state.uri.queryParameters['tab'],
                    initialViewQuery: state.uri.queryParameters['view'],
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.profile,
                pageBuilder: (context, state) => MeetifyyPage.of(
                  state,
                  ProfileScreen(
                    isTabRoot: true,
                    initialListTab: state.uri.queryParameters['tab'],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),

      // Pages above the tabs, each with its own chrome.
      GoRoute(
        path: Routes.search,
        pageBuilder: (context, state) {
          return MeetifyyPage.of(
            state,
            PageChrome(
              location: state.uri.path,
              child: SearchResultsScreen(
                initialQuery: state.uri.queryParameters['q'] ?? '',
                initialType: state.uri.queryParameters['type'] ?? 'all',
              ),
            ),
          );
        },
      ),
      GoRoute(
        path: Routes.saved,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const SavedScreen(),
          ),
        ),
      ),
      GoRoute(
        path: Routes.communities,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: CommunitiesScreen(
              initialTab: state.uri.queryParameters['tab'] ?? 'yours',
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.communitySearch,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: CommunitySearchScreen(
              initialQuery: state.uri.queryParameters['q'] ?? '',
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/communities/:id',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: CommunityDetailScreen(
              communityId: state.pathParameters['id'] ?? '',
            ),
          ),
        ),
      ),
      // Before `/messages/:first`, which would otherwise take the path.
      GoRoute(
        path: Routes.messageRequests,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const ConversationsScreen(requests: true),
          ),
        ),
      ),
      GoRoute(
        path: '/messages/:first',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: ChatScreen(
              firstParam: state.pathParameters['first'],
              queryParameters: state.uri.queryParameters,
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/messages/:first/:second',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: ChatScreen(
              firstParam: state.pathParameters['first'],
              secondParam: state.pathParameters['second'],
              queryParameters: state.uri.queryParameters,
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/g/:code',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: GroupInviteRouteScreen(
              code: state.pathParameters['code'] ?? '',
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/post/:id',
        pageBuilder: (context, state) {
          final rawFragment = state.uri.fragment;
          final highlightFromFragment = rawFragment.startsWith('comment-')
              ? rawFragment.substring('comment-'.length)
              : null;
          final highlightCommentId = state.uri.queryParameters['commentId'] ??
              highlightFromFragment;
          return MeetifyyPage.of(
            state,
            _PostRoute(
              location: state.uri.path,
              postId: state.pathParameters['id'] ?? '',
              highlightCommentId: highlightCommentId,
              commenting: PageOpen.dataOf(state.extra) == Routes.toComment,
            ),
          );
        },
      ),
      GoRoute(
        path: '/profile/:username',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: ProfileScreen(
              username: state.pathParameters['username'],
              initialListTab: state.uri.queryParameters['tab'],
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.notifications,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: NotificationsScreen(
              initialTab: state.uri.queryParameters['tab'] ?? 'all',
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.followRequests,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const FollowRequestsScreen(),
          ),
        ),
      ),
      GoRoute(
        path: Routes.campusDirectory,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const DirectoryScreen(),
          ),
        ),
      ),
      GoRoute(
        path: Routes.campusCommunities,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const CampusCommunitiesScreen(),
          ),
        ),
      ),
      GoRoute(
        path: Routes.campusEvents,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const CampusEventsScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/campus/events/:id',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: CampusEventDetailScreen(
              eventId: state.pathParameters['id'] ?? '',
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.confessions,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const ConfessionsScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/campus/confessions/:id',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: ConfessionsScreen(
              focusedConfessionId: state.pathParameters['id'],
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.crewSearch,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: CrewSearchScreen(
              initialQuery: state.uri.queryParameters['q'],
              initialTabQuery: state.uri.queryParameters['tab'],
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.crewCreate,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: CreateActivityScreen(
              defaultCollegeOnly:
                  state.uri.queryParameters['visibility'] == 'college',
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/crew/:id',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: ActivityDetailScreen(
              activityId: state.pathParameters['id'] ?? '',
            ),
          ),
        ),
      ),
      GoRoute(
        path: Routes.settings,
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: const SettingsScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/settings/:panel',
        pageBuilder: (context, state) => MeetifyyPage.of(
          state,
          PageChrome(
            location: state.uri.path,
            child: SettingsScreen(
              panelSlug: state.pathParameters['panel'],
              helpView: state.uri.queryParameters['view'],
            ),
          ),
        ),
      ),
    ];

/// /post/:id: the full post for a signed-in user; the public view of a shared
/// post otherwise (App.jsx PUBLIC_VIEW_ROUTES).
class _PostRoute extends ConsumerWidget {
  const _PostRoute({
    required this.location,
    required this.postId,
    this.highlightCommentId,
    this.commenting = false,
  });

  final String location;
  final String postId;
  final String? highlightCommentId;
  final bool commenting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(sessionStatusProvider) != SessionStatus.signedIn) {
      return PublicPostScreen(postId: postId);
    }
    return PageChrome(
      location: location,
      child: PostDetailScreen(
        postId: postId,
        highlightCommentId: highlightCommentId,
        commenting: commenting,
      ),
    );
  }
}

/// Unknown paths (App.jsx `*`): the not-found page over the whole screen, as
/// NotFoundState's cover is on a phone. Signed in, its button goes back, or to
/// the feed when nothing is beneath; signed out (PublicNotFound) it is light
/// and goes to the opening screen. Back does the same as the button.
class _NotFound extends ConsumerWidget {
  const _NotFound();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = GoRouter.of(context);
    final signedIn = ref.watch(sessionStatusProvider) == SessionStatus.signedIn;
    final home = signedIn ? Routes.home : Routes.opening;
    final page = PopScope(
      canPop: signedIn && router.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) router.go(home);
      },
      child: NotFoundState(
        actionLabel: signedIn ? 'Back to Home Feed' : 'Back to home',
        onAction: () => signedIn && router.canPop() ? router.pop() : router.go(home),
      ),
    );
    if (signedIn) return page;
    return MeetifyyTheme(data: MeetifyyThemeData.light, child: page);
  }
}
