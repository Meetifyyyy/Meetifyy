import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/system_ui/system_bars.dart';
import '../core/version/version_gate.dart';
import '../core/version/version_policy.dart';

/// The update gate over the whole app (mobile/UpdateGate.jsx), measured in
/// the shipped app (mobile/docs/reference/update-gate.md).
///
/// Below the minimum version the app is replaced by the "Time to update" wall
/// (nothing else runs, back leaves the app). Below the latest version a dark
/// banner offers the update until dismissed.
class UpdateGate extends ConsumerStatefulWidget {
  const UpdateGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends ConsumerState<UpdateGate> {
  bool _dismissed = false;

  Future<void> _openStore(Uri url) async {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final gate = ref.watch(versionGateProvider);
    final url = gate.updateUrl;
    void open() => unawaited(_openStore(url!));
    if (gate.verdict == VersionVerdict.blocked) return UpdateWall(onUpdate: url == null ? null : open);
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        if (gate.verdict == VersionVerdict.outdated && !_dismissed)
          UpdateBanner(onUpdate: url == null ? null : open, onDismiss: () => setState(() => _dismissed = true)),
      ],
    );
  }
}

/// "Time to update": the logo mark at `min(30 % of the width, 132)`, the
/// title, at most 34 characters of explanation, and the store button, centred.
///
/// In dark mode the web shows this wall white with pale grey text (its
/// colours fall back to light values the app never defines); here it follows
/// the dark theme (D-054).
class UpdateWall extends StatelessWidget {
  const UpdateWall({super.key, required this.onUpdate});

  /// Null when the server gave no store link.
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final media = MediaQuery.of(context);
    final dark = colors.isDark;
    final background = dark ? colors.surfaceScreenCompact : const Color(0xFFFDFDFD);
    final ink = dark ? colors.textMain : const Color(0xFF111827);
    final body = MeetifyyFonts.interStyle(size: 15.2, height: 1.5, color: colors.textMuted);
    // `max-width: 34ch`: 34 widths of the "0" glyph at the body size.
    final zero = TextPainter(
      text: TextSpan(text: '0', style: body),
      textDirection: TextDirection.ltr,
      textScaler: media.textScaler,
    )..layout();
    final measure = zero.width * 34;
    zero.dispose();
    final logo = (media.size.width * 0.3).clamp(76.0, 132.0);

    return SystemBarsRegion(
      dark: dark,
      child: ColoredBox(
        color: background,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: 'Time to update',
          child: Padding(
            // `2rem` above (the content is centred, so it clears the status
            // bar), `2rem` + the navigation inset below; never under the bar
            // when large text makes it scroll.
            padding: EdgeInsets.fromLTRB(24, math.max(32, media.padding.top), 24, 32 + media.padding.bottom),
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset('assets/images/brand/logo_mark.png', width: logo, height: logo, excludeFromSemantics: true),
                    const SizedBox(height: 16),
                    Semantics(
                      header: true,
                      child: Text(
                        'Time to update',
                        textAlign: TextAlign.center,
                        style: MeetifyyFonts.interStyle(size: 24, weight: FontWeight.w700, height: 29 / 24, letterSpacingEm: -0.01, color: ink),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: measure),
                      child: Text(
                        'This version of Meetifyy is no longer supported. Update to the latest version to carry on.',
                        textAlign: TextAlign.center,
                        style: body,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (onUpdate != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Pressable(
                          onTap: onUpdate,
                          pressedScale: 0.98,
                          pressedOpacity: 0.92,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(Radii.md)),
                            // As wide as its label (inline-flex), at least 48 tall.
                            child: Align(
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Text(
                                'Update Meetifyy',
                                style: MeetifyyFonts.interStyle(size: 16, weight: FontWeight.w600, color: const Color(0xFFFFFFFF)),
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: measure),
                        child: Text('Please update Meetifyy from your app store.', textAlign: TextAlign.center, style: body),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The "new version available" banner: 12 px from the sides, 72 px above the
/// bottom inset, `#111827` in both themes, radius 12.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.onUpdate, required this.onDismiss});

  final VoidCallback? onUpdate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final media = MediaQuery.of(context);
    const white = Color(0xFFFFFFFF);
    return Positioned(
      left: 12 + media.padding.left,
      right: 12 + media.padding.right,
      bottom: 72 + media.padding.bottom,
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14.4, 9.6, 8, 9.6),
          decoration: BoxDecoration(
            color: const Color(0xFF111827),
            borderRadius: BorderRadius.circular(Radii.md),
            boxShadow: [cssShadow(0, 6, 24, rgba(0, 0, 0, 0.18))],
          ),
          child: Row(
            children: [
              Expanded(
                child: Text('A new version of Meetifyy is available.', style: MeetifyyFonts.interStyle(size: 14, color: white)),
              ),
              if (onUpdate != null) ...[
                const SizedBox(width: 8),
                Pressable(
                  onTap: onUpdate,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 13.6),
                    decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(Radii.sm)),
                    child: Align(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text('Update', style: MeetifyyFonts.interStyle(size: 14, weight: FontWeight.w600, color: white)),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Pressable(
                onTap: onDismiss,
                semanticLabel: 'Dismiss',
                child: SizedBox.square(
                  dimension: 40,
                  child: Center(
                    child: ExcludeSemantics(
                      child: Text('×', style: MeetifyyFonts.interStyle(size: 20, height: 1, color: white), textScaler: TextScaler.noScaling),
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
