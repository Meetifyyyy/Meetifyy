import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../widgets/user_avatar.dart';

/// The frame and parts of every "pick people, then one button" sheet: the
/// share sheet, Forward, the group invite and the activity invite.
///
/// The website draws all four from one stylesheet (`ShareSheet.module.css`,
/// with `ShareTargets.module.css` for the row of destinations); this is that
/// stylesheet, once. Values are in CSS px = logical px (root font 16 px).

/// The sheet's corner (`border-radius: 28px 28px 0 0`).
const double sharePickerRadius = 28;

/// The grid's avatars (`--share-avatar-size`).
const double sharePickerAvatar = 60;

/// The picked ring around an avatar: a [selectionRingGap] of page colour
/// between the avatar and a [selectionRingWidth] primary ring. Shared by the
/// share, invite and new-message pickers so all three read the same.
const double selectionRingGap = 2.5;
const double selectionRingWidth = 2;

/// The picked ring as box shadows: ShareSheet.module.css `0 0 0 2.5px bg-white,
/// 0 0 0 4.5px primary` (CSS paints its first shadow on top).
///
/// Shadows paint in list order, so the ring goes first and the gap is painted
/// over its inner part; the other way round the ring covered the gap and
/// touched the avatar (seen on the I2208, 2026-11-25).
List<BoxShadow> selectionRingShadows(MeetifyyColors colors) => [
  BoxShadow(color: colors.primaryInk, spreadRadius: selectionRingGap + selectionRingWidth),
  BoxShadow(color: colors.bgWhite, spreadRadius: selectionRingGap),
];

/// One person or chat in the grid.
@immutable
class SharePickerPerson {
  const SharePickerPerson({
    required this.key,
    required this.label,
    this.avatar,
    this.group = false,
    this.stateLabel,
    this.stateFailed = false,
    this.disabled = false,
  });

  final String key;
  final String label;
  final String? avatar;

  /// Groups draw as a rounded square, and so does their selection ring.
  final bool group;

  /// The line under the name (`Sent`, `Not sent`, `Joined`, ...).
  final String? stateLabel;
  final bool stateFailed;

  /// Shown dimmed and not tappable (`.personDisabled`).
  final bool disabled;
}

/// Shows [builder] as the picker sheet: the same sheet as every other, with
/// the share sheet's own corners, padding and handle spacing.
///
/// Handle 8 px from the top (`margin: 8px 0 6px`) and the body 8 px below the
/// header's 4 px, so the search starts 48 px down; the sides are 12 px; the
/// bottom is 8 px plus the navigation bar the keyboard does not cover
/// (`.footer`).
Future<T?> showSharePickerSheet<T>({
  required BuildContext context,
  required String semanticLabel,
  required WidgetBuilder builder,
  bool dismissible = true,
  bool Function()? canDismiss,
}) {
  return showDragSheet<T>(
    context: context,
    semanticLabel: semanticLabel,
    scrollable: false,
    dismissible: dismissible,
    canDismiss: canDismiss,
    style: const DragSheetStyle(
      // 8 px above the handle: the sheet's top padding less the 12 px the
      // handle is raised by.
      padding: EdgeInsets.fromLTRB(12, 20, 12, 0),
      bottomPadding: 8,
      topRadius: sharePickerRadius,
      dialogRadius: sharePickerRadius,
      dialogPadding: EdgeInsets.fromLTRB(12, 16, 12, 8),
    ),
    builder: builder,
  );
}

/// The picker's size: `min(78dvh, space above the keyboard)` on a phone,
/// `min(640px, 86vh)` as a dialog (`.sheet`). The content below the handle is
/// laid out in it: search, the grid (which takes what is left) and the footer.
class SharePickerFrame extends StatelessWidget {
  const SharePickerFrame({
    super.key,
    required this.child,
    this.onClose,
    this.title,
  });

  /// A visible title (the activity invite's "Invite friends"); the share and
  /// group sheets have none, only a name for screen readers.
  final String? title;

  final Widget child;

  /// The dialog's close button (a phone closes by dragging, the dim or Back).
  final VoidCallback? onClose;

  /// The handle strip (8 above, 22, 8 below) as the sheet lays it out.
  static const double _handleBlock = 8 + 22 + 8;

  /// The search starts 48 px down: 4 px header padding and 8 px body padding
  /// after the handle's 6 px margin, of which the sheet's own gap has 8.
  static const double _searchOffset = 10;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dialog = size.width >= LayoutTokens.compactMaxWidth;
    final view = View.of(context);
    final navigationBar = view.viewPadding.bottom / view.devicePixelRatio;
    final keyboard = KeyboardInset.of(context);
    final standing = math.max(0.0, navigationBar - keyboard);

    return LayoutBuilder(
      builder: (context, constraints) {
        final double wanted;
        if (dialog) {
          wanted = math.min(640.0, size.height * 0.86) - 16 - 8;
        } else {
          wanted = size.height * 0.78 - _handleBlock - 8 - standing;
        }
        final height = constraints.hasBoundedHeight
            ? math.min(wanted, constraints.maxHeight)
            : wanted;
        final title = this.title;
        Widget body = child;
        if (title != null) {
          // The header row is 40 px and 4 px of padding, the body 8 more; the
          // sheet's own gap already has 2 px of the row.
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: dialog ? 40 : 38,
                child: Center(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 16.32,
                      weight: FontWeight.w700,
                      letterSpacingEm: -0.01,
                      color: context.colors.textMain,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(child: child),
            ],
          );
        }
        final closeTop = title != null ? 2.0 : 3.0;
        return SizedBox(
          height: math.max(0, height),
          child: _SharePickerLayout(
            dialog: dialog,
            titled: title != null,
            child: Padding(
              padding: EdgeInsets.only(
                top: dialog || title != null ? 0 : _searchOffset,
              ),
              child: dialog && onClose != null
                  ? Stack(
                      children: [
                        Positioned.fill(child: body),
                        Positioned(
                          top: closeTop,
                          right: 0,
                          child: SharePickerCloseButton(onTap: onClose!),
                        ),
                      ],
                    )
                  : body,
            ),
          ),
        );
      },
    );
  }
}

class _SharePickerLayout extends InheritedWidget {
  const _SharePickerLayout({
    required this.dialog,
    required this.titled,
    required super.child,
  });

  final bool dialog;

  /// The close button is in the title row, not beside the search.
  final bool titled;

  static bool dialogOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_SharePickerLayout>()
          ?.searchSharesRow ??
      false;

  bool get searchSharesRow => dialog && !titled;

  @override
  bool updateShouldNotify(_SharePickerLayout old) =>
      dialog != old.dialog || titled != old.titled;
}

/// The ✕ that sits at the end of the search row when the picker is a dialog
/// (`.closeBtn`, 36 px, `--color-bg-soft`).
class SharePickerCloseButton extends StatelessWidget {
  const SharePickerCloseButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Close',
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.bgSoft, shape: BoxShape.circle),
        child: SizedBox.square(
          dimension: 36,
          child: Center(
            child: MeetifyyIcon(
              MeetifyyIcons.x,
              size: 20,
              color: colors.textMain,
              strokeWidth: 2.2,
            ),
          ),
        ),
      ),
    );
  }
}

/// Chromium's default `::placeholder` colour, which the website's inputs use.
const Color _placeholder = Color(0xFF757575);

/// The pill search (`.search`): 42 px, bg-soft, a 18 px magnifier in the muted
/// text colour and a 2 px primary ring at 35 % while it has focus.
class SharePickerSearch extends StatefulWidget {
  const SharePickerSearch({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    this.semanticLabel = 'Search',
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final String semanticLabel;

  @override
  State<SharePickerSearch> createState() => _SharePickerSearchState();
}

class _SharePickerSearchState extends State<SharePickerSearch> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(SharePickerSearch old) {
    super.didUpdateWidget(old);
    if (!identical(old.focusNode, widget.focusNode)) {
      old.focusNode.removeListener(_onFocus);
      widget.focusNode.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dialog = _SharePickerLayout.dialogOf(context);
    final focused = widget.focusNode.hasFocus;
    return Padding(
      // The dialog's ✕ takes the end of the row (`margin-right: 44px`).
      padding: EdgeInsets.only(right: dialog ? 44 : 0, bottom: 14),
      child: Semantics(
        textField: true,
        label: widget.semanticLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.focusNode.requestFocus,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(Radii.full),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: colors.primaryInk.withValues(alpha: 0.35),
                        spreadRadius: 2,
                      ),
                    ]
                  : const <BoxShadow>[],
            ),
            child: SizedBox(
              height: 42,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    MeetifyyIcon(
                      MeetifyyIcons.search,
                      size: 18,
                      color: colors.textMuted,
                      strokeWidth: 2,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: widget.controller,
                            builder: (context, value, _) => value.text.isEmpty
                                ? IgnorePointer(
                                    child: Text(
                                      'Search',
                                      maxLines: 1,
                                      style: MeetifyyFonts.interStyle(
                                        size: 15.2,
                                        color: _placeholder,
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          EditableText(
                            controller: widget.controller,
                            focusNode: widget.focusNode,
                            maxLines: 1,
                            textInputAction: TextInputAction.search,
                            onChanged: widget.onChanged,
                            onSubmitted: (_) => widget.focusNode.unfocus(),
                            style: MeetifyyFonts.interStyle(
                              size: 15.2,
                              color: colors.textMain,
                            ),
                            cursorColor: colors.primaryInk,
                            backgroundCursorColor: colors.primaryInk,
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
      ),
    );
  }
}

/// The people grid (`.grid`): four columns, 18 px between rows and 8 between
/// columns, 4 px above and 16 below, scrolling by itself and showing no bar.
/// [message] is what shows instead when there is nobody (`.empty`).
///
/// Rows, not a fixed-height grid: a row grows by the line under a name
/// (`Sent`, `Joined`) as the website's does, and only the rows on screen are
/// built.
class SharePickerGrid extends StatelessWidget {
  const SharePickerGrid({
    super.key,
    required this.people,
    required this.selected,
    required this.onToggle,
    this.busy = false,
    this.message,
    this.trailing,
  });

  final List<SharePickerPerson> people;
  final Set<String> selected;
  final ValueChanged<SharePickerPerson> onToggle;

  /// Taps are ignored while the sends are in flight (`disabled`).
  final bool busy;

  /// Shown, centred, when [people] is empty.
  final Widget? message;

  /// After the last row (a "Show more" link).
  final Widget? trailing;

  static const int columns = 4;

  @override
  Widget build(BuildContext context) {
    final rows = (people.length + columns - 1) ~/ columns;
    return CustomScrollView(
      physics: const ClampingScrollPhysics(),
      slivers: [
        // Room for the picked ring (4.5 px) above the first row.
        const SliverToBoxAdapter(child: SizedBox(height: 5)),
        if (people.isEmpty && message != null)
          SliverToBoxAdapter(child: message)
        else
          SliverList.builder(
            itemCount: rows,
            itemBuilder: (context, row) {
              return Padding(
                padding: EdgeInsets.only(top: row == 0 ? 0 : 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var column = 0; column < columns; column++) ...[
                      if (column > 0) const SizedBox(width: 8),
                      Expanded(
                        child: row * columns + column < people.length
                            ? _PersonTile(
                                person: people[row * columns + column],
                                picked: selected.contains(
                                  people[row * columns + column].key,
                                ),
                                enabled: !busy,
                                onTap: onToggle,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        if (trailing != null)
          SliverToBoxAdapter(child: Center(child: trailing)),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}

/// A line that stands in for the grid (`.empty`): 14.4 px, muted, centred,
/// 24 px above and below.
class SharePickerMessage extends StatelessWidget {
  const SharePickerMessage(this.text, {super.key, this.action});

  final String text;

  /// A text button after the sentence (Retry).
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = MeetifyyFonts.interStyle(size: 14.4, color: colors.textMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Text.rich(
        TextSpan(
          text: text,
          style: style,
          children: [
            if (action != null) ...[
              const TextSpan(text: ' '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: action!,
              ),
            ],
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// An inline text button (`.linkBtn`): primary, semibold, no box.
class SharePickerLink extends StatelessWidget {
  const SharePickerLink({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Text(
        label,
        style: MeetifyyFonts.interStyle(
          size: 14.4,
          weight: FontWeight.w600,
          color: colors.primaryInk,
        ),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({
    required this.person,
    required this.picked,
    required this.enabled,
    required this.onTap,
  });

  final SharePickerPerson person;
  final bool picked;
  final bool enabled;
  final ValueChanged<SharePickerPerson> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final interactive = enabled && !person.disabled;
    // A group's ring follows its rounded square (24 % of its size).
    final ringRadius = person.group
        ? BorderRadius.circular(sharePickerAvatar * 0.24)
        : null;
    return Pressable(
      onTap: interactive ? () => onTap(person) : null,
      semanticLabel: person.label,
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) => Semantics(
        selected: picked,
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // `.person:active .avatarWrap { transform: scale(0.95) }`
              AnimatedScale(
                scale: pressed && interactive ? 0.95 : 1,
                duration: const Duration(milliseconds: 160),
                curve: Motion.ease,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Opacity(
                      opacity: person.disabled ? 0.45 : 1,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Motion.ease,
                        decoration: BoxDecoration(
                          shape: person.group
                              ? BoxShape.rectangle
                              : BoxShape.circle,
                          borderRadius: ringRadius,
                          boxShadow: picked
                              ? selectionRingShadows(colors)
                              : const <BoxShadow>[],
                        ),
                        child: UserAvatar(
                          avatar: person.avatar,
                          size: sharePickerAvatar,
                          name: person.label,
                          group: person.group,
                        ),
                      ),
                    ),
                    if (picked)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.bgWhite, width: 2),
                          ),
                          child: const SizedBox.square(
                            dimension: 22,
                            child: Center(
                              child: MeetifyyIcon(
                                MeetifyyIcons.check,
                                size: 13,
                                strokeWidth: 3,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 7),
              Text(
                person.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 12.48,
                  height: 1.25,
                  // 650 on the website; the closest weight here.
                  weight: picked ? FontWeight.w600 : FontWeight.w400,
                  color: person.disabled ? colors.textMuted : colors.textMain,
                ),
              ),
              if (person.stateLabel != null) ...[
                const SizedBox(height: 7),
                Text(
                  person.stateLabel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: MeetifyyFonts.interStyle(
                    size: 11.2,
                    color: person.stateFailed
                        ? colors.danger
                        : colors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The footer's one big button (`.sendBtn`): 50 px, 14 px corners, primary,
/// 16 px semibold white; it rises 6 px and fades in over 0.2 s when it
/// appears, and is dimmed to 70 % while disabled.
class SharePickerSendButton extends StatelessWidget {
  const SharePickerSendButton({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;

  /// Null while disabled.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final button = Opacity(
      opacity: onTap == null ? 0.7 : 1,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(14),
          ),
          child: SizedBox(
            height: 50,
            width: double.infinity,
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(
                  size: 16,
                  weight: FontWeight.w600,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (reduce) return button;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Motion.ease,
      child: button,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 6 * (1 - t)),
          child: child,
        ),
      ),
    );
  }
}

/// The footer's line for something that only goes to chats (`.note`): 13 px,
/// muted, 1.4 high, centred.
class SharePickerNote extends StatelessWidget {
  const SharePickerNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: MeetifyyFonts.interStyle(
          size: 13,
          height: 1.4,
          color: context.colors.textMuted,
        ),
      ),
    );
  }
}

/// A failure line above the button (`.notice`): 13.6 px, danger, centred.
class SharePickerNotice extends StatelessWidget {
  const SharePickerNotice(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          text: text,
          style: MeetifyyFonts.interStyle(size: 13.6, color: colors.danger),
          children: [
            if (action != null) ...[
              const TextSpan(text: ' '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: action!,
              ),
            ],
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// The footer (`.footer`): 6 px above its content; the 8 px below it and the
/// navigation bar are the sheet's own bottom padding.
class SharePickerFooter extends StatelessWidget {
  const SharePickerFooter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.only(top: 6), child: child);
  }
}

/// The row that stands in for the destinations while the invite link is
/// fetched (`.linkPending`): as tall as the row, 13.6 px muted text.
class SharePickerLinkPending extends StatelessWidget {
  const SharePickerLinkPending({super.key, required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 76,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.6,
                  color: context.colors.textMuted,
                ),
              ),
            ),
            if (action != null) ...[const SizedBox(width: 8), action!],
          ],
        ),
      ),
    );
  }
}

/// One tile of the destinations row.
@immutable
class ShareDestination {
  const ShareDestination({
    required this.id,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String id;
  final String label;
  final IconPathData icon;

  /// Runs on tap; returns the outcome to show on this tile, or null for none.
  final Future<ShareFeedback?> Function() onTap;
}

/// What a tile says after it was pressed (`Copied!` over a check, or `Failed`).
@immutable
class ShareFeedback {
  const ShareFeedback({required this.label, required this.ok});

  final String label;
  final bool ok;
}

/// The row of destinations (`ShareTargets.jsx`): one row that scrolls sideways,
/// each tile 76 px wide with a 56 px bg-soft circle and a label beneath. The
/// outcome of the last tap shows on its own tile for 2.4 s.
class ShareDestinationsRow extends StatefulWidget {
  const ShareDestinationsRow({super.key, required this.destinations});

  final List<ShareDestination> destinations;

  @override
  State<ShareDestinationsRow> createState() => _ShareDestinationsRowState();
}

class _ShareDestinationsRowState extends State<ShareDestinationsRow> {
  static const Duration feedbackFor = Duration(milliseconds: 2400);

  String? _activeId;
  ShareFeedback? _feedback;

  /// Clears the feedback; cancelled when the sheet closes first.
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  Future<void> _press(ShareDestination destination) async {
    final outcome = await destination.onTap();
    if (!mounted || outcome == null) return;
    setState(() {
      _activeId = destination.id;
      _feedback = outcome;
    });
    _clear?.cancel();
    _clear = Timer(feedbackFor, () {
      if (!mounted) return;
      setState(() {
        _activeId = null;
        _feedback = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 480;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < widget.destinations.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            _DestinationTile(
              width: wide ? 78 : 76,
              destination: widget.destinations[i],
              feedback: _activeId == widget.destinations[i].id
                  ? _feedback
                  : null,
              onTap: () => _press(widget.destinations[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _DestinationTile extends StatelessWidget {
  const _DestinationTile({
    required this.width,
    required this.destination,
    required this.feedback,
    required this.onTap,
  });

  final double width;
  final ShareDestination destination;
  final ShareFeedback? feedback;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final icon = feedback != null && feedback!.ok
        ? MeetifyyIcons.check
        : destination.icon;
    final label = feedback?.label ?? destination.label;
    final labelStyle = MeetifyyFonts.interStyle(
      size: 11,
      height: 1.15,
      color: colors.textMuted,
    );
    return Pressable(
      onTap: onTap,
      semanticLabel: destination.label,
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) => DecoratedBox(
        decoration: BoxDecoration(
          color: pressed ? colors.bgAlt : null,
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        // 1 px transparent border + 6 / 3 / 2 / 3 padding, 5 px between.
        child: SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 7, 4, 3),
            child: ExcludeSemantics(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox.square(
                      dimension: 56,
                      child: Center(
                        child: MeetifyyIcon(
                          icon,
                          size: 26,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  // Two lines' room whether or not the second is used (2.2em).
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: MeetifyyFonts.scaledLine(
                        MediaQuery.textScalerOf(context),
                        size: 11,
                        height: 2.2,
                      ),
                    ),
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: labelStyle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
