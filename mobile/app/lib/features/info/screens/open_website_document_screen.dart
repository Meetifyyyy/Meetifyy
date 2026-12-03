import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/router/routes.dart';
import '../../../core/config/app_config.dart';
import '../../../core/platform/url_launcher_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';
import '../../../core/system_ui/system_bars.dart';

/// Hands About, legal documents and the full help centre to the device browser on
/// `MEETIFYY_SITE_URL`, then steps back so the app returns to the calling
/// screen when the user comes back (`OpenLegalOnWebsite.jsx`).
///
/// If the system browser cannot be opened, displays a clean fallback card with
/// a retry button instead of stranding the user on a blank page.
class OpenWebsiteDocumentScreen extends ConsumerStatefulWidget {
  const OpenWebsiteDocumentScreen({
    super.key,
    required this.path,
    this.query = '',
  });

  final String path;
  final String query;

  static Uri buildWebsiteUri(Uri siteUrl, String path, {String query = ''}) {
    final base = siteUrl.toString().replaceAll(RegExp(r'/+$'), '');
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final cleanQuery = query.isEmpty ? '' : (query.startsWith('?') ? query : '?$query');
    return Uri.parse('$base$cleanPath$cleanQuery');
  }

  static String titleForPath(String path) => switch (path) {
        Routes.about => 'About Meetifyy',
        '/privacy-policy' => 'Privacy Policy',
        '/terms-and-conditions' => 'Terms of Service',
        '/community-guidelines' => 'Community Guidelines',
        '/cookie-policy' => 'Cookie Policy',
        '/help-and-support' => 'Help & Support',
        _ => 'Meetifyy',
      };

  @override
  ConsumerState<OpenWebsiteDocumentScreen> createState() => _OpenWebsiteDocumentScreenState();
}

class _OpenWebsiteDocumentScreenState extends ConsumerState<OpenWebsiteDocumentScreen> {
  bool _openedOnce = false;
  bool _failed = false;

  Uri get _targetUri => OpenWebsiteDocumentScreen.buildWebsiteUri(
        ref.read(appConfigProvider).siteUrl,
        widget.path,
        query: widget.query,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _openedOnce) return;
      _openedOnce = true;
      unawaited(_openExternal());
    });
  }

  Future<void> _openExternal() async {
    final launcher = ref.read(externalUrlLauncherProvider);
    final ok = await launcher(_targetUri, mode: LaunchMode.externalApplication);
    if (!mounted) return;
    if (ok) {
      _stepBack();
    } else {
      setState(() => _failed = true);
    }
  }

  void _stepBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
      return;
    }
    final signedIn = ref.read(sessionStatusProvider) == SessionStatus.signedIn;
    router.go(signedIn ? Routes.home : Routes.opening);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mq = MediaQuery.of(context);
    final title = OpenWebsiteDocumentScreen.titleForPath(widget.path);

    return SystemBarsRegion(
      dark: colors.isDark,
      child: Container(
        color: colors.surfaceScreen(mq.size.width),
        padding: EdgeInsets.only(top: mq.padding.top, bottom: mq.padding.bottom),
        child: !_failed
            ? const SizedBox.expand()
            : Column(
                children: [
                  SizedBox(
                    height: 56,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Pressable(
                            onTap: _stepBack,
                            semanticLabel: 'Go back',
                            pressedScale: 0.94,
                            pressedOpacity: 1,
                            child: SizedBox.square(
                              dimension: 40,
                              child: GlassSurface(
                                shape: GlassShape.circle,
                                child: Center(
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.chevronLeft,
                                    size: 20,
                                    color: colors.textMain,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.changaOneStyle(
                                size: 20.8,
                                letterSpacingEm: -0.01,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                          const SizedBox(width: 40),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: colors.bgSoft,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: MeetifyyIcon(
                                MeetifyyIcons.externalLink,
                                size: 22,
                                color: colors.primaryInk,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Opens in your browser',
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 17,
                                weight: TypeScale.semibold,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _targetUri.toString(),
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 13.5,
                                height: 1.5,
                                color: colors.textMuted,
                              ),
                            ),
                            const SizedBox(height: 20),
                            ActionButton(
                              label: 'Open on Meetifyy',
                              tone: ActionButtonTone.primary,
                              onPressed: () {
                                setState(() => _failed = false);
                                unawaited(_openExternal());
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
