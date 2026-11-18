import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/dev/dev_tools.dart';
import '../../../core/system_ui/keyboard_motion.dart';
import '../../../core/theme/theme_reveal.dart';

/// The Component Lab (development builds only, `devToolsProvider`): every
/// shared component in each of its states, for review on the phone beside
/// the shipped app's (G2, mobile/docs/06-roadmap-and-workflow.md). Opened by
/// a long press on the Home wordmark, or `--es route /dev/lab`.
///
/// The theme switch and text size here apply to the whole app, so a sheet
/// opened from the Lab shows them too.
class ComponentLabScreen extends ConsumerStatefulWidget {
  const ComponentLabScreen({super.key});

  @override
  ConsumerState<ComponentLabScreen> createState() => _ComponentLabScreenState();
}

class _ComponentLabScreenState extends ConsumerState<ComponentLabScreen> {
  String _last = 'Nothing opened yet.';
  final _themeKey = GlobalKey();

  void _report(String what) {
    if (mounted) setState(() => _last = what);
  }

  void _toggleTheme() {
    final box = _themeKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null ? Offset.zero : box.localToGlobal(box.size.center(Offset.zero));
    ref.read(themeRevealProvider).toggle(origin: origin, platformBrightness: MediaQuery.platformBrightnessOf(context));
  }

  Future<void> _confirm({required bool destructive, bool centered = false}) async {
    final ok = await showConfirmSheet(
      context: context,
      title: destructive ? 'Delete Post' : 'Clear cached data?',
      description: destructive
          ? 'This post will be permanently removed.'
          : "Frees space on this device. You stay signed in and nothing you haven't sent is lost.",
      confirmText: destructive ? 'Delete' : 'Clear',
      destructive: destructive,
      icon: destructive ? null : MeetifyyIcons.smartphone,
      centered: centered,
    );
    _report(ok ? 'Confirmed (after the exit).' : 'Cancelled or dismissed.');
  }

  Future<void> _long() async {
    await showDragSheet<void>(
      context: context,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('A long sheet', style: context.text.sectionTitle),
          const SizedBox(height: 8),
          for (var i = 1; i <= 24; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Paragraph $i. The sheet stops 32 px below the top and scrolls its content; '
                'scrolled down, a drag on the text scrolls back up and only the handle moves the sheet.',
                style: context.text.body,
              ),
            ),
        ],
      ),
    );
    _report('Long sheet closed.');
  }

  Future<void> _list() async {
    await showDragSheet<void>(
      context: context,
      scrollable: false,
      builder: (context) => SizedBox(
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('People', style: context.text.sectionTitle),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: 40,
                itemBuilder: (context, i) => SizedBox(
                  height: 52,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Person ${i + 1}', style: context.text.body),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    _report('List sheet closed.');
  }

  Future<void> _field() async {
    await showDragSheet<void>(context: context, builder: (context) => const _FieldSheet());
    _report('Field sheet closed.');
  }

  Future<void> _locked() async {
    await showDragSheet<void>(
      context: context,
      dismissible: false,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Not dismissible', style: context.text.sectionTitle),
          const SizedBox(height: 8),
          Text('Back, a tap outside and a drag leave it open. Only Done closes it.', style: context.text.body),
          const SizedBox(height: 24),
          ActionButton(label: 'Done', onPressed: () => DragSheet.of(context).close()),
        ],
      ),
    );
    _report('Not-dismissible sheet closed by Done.');
  }

  Future<void> _steps() async {
    final step = ValueNotifier(1);
    try {
      await showDragSheet<void>(
        context: context,
        onBack: () {
          if (step.value == 1) return false;
          step.value = 1;
          return true;
        },
        builder: (context) => ValueListenableBuilder<int>(
          valueListenable: step,
          builder: (context, value, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Step $value of 2', style: context.text.sectionTitle),
              const SizedBox(height: 8),
              Text(
                value == 1 ? 'Next goes to step 2. Back closes.' : 'Back returns to step 1 instead of closing.',
                style: context.text.body,
              ),
              const SizedBox(height: 24),
              ActionButton(
                label: value == 1 ? 'Next' : 'Finish',
                onPressed: () => value == 1 ? step.value = 2 : DragSheet.of(context).close(),
              ),
            ],
          ),
        ),
      );
    } finally {
      step.dispose();
    }
    _report('Two-step sheet closed.');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Only the padding: the whole MediaQuery would rebuild the Lab on every
    // keyboard frame while a sheet with a field is open over it.
    final padding = MediaQuery.paddingOf(context);
    final scale = ref.watch(labTextScaleProvider);
    final list = ListView(
        padding: EdgeInsets.fromLTRB(16, padding.top + 12, 16, padding.bottom + 32),
        children: [
          Row(
            children: [
              Pressable(
                onTap: () => context.pop(),
                semanticLabel: 'Go back',
                child: SizedBox.square(
                  dimension: 44,
                  child: Center(child: MeetifyyIcon(MeetifyyIcons.chevronLeft, size: 22, color: colors.textMain)),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Semantics(header: true, child: Text('Component Lab', style: context.text.pageTitle)),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
            child: Text(
              'Development builds only. Each sheet below is the shared DragSheet; compare it with the '
              'shipped app at the same theme and text size.',
              style: context.text.secondary,
            ),
          ),
          _Section(
            title: 'Display',
            children: [
              _Row(
                key: _themeKey,
                title: 'Switch theme',
                detail: colors.isDark ? 'Dark now' : 'Light now',
                onTap: _toggleTheme,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Keyboard lag', style: context.text.label),
                    for (final ms in const [16, 24, 31, 39, 47])
                      _Chip(
                        label: '$ms',
                        selected: ref.read(keyboardMotionProvider).lag.inMilliseconds == ms,
                        onTap: () => setState(() => ref.read(keyboardMotionProvider).lag = Duration(milliseconds: ms)),
                      ),
                    _KeyboardReadout(motion: ref.read(keyboardMotionProvider)),
                    Text('Text size', style: context.text.label),
                    for (final (label, value) in const [('System', null), ('1.0', 1.0), ('1.3', 1.3), ('2.0', 2.0)])
                      _Chip(
                        label: label,
                        selected: scale == value,
                        onTap: () => ref.read(labTextScaleProvider.notifier).set(value),
                      ),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: 'Sheets',
            children: [
              _Row(title: 'A text field', detail: 'Stands on the keyboard', onTap: () => unawaited(_field())),
              _Row(
                title: 'Confirm, destructive',
                detail: 'Post → Delete Post',
                onTap: () => unawaited(_confirm(destructive: true)),
              ),
              _Row(
                title: 'Confirm',
                detail: 'Settings → Clear cached data',
                onTap: () => unawaited(_confirm(destructive: false)),
              ),
              _Row(
                title: 'Confirm, centred',
                detail: 'A dialog on a phone too',
                onTap: () => unawaited(_confirm(destructive: true, centered: true)),
              ),
              _Row(title: 'Long content', detail: 'The sheet scrolls', onTap: () => unawaited(_long())),
              _Row(title: 'A list', detail: 'Scrolls inside; the handle drags', onTap: () => unawaited(_list())),
              _Row(title: 'Not dismissible', detail: 'Only its button closes it', onTap: () => unawaited(_locked())),
              _Row(title: 'Two steps', detail: 'Back goes back a step', onTap: () => unawaited(_steps())),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 20),
            child: Semantics(liveRegion: true, child: Text(_last, style: context.text.caption)),
          ),
          _Section(
            title: 'Menus',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                child: Row(
                  children: [
                    Expanded(child: Text('Post options (anchored, sm)', style: context.text.body)),
                    PopoverMenuAnchor(
                      size: PopoverMenuSize.sm,
                      semanticLabel: 'Post options',
                      menuChildren: [
                        PopoverMenuItem(
                          label: 'Save',
                          icon: MeetifyyIcons.bookmark,
                          onSelected: () => _report('Menu: Save.'),
                        ),
                        PopoverMenuItem(
                          label: 'Delete post',
                          icon: MeetifyyIcons.trash2,
                          danger: true,
                          onSelected: () => unawaited(_confirm(destructive: true)),
                        ),
                      ],
                      builder: (context, menu) => Pressable(
                        onTap: menu.toggle,
                        semanticLabel: 'Post options',
                        child: SizedBox.square(
                          dimension: 32.97,
                          child: GlassSurface(
                            shape: GlassShape.circle,
                            child: Center(
                              child: MeetifyyIcon(MeetifyyIcons.menu, size: 16.48, color: colors.textMuted),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (context) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: (details) => unawaited(
                    showPopoverMenu(
                      context: context,
                      point: details.globalPosition,
                      children: [
                        PopoverMenuItem(label: 'Reply', icon: MeetifyyIcons.reply, onSelected: () => _report('Reply.')),
                        PopoverMenuItem(label: 'Copy text', icon: MeetifyyIcons.copy, onSelected: () => _report('Copy.')),
                        const PopoverMenuSeparator(),
                        PopoverMenuItem(
                          label: 'Unsend',
                          icon: MeetifyyIcons.trash2,
                          danger: true,
                          onSelected: () => _report('Unsend.'),
                        ),
                      ],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Long-press here: a menu at the press', style: context.text.secondary),
                  ),
                ),
              ),
            ],
          ),
          _Section(
            title: 'Action buttons',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: ActionButton(
                            label: 'Cancel',
                            tone: ActionButtonTone.secondary,
                            onPressed: () => _report('Secondary pressed.'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ActionButton(label: 'Confirm', onPressed: () => _report('Primary pressed.')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ActionButton(
                      label: 'Delete',
                      tone: ActionButtonTone.danger,
                      icon: MeetifyyIcons.trash2,
                      onPressed: () => _report('Danger pressed.'),
                    ),
                    const SizedBox(height: 12),
                    const ActionButton(label: 'Disabled', onPressed: null),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    // The status bar keeps the page colour; the list scrolls under it.
    return ColoredBox(
      color: colors.bgMain,
      child: Stack(
        children: [
          Positioned.fill(child: list),
          Positioned(top: 0, left: 0, right: 0, height: padding.top, child: ColoredBox(color: colors.bgMain)),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Semantics(header: true, child: Text(title, style: context.text.cardTitle)),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: colors.borderLight),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.title, required this.detail, required this.onTap});

  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: context.text.body.copyWith(fontWeight: FontWeight.w600)),
                    Text(detail, style: context.text.secondary),
                  ],
                ),
              ),
              MeetifyyIcon(MeetifyyIcons.chevronRight, size: 18, color: context.colors.textLight),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Text size $label${selected ? ', selected' : ''}',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36, minWidth: 48),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? colors.primary : colors.actionSecondaryBg,
            borderRadius: BorderRadius.circular(Radii.full),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: ExcludeSemantics(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: context.text.button.copyWith(color: selected ? const Color(0xFFFFFFFF) : colors.textMain),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sheet with a text field, to watch it stand on the keyboard and slide
/// with it.
class _FieldSheet extends StatefulWidget {
  const _FieldSheet();

  @override
  State<_FieldSheet> createState() => _FieldSheetState();
}

class _FieldSheetState extends State<_FieldSheet> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _field = GlobalKey<EditableTextState>();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Rename', style: context.text.sectionTitle),
        const SizedBox(height: 12),
        GestureDetector(
          // Focused already (the keyboard put away with Back), a tap brings
          // the keyboard back, as a text field's own tap does.
          onTap: () => _field.currentState?.requestKeyboard(),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: colors.border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: EditableText(
                key: _field,
                controller: _controller,
                focusNode: _focus,
                style: context.text.body,
                cursorColor: colors.primary,
                backgroundCursorColor: colors.textLight,
                selectionColor: colors.primary.withValues(alpha: 0.25),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        ActionButton(label: 'Save', onPressed: () => DragSheet.of(context).close()),
      ],
    );
  }
}

/// The last keyboard animations as Android reported them: duration and the
/// curve at a few points (development diagnostics for R-16).
class _KeyboardReadout extends StatelessWidget {
  const _KeyboardReadout({required this.motion});

  final KeyboardMotion motion;

  static String _describe(String name, ImeAnimation? animation) {
    if (animation == null) return '$name: none yet';
    final curve = animation.curve;
    final points = curve == null
        ? 'default curve'
        : [for (final t in const [0.0625, 0.125, 0.25, 0.375, 0.5, 0.75, 0.875]) curve.transform(t).toStringAsFixed(3)]
            .join(' ');
    return '$name ${animation.duration.inMilliseconds} ms: $points';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: motion,
      builder: (context, _) => SizedBox(
        width: double.infinity,
        child: Text(
          '${_describe('show', motion.lastShow)}\n${_describe('hide', motion.lastHide)}',
          style: context.text.caption,
        ),
      ),
    );
  }
}
