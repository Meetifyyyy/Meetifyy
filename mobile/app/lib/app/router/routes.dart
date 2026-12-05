/// The app's paths, identical to the website's (App.jsx), so App Links, push
/// intents and in-app links resolve unchanged.
abstract final class Routes {
  // Signed out only (PublicRoute): a signed-in user is sent to /home.
  static const opening = '/';
  static const login = '/login';
  static const signup = '/signup';
  static const forgotPassword = '/forgot-password';

  // Reachable signed in or out (StaticRoute).
  static const about = '/about';

  /// Website pages the app hands to the browser (OpenLegalOnWebsite.jsx).
  static const websiteDocuments = [
    about,
    '/privacy-policy',
    '/terms-and-conditions',
    '/community-guidelines',
    '/cookie-policy',
    '/help-and-support',
  ];

  // The five tabs, in bottom-nav order.
  static const home = '/home';
  static const campus = '/campus';
  static const messages = '/messages';
  static const messageRequests = '/messages/requests';
  static const crew = '/crew';

  /// The Profile tab: the signed-in user's own profile.
  static const profile = '/profile';

  static const tabRoots = [home, campus, messages, crew, profile];

  static const search = '/search';
  static const saved = '/saved';
  static const communities = '/communities';
  static const communitySearch = '/communities/search';
  static const notifications = '/notifications';
  static const followRequests = '/notifications/follow-requests';
  static const campusDirectory = '/campus/directory';
  static const campusCommunities = '/campus/communities';
  static const campusEvents = '/campus/events';
  static const confessions = '/campus/confessions';
  static const crewSearch = '/crew/search';
  static const crewCreate = '/crew/create';
  static const settings = '/settings';

  /// The Component Lab, in development builds only (`devToolsProvider`).
  static const devLab = '/dev/lab';

  /// Page data for a post opened by its Comment button.
  static const toComment = 'comment';
  static String post(String id) => '/post/${_segment(id)}';
  static String userProfile(String username) => '/profile/${_segment(username)}';
  static String community(String id) => '/communities/${_segment(id)}';
  static String chat(String first, [String? second]) =>
      second == null ? '/messages/${_segment(first)}' : '/messages/${_segment(first)}/${_segment(second)}';
  static String groupInvite(String code) => '/g/${_segment(code)}';
  static String campusEvent(String id) => '/campus/events/${_segment(id)}';
  static String confession(String id) => '/campus/confessions/${_segment(id)}';
  static String activity(String id) => '/crew/${_segment(id)}';
  static String settingsPanel(String panel) => '/settings/${_segment(panel)}';

  static String _segment(String value) => Uri.encodeComponent(value);

  static const _publicOnly = {opening, login, signup, forgotPassword};

  /// Paths only a signed-out user sees.
  static bool isPublicOnly(String path) => _publicOnly.contains(path);

  /// Paths shown whether signed in or not.
  static bool isStatic(String path) => websiteDocuments.contains(path);

  /// Paths a signed-out user may view without being sent to the opening
  /// screen (App.jsx PUBLIC_VIEW_ROUTES: a shared post).
  static bool isPublicView(String path) => _post.hasMatch(path);

  /// Links somebody was sent: finishing the introduction opens them.
  static bool isSharedLink(String path) => _post.hasMatch(path) || _group.hasMatch(path);

  static final _post = RegExp(r'^/post/[^/]+$');
  static final _group = RegExp(r'^/g/[^/]+$');

  /// Every path the app answers (App.jsx's route table; isKnownAppRoute).
  static final List<RegExp> _known = [
    RegExp(r'^/$'),
    RegExp(r'^/(login|signup|forgot-password|about)$'),
    RegExp(r'^/(privacy-policy|terms-and-conditions|community-guidelines|cookie-policy|help-and-support)$'),
    RegExp(r'^/(home|search|saved|notifications|notifications/follow-requests)$'),
    RegExp(r'^/communities(/search|/[^/]+)?$'),
    RegExp(r'^/messages(/[^/]+){0,2}$'),
    RegExp(r'^/g/[^/]+$'),
    RegExp(r'^/post/[^/]+$'),
    RegExp(r'^/profile(/[^/]+)?$'),
    RegExp(r'^/settings(/[^/]+)?$'),
    RegExp(r'^/campus(/directory|/communities|/events|/events/[^/]+|/confessions|/confessions/[^/]+)?$'),
    RegExp(r'^/crew(/search|/create|/[^/]+)?$'),
  ];

  static bool isKnown(String path) => _known.any((pattern) => pattern.hasMatch(path));

  /// Old or short paths and where they lead (App.jsx redirects,
  /// LegacyPathRedirect for /inbox/*). Null when [path] is not an alias.
  static String? aliasOf(String path) {
    switch (path) {
      case '/terms':
        return '/terms-and-conditions';
      case '/support' || '/help' || '/contact':
        return '/help-and-support';
    }
    if (path == '/inbox') return messages;
    if (path.startsWith('/inbox/')) return '$messages${path.substring('/inbox'.length)}';
    return null;
  }

  /// `/home/` → `/home` (the web's normalisePathname); the root stays `/`.
  static String normalise(String path) {
    if (path.isEmpty) return opening;
    var p = path;
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  /// Which bottom-nav tab [path] lights up, or -1 (BottomNav.jsx tabIndexFor):
  /// any /campus, /messages, /crew or /profile path lights its tab, someone
  /// else's profile included.
  /// Where back goes from [path] when nothing is beneath it (a deep link or a
  /// notification opened it): each page's `goBack(fallback)` in the web
  /// (useSmartNavigation), which replaces the page without motion.
  static String backFallbackFor(String path) {
    final p = normalise(path);
    if (p.startsWith('$campus/')) return campus;
    if (p.startsWith('$crew/')) return crew;
    if (p.startsWith('$communities/')) return communities;
    if (p.startsWith('$messages/')) return messages;
    if (p.startsWith('$settings/')) return settings;
    if (p == login || p == signup || p == forgotPassword) return opening;
    return home;
  }

  static int tabIndexFor(String path) {
    if (path == home) return 0;
    if (path.startsWith(campus)) return 1;
    if (path.startsWith(messages)) return 2;
    if (path.startsWith(crew)) return 3;
    if (path.startsWith(profile)) return 4;
    return -1;
  }

  /// Whether a conversation is open (the bottom nav hides).
  static bool isChatOpen(String path) => path.startsWith('$messages/') && path.length > '$messages/'.length;

  /// Routes that omit the phone bottom navigation bar completely
  /// (`DashboardLayoutWrapper.jsx` `removeBottomNav`: conversations,
  /// `/post/:id` where `ReplyDock` owns the bottom edge, `/search`, and
  /// `/notifications*`).
  static bool hidesBottomNav(String path) {
    final p = normalise(path);
    return isChatOpen(p) ||
        isPublicView(p) ||
        p == communitySearch ||
        p.startsWith('$communities/') ||
        (p.startsWith('$campusEvents/') && p.length > '$campusEvents/'.length) ||
        (p.startsWith('$crew/') && p.length > '$crew/'.length) ||
        p == notifications ||
        p == followRequests ||
        p == search ||
        p == settings ||
        p.startsWith('$settings/');
  }
}
