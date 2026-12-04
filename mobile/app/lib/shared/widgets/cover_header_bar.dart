import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../icons/menu_lines_icon.dart';

/// The bar over a page's cover (a profile, a community): back, the title that
/// appears once the cover has folded into a header, and the menu.
///
/// The page shows it from its first frame, over its loading state too, and
/// keeps it (by a [GlobalKey]) when the content arrives: leaving and the menu
/// never wait for the server. The buttons are built once; only the title
/// follows the scroll.
class CoverHeaderBar extends StatelessWidget {
  const CoverHeaderBar({
    super.key,
    required this.onBack,
    required this.menuLabel,
    required this.menuChildren,
    this.menuButtonLabel,
    this.menuIconSize = 20,
    this.onDarkCover = false,
    this.scroll,
    this.pull,
    this.pinAt = 0,
    this.titleSpan = 40,
    this.title,
    this.onTitleTap,
  });

  static const double height = 56;

  final VoidCallback onBack;
  final String menuLabel;
  final String? menuButtonLabel;
  final List<Widget> menuChildren;
  final double menuIconSize;

  /// Over a picture: light icons whatever the theme.
  final bool onDarkCover;

  /// How far the page is scrolled and pulled down.
  final ValueListenable<double>? scroll;
  final ValueListenable<double>? pull;

  /// The scroll at which the cover has folded; the title fades in over the
  /// next [titleSpan].
  final double pinAt;
  final double titleSpan;
  final Widget? title;
  final VoidCallback? onTitleTap;

  static const ValueListenable<double> _zero = AlwaysStoppedAnimation<double>(0);

  @override
  Widget build(BuildContext context) {
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final iconColor = onDarkCover ? const Color(0xFFFFFFFF) : null;
    Widget button(IconPathData icon, double size) => GlassSurface(
          shape: GlassShape.circle,
          tone: GlassTone.translucent,
          child: SizedBox.square(
            dimension: 36,
            child: Center(child: MeetifyyIcon(icon, size: size, color: iconColor)),
          ),
        );

    final bar = Padding(
      padding: EdgeInsets.only(
        top: viewPadding.top,
        left: 12 + viewPadding.left,
        right: 12 + viewPadding.right,
      ),
      child: Row(
        children: [
          _themed(
            context,
            Pressable(onTap: onBack, semanticLabel: 'Go back', child: button(MeetifyyIcons.chevronLeft, 20)),
          ),
          const SizedBox(width: 10),
          Expanded(child: title == null ? const SizedBox.shrink() : _buildTitle()),
          const SizedBox(width: 10),
          PopoverMenuAnchor(
            semanticLabel: menuLabel,
            menuChildren: menuChildren,
            builder: (context, menu) => _themed(
              context,
              Pressable(
                onTap: menu.toggle,
                semanticLabel: menuButtonLabel ?? menuLabel,
                child: button(menuLinesIcon, menuIconSize),
              ),
            ),
          ),
        ],
      ),
    );
    return SizedBox(
      height: (viewPadding.top + height).roundToDouble(),
      child: ValueListenableBuilder<double>(
        valueListenable: pull ?? _zero,
        child: RepaintBoundary(child: bar),
        builder: (_, pulled, child) => Transform.translate(
          offset: Offset(0, -pulled.clamp(0.0, PullMetrics.maxPull)),
          child: child,
        ),
      ),
    );
  }

  Widget _themed(BuildContext context, Widget child) => MeetifyyTheme(
        data: onDarkCover ? MeetifyyThemeData.dark : MeetifyyTheme.of(context),
        child: child,
      );

  Widget _buildTitle() => ValueListenableBuilder<double>(
        valueListenable: scroll ?? _zero,
        child: title,
        builder: (_, offset, child) {
          final pinned = offset >= pinAt - 1.0;
          final opacity = ((offset - pinAt) / titleSpan).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: pinned ? HitTestBehavior.opaque : HitTestBehavior.translucent,
            onTap: pinned ? onTitleTap : null,
            child: IgnorePointer(
              ignoring: !pinned,
              child: Opacity(
                key: const ValueKey('cover-header-title'),
                opacity: opacity,
                child: Transform.translate(offset: Offset(0, (1 - opacity) * 6), child: child),
              ),
            ),
          );
        },
      );
}

/// Takes a scrolled page back to its top.
void scrollToTop(ScrollController controller) {
  if (!controller.hasClients) return;
  unawaited(
    controller.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic),
  );
}
