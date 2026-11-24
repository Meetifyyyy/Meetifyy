import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/router/routes.dart';
import '../../../core/platform/url_launcher_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';
import '../../../core/system_ui/system_bars.dart';

/// Static About Meetifyy page (`AboutPage.jsx` + `StaticDocLayout.jsx` in mobile
/// mode).
///
/// Reachable signed in or signed out. Matches Capacitor's `useForceLightTheme()`
/// by pinning the page surface and system bars to light while open, restoring
/// the user's active theme automatically on leave.
class AboutScreen extends ConsumerStatefulWidget {
  const AboutScreen({super.key});

  @override
  ConsumerState<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends ConsumerState<AboutScreen> {
  static const _bg = Color(0xFFFFFFFF);
  static const _border = Color(0xFFE7E5E4);
  static const _heading = Color(0xFF0C0A09);
  static const _body = Color(0xFF44403C);
  static const _accent = Color(0xFFEA580C);

  late final TapGestureRecognizer _contactTap = TapGestureRecognizer()
    ..onTap = () => _launchEmail('contact@meetifyy.app');
  late final TapGestureRecognizer _supportTap = TapGestureRecognizer()
    ..onTap = () => _launchEmail('support@meetifyy.app');

  @override
  void dispose() {
    _contactTap.dispose();
    _supportTap.dispose();
    super.dispose();
  }

  void _launchEmail(String address) {
    final launcher = ref.read(externalUrlLauncherProvider);
    unawaited(
      launcher(
        Uri(scheme: 'mailto', path: address),
        mode: LaunchMode.externalApplication,
      ),
    );
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
      return;
    }
    final signedIn = ref.read(sessionStatusProvider) == SessionStatus.signedIn;
    router.go(signedIn ? Routes.settings : Routes.opening);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final topInset = mq.padding.top;
    final bottomInset = mq.padding.bottom;

    return MeetifyyTheme(
      data: MeetifyyThemeData.light,
      child: SystemBarsRegion(
        dark: false,
        child: Container(
          color: _bg,
          child: Column(
            children: [
              Container(
                padding: EdgeInsets.only(top: topInset, left: 16, right: 16),
                height: topInset + 56,
                decoration: const BoxDecoration(
                  color: _bg,
                  border: Border(bottom: BorderSide(color: _border)),
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Go back',
                      pressedScale: 0.94,
                      pressedOpacity: 1,
                      child: const SizedBox.square(
                        dimension: 40,
                        child: GlassSurface(
                          shape: GlassShape.circle,
                          child: Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.chevronLeft,
                              size: 20,
                              color: _heading,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'About Meetifyy',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.changaOneStyle(
                          size: 20.8,
                          letterSpacingEm: -0.01,
                          color: _heading,
                        ),
                      ),
                    ),
                    const SizedBox(width: 40),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, 24, 20, bottomInset + 48),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            'ABOUT MEETIFYY',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.changaOneStyle(
                              size: 36,
                              height: 1.08,
                              letterSpacingEm: -0.01,
                              color: _heading,
                            ),
                          ),
                          const SizedBox(height: 16),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Text(
                              "Meetifyy is a student-first platform built to help college students find their people: whether that's a study partner, a hackathon team, a club, or just someone who shares the same niche interest.",
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 15.5,
                                weight: TypeScale.medium,
                                height: 1.65,
                                color: _body,
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: Semantics(
                              image: true,
                              label: 'Students connecting on Meetifyy',
                              child: Image.asset(
                                'assets/images/info/about_hero.webp',
                                width: double.infinity,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                          const SizedBox(height: 36),
                          const _AboutSection(
                            emoji: '🎓',
                            title: "What You'll Find Here",
                            body:
                                'Communities organized around courses, clubs, and shared interests. Campus events you can discover and RSVP to. Crew activities where you can find collaborators for projects and hackathons. And direct messaging to actually connect with the people you meet.',
                          ),
                          const _AboutSection(
                            emoji: '🚀',
                            title: 'Why We Built This',
                            body:
                                "College is one of the best times to meet people who shape how you think and what you do next. But between classes, different schedules, and the sheer size of most campuses, it's genuinely hard to find your community. Meetifyy tries to make that easier.",
                          ),
                          const _AboutSection(
                            emoji: '💡',
                            title: 'Built for Real Connections',
                            body:
                                'Meetifyy is organized around campus life and real-world activities rather than follower counts and viral content. The goal is to connect you with people at your college who actually share your goals, not to keep you scrolling.',
                          ),
                          const _AboutSection(
                            emoji: '❤️',
                            title: 'What We Care About',
                            body:
                                "Community over metrics. An environment where every student feels welcome. Honest connections rather than performative ones. And a platform that respects your privacy and doesn't make money from your attention.",
                          ),
                          const _AboutSection(
                            emoji: '✨',
                            title: 'Join the Community',
                            body:
                                "Whether you're in your first week or your final semester, Meetifyy is a good place to start.",
                            highlight:
                                "College is more than a degree. It's about the people you meet along the way.",
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Column(
                              children: [
                                Text(
                                  '✉️',
                                  style: TextStyle(
                                    fontSize: 32,
                                    fontFamilyFallback: MeetifyyFonts.emojiFallback,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Get in Touch',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.changaOneStyle(
                                    size: 24,
                                    height: 1.2,
                                    color: _heading,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 520),
                                  child: Text.rich(
                                    TextSpan(
                                      style: MeetifyyFonts.interStyle(
                                        size: 15,
                                        height: 1.65,
                                        color: _body,
                                      ),
                                      children: [
                                        const TextSpan(
                                          text: 'For partnerships, colleges, press or anything else, write to ',
                                        ),
                                        TextSpan(
                                          text: 'contact@meetifyy.app',
                                          recognizer: _contactTap,
                                          style: MeetifyyFonts.interStyle(
                                            size: 15,
                                            weight: TypeScale.semibold,
                                            color: _accent,
                                          ),
                                        ),
                                        const TextSpan(
                                          text: '. Need help with your account? Reach support at ',
                                        ),
                                        TextSpan(
                                          text: 'support@meetifyy.app',
                                          recognizer: _supportTap,
                                          style: MeetifyyFonts.interStyle(
                                            size: 15,
                                            weight: TypeScale.semibold,
                                            color: _accent,
                                          ),
                                        ),
                                        const TextSpan(text: '.'),
                                      ],
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AboutSection extends StatelessWidget {
  const _AboutSection({
    required this.emoji,
    required this.title,
    required this.body,
    this.highlight,
  });

  final String emoji;
  final String title;
  final String body;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 36),
      child: Column(
        children: [
          Text(
            emoji,
            style: TextStyle(
              fontSize: 32,
              fontFamilyFallback: MeetifyyFonts.emojiFallback,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.changaOneStyle(
              size: 24,
              height: 1.2,
              color: const Color(0xFF0C0A09),
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(
              body,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 15,
                height: 1.65,
                color: const Color(0xFF44403C),
              ),
            ),
          ),
          if (highlight != null) ...[
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Text(
                highlight!,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 15.5,
                  weight: TypeScale.semibold,
                  height: 1.55,
                  color: const Color(0xFFEA580C),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
