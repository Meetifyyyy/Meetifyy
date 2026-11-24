import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/storage/local_flags.dart';

/// Mobile Storage & Privacy modal (`CookiePreferencesModal` in
/// `CookieBanner.jsx` when `IS_MOBILE_BUILD` is true).
Future<void> showStoragePrivacySheet(BuildContext context, WidgetRef ref) async {
  await showDragSheet<void>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    semanticLabel: 'How Meetifyy Uses Storage',
    builder: (sheetCtx) => _StoragePrivacyBody(
      onOpenPrivacy: () {
        DragSheet.of(sheetCtx).close(null);
        unawaited(context.openPage<void>('/privacy-policy'));
      },
      onGotIt: () {
        unawaited(ref.read(localFlagsProvider).writeString('meetifyy_consent', '1.1'));
        DragSheet.of(sheetCtx).close(null);
      },
    ),
  );
  // Mark consent acknowledged on any dismiss as Capacitor does.
  unawaited(ref.read(localFlagsProvider).writeString('meetifyy_consent', '1.1'));
}

class _StoragePrivacyBody extends StatefulWidget {
  const _StoragePrivacyBody({
    required this.onOpenPrivacy,
    required this.onGotIt,
  });

  final VoidCallback onOpenPrivacy;
  final VoidCallback onGotIt;

  @override
  State<_StoragePrivacyBody> createState() => _StoragePrivacyBodyState();
}

class _StoragePrivacyBodyState extends State<_StoragePrivacyBody> {
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()
    ..onTap = widget.onOpenPrivacy;

  @override
  void dispose() {
    _privacyTap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(MeetifyyIcons.cookie, size: 20, color: colors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'How Meetifyy Uses Storage',
                      style: MeetifyyFonts.interStyle(
                        size: 16.5,
                        weight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Essential storage only. No tracking.',
                      style: MeetifyyFonts.interStyle(
                        size: 12.6,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Semantics(
                button: true,
                label: 'Close storage information',
                child: Pressable(
                  onTap: () => DragSheet.of(context).close(null),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: MeetifyyIcon(MeetifyyIcons.x, size: 18, color: colors.textMuted),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Meetifyy stores data on your device to keep your account secure, remember preferences, and load faster. Meetifyy does not use advertising tracking. If something breaks, an anonymised error report (no message content, no screen recording) is sent to our error-monitoring service, tagged only with an internal account id.',
            style: MeetifyyFonts.interStyle(
              size: 13,
              height: 1.48,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 12),
          const _StorageCategory(
            icon: MeetifyyIcons.lock,
            title: 'Essential Authentication & Security',
            body:
                "Keeps you signed in using your device's secure keystore, protects your account, and supports password recovery.",
          ),
          const SizedBox(height: 8),
          const _StorageCategory(
            icon: MeetifyyIcons.shield,
            title: 'Functional Application Storage',
            body:
                'Remembers your preferences and settings to provide a more consistent experience.',
          ),
          const SizedBox(height: 8),
          const _StorageCategory(
            icon: MeetifyyIcons.refreshCw,
            title: 'Offline & Performance Storage',
            body:
                'Helps Meetifyy load faster, support offline features, and reduce unnecessary network requests.',
          ),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              style: MeetifyyFonts.interStyle(
                size: 12.5,
                height: 1.45,
                color: colors.textMuted,
              ),
              children: [
                const TextSpan(
                  text: 'Learn more about how we handle your data in our ',
                ),
                TextSpan(
                  text: 'Privacy Policy',
                  recognizer: _privacyTap,
                  style: MeetifyyFonts.interStyle(
                    size: 12.5,
                    weight: TypeScale.semibold,
                    color: colors.primary,
                  ),
                ),
                const TextSpan(text: '.'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Pressable(
                    onTap: widget.onOpenPrivacy,
                    child: Text(
                      'Privacy Policy',
                      style: MeetifyyFonts.interStyle(
                        size: 13.2,
                        weight: TypeScale.semibold,
                        color: colors.primary,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ActionButton(
                label: 'Got it',
                tone: ActionButtonTone.primary,
                onPressed: widget.onGotIt,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StorageCategory extends StatelessWidget {
  const _StorageCategory({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconPathData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: MeetifyyIcon(icon, size: 17, color: colors.textMain),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: MeetifyyFonts.interStyle(
                    size: 13.5,
                    weight: TypeScale.semibold,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: MeetifyyFonts.interStyle(
                    size: 12.5,
                    height: 1.45,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
