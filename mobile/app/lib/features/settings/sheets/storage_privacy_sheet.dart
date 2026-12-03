import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/storage/local_flags.dart';
import '../widgets/settings_primitives.dart';

/// Mobile Storage & Privacy modal (`CookiePreferencesModal` in
/// `CookieBanner.jsx` when `IS_MOBILE_BUILD` is true).
Future<void> showStoragePrivacySheet(BuildContext context, WidgetRef ref) async {
  // Read now: the screen may be gone by the time the modal closes.
  final flags = ref.read(localFlagsProvider);
  await showDragSheet<void>(
    context: context,
    centered: true,
    handle: false,
    drag: false,
    semanticLabel: 'How Meetifyy Uses Storage',
    // Close to the screen's edges on a phone: the text needs the width.
    style: DragSheetStyle(
      dialogPadding: const EdgeInsets.all(16),
      dialogMargin: (safe, keyboard) => EdgeInsets.fromLTRB(12, safe.top + 12, 12, safe.bottom + 12 + keyboard),
    ),
    builder: (sheetCtx) => _StoragePrivacyBody(
      onOpenPrivacy: () {
        DragSheet.of(sheetCtx).close(null);
        unawaited(context.openPage<void>('/privacy-policy'));
      },
      onGotIt: () => DragSheet.of(sheetCtx).close(null),
    ),
  );
  // Mark consent acknowledged on any dismiss as Capacitor does.
  unawaited(flags.writeString('meetifyy_consent', '1.1'));
}

/// Same wording and order as the website (`CookieBanner.jsx`).
const _categories = [
  (
    icon: MeetifyyIcons.lock,
    title: 'Sign-in & security',
    body: 'Keeps you signed in and protects your account.',
  ),
  (
    icon: MeetifyyIcons.shield,
    title: 'Preferences',
    body: 'Remembers your settings.',
  ),
  (
    icon: MeetifyyIcons.refreshCw,
    title: 'Offline & speed',
    body: 'Keeps recent content so the app loads faster.',
  ),
  (
    icon: MeetifyyIcons.info,
    title: 'Error reports',
    body: 'If something breaks, we get an anonymised report tagged with an internal account id. '
        'No messages, no screen recording.',
  ),
];

class _StoragePrivacyBody extends StatelessWidget {
  const _StoragePrivacyBody({
    required this.onOpenPrivacy,
    required this.onGotIt,
  });

  final VoidCallback onOpenPrivacy;
  final VoidCallback onGotIt;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'How Meetifyy Uses Storage',
                      style: MeetifyyFonts.interStyle(size: 17, weight: FontWeight.w700, color: colors.textMain),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Essential storage only. No advertising tracking.',
                      style: MeetifyyFonts.interStyle(size: 13, height: 1.4, color: colors.textMuted),
                    ),
                  ],
                ),
              ),
              Pressable(
                onTap: () => DragSheet.of(context).close(null),
                semanticLabel: 'Close storage information',
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: MeetifyyIcon(MeetifyyIcons.x, size: 18, color: colors.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(color: colors.bgSoft, borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, c) in _categories.indexed) ...[
                  if (i > 0) const SettingsRowDivider(),
                  _StorageCategory(icon: c.icon, title: c.title, body: c.body),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          ActionButton(label: 'Got it', onPressed: onGotIt),
          const SizedBox(height: 4),
          Center(
            child: Pressable(
              onTap: onOpenPrivacy,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  'Privacy Policy',
                  style: MeetifyyFonts.interStyle(size: 13, weight: TypeScale.semibold, color: colors.primaryInk),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StorageCategory extends StatelessWidget {
  const _StorageCategory({required this.icon, required this.title, required this.body});

  final IconPathData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MeetifyyIcon(icon, size: 18, color: colors.textMain),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: MeetifyyFonts.interStyle(size: 14, weight: TypeScale.semibold, color: colors.textMain),
                ),
                const SizedBox(height: 1),
                Text(body, style: MeetifyyFonts.interStyle(size: 12.5, height: 1.4, color: colors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
