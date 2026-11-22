import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/dev/dev_tools.dart';
import '../../core/session/redirect_intent.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';
import '../../core/session/signup_in_progress.dart';
import '../../features/auth/auth.dart';
import '../../features/dev_lab/dev_lab.dart';
import '../../features/feed/feed.dart';
import '../../features/posts/posts.dart';
import '../../features/profile/profile.dart';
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
        takeIntent: intent.take,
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
      _bare(Routes.about, 'About', 'The static About page.', 'P11'),
      for (final path in Routes.websiteDocuments)
        _bare(path, _documentTitle(path), 'Hands this document to the browser on the website.', 'P11'),

      // The five tabs.
      StatefulShellRoute.indexedStack(
        pageBuilder: (context, state, navigationShell) =>
            MeetifyyPage.of(state, AppShell(navigationShell: navigationShell)),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.home,
                pageBuilder: (context, state) => MeetifyyPage.of(
                  state,
                  Builder(builder: (context) => HomeScreen(onMenu: () => AppDrawerScope.maybeOf(context)?.open())),
                ),
              ),
            ],
          ),
          _tab(Routes.campus, 'Campus', 'Hub with Directory, Communities, Events and Confessions.', 'P9'),
          _tab(Routes.messages, 'Messages', 'Direct and group conversations, pinned, muted and unread.', 'P6'),
          _tab(Routes.crew, 'Find your crew', 'Activity tabs and cards, Instant Match card.', 'P10'),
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
      _page(Routes.search, 'Search', 'Results across people, posts, communities and activities; trending hashtags.', 'P7'),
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
      _page(Routes.communities, 'Communities', 'Yours and Explore tabs, join and request.', 'P8'),
      _page(Routes.communitySearch, 'Community search', 'Search communities.', 'P8'),
      _page('/communities/:id', 'Community', 'Cover, collapsing header, join state, posts, about, members, admin.', 'P8'),
      _page('/messages/:first', 'Chat', 'Conversation history, composer, voice, reactions and replies.', 'P6'),
      _page('/messages/:first/:second', 'Chat', 'Conversation history, composer, voice, reactions and replies.', 'P6'),
      _page('/g/:code', 'Group invite', 'Group preview with join or request to join.', 'P6'),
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
      _page(Routes.notifications, 'Notifications', 'All and Invitations tabs, grouped by day, follow requests.', 'P7'),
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
      _page(Routes.campusDirectory, 'Directory', 'Search and filters over your campus.', 'P9'),
      _page(Routes.campusCommunities, 'Campus communities', 'Communities at your college.', 'P9'),
      _page(Routes.campusEvents, 'Campus events', 'Upcoming and past events.', 'P9'),
      _page('/campus/events/:id', 'Event', 'Event details.', 'P9'),
      _page(Routes.confessions, 'Confessions', 'Anonymous deck, reactions and composer.', 'P9'),
      _page('/campus/confessions/:id', 'Confession', 'One confession in the deck.', 'P9'),
      _page(Routes.crewSearch, 'Crew search', 'Search activities.', 'P10'),
      _page(Routes.crewCreate, 'Create activity', 'Type, title, cover, time, place, capacity, visibility, invites.', 'P10'),
      _page('/crew/:id', 'Activity', 'Details, RSVP, attendees and discussion.', 'P10'),
      _page(Routes.settings, 'Settings', 'Account, privacy, notifications, help and log out.', 'P11'),
      _page('/settings/:panel', 'Settings', 'A settings panel.', 'P11'),
    ];

/// A full-screen page with no chrome (signed-out and static pages).
GoRoute _bare(String path, String title, String missing, String phase) => GoRoute(
      path: path,
      pageBuilder: (context, state) => MeetifyyPage.of(
        state,
        PlaceholderScreen(title: title, location: state.uri.path, missing: missing, phase: phase),
      ),
    );

/// A tab root; the shell draws its chrome.
StatefulShellBranch _tab(String path, String title, String missing, String phase) => StatefulShellBranch(
      routes: [
        GoRoute(
          path: path,
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            PlaceholderScreen(title: title, location: state.uri.path, missing: missing, phase: phase),
          ),
        ),
      ],
    );

/// A page pushed above the tabs, carrying its own chrome (D-045).
GoRoute _page(String path, String title, String missing, String phase) => GoRoute(
      path: path,
      pageBuilder: (context, state) => MeetifyyPage.of(
        state,
        PageChrome(
          location: state.uri.path,
          child: PlaceholderScreen(title: title, location: state.uri.path, missing: missing, phase: phase),
        ),
      ),
    );

String _documentTitle(String path) => switch (path) {
      '/privacy-policy' => 'Privacy policy',
      '/terms-and-conditions' => 'Terms and conditions',
      '/community-guidelines' => 'Community guidelines',
      '/cookie-policy' => 'Cookie policy',
      _ => 'Help and support',
    };

/// /post/:id: the full post for a signed-in user; the public view of a shared
/// post otherwise (App.jsx PUBLIC_VIEW_ROUTES).
class _PostRoute extends ConsumerWidget {
  const _PostRoute({
    required this.location,
    required this.postId,
    this.highlightCommentId,
  });

  final String location;
  final String postId;
  final String? highlightCommentId;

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
