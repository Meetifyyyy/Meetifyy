import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/dev/dev_tools.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/lifecycle/frame_report.dart';
import '../../../core/media/gpu_readback.dart';
import '../../../core/system_ui/keyboard_motion.dart';
import '../../../core/theme/theme_reveal.dart';
import '../../../shared/gates/profile_completion_sheet.dart';
import '../../../shared/gates/verification_gate.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/gates/verified_welcome.dart';
import '../../../shared/media/media_cropper.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../auth/auth.dart';

/// The Component Lab (development builds only, `devToolsProvider`): every
/// shared component in each of its states, for review on the phone beside
/// the shipped app's (G2, mobile/docs/PROGRESS.md). Opened by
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

  /// Toasts clear a bottom navigation while this is on (the Lab has none).
  bool _navClearance = false;

  /// The Lab is pullable; this starts the same refresh from a row.
  final _pull = PullToRefreshController();
  int _refreshes = 0;
  static final _ringProgress = ValueNotifier<double>(0.35);
  static final _ringFull = ValueNotifier<double>(1);
  String _labOtp = '';

  Future<Uint8List> _sampleCropPng() async {
    const size = ui.Size(320, 240);
    final out = await renderVerifiedPng(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final shader = ui.Gradient.linear(
        Offset.zero,
        Offset(size.width, size.height),
        const [Color(0xFF5C47FA), Color(0xFF2563EB), Color(0xFF10B981)],
        const [0.0, 0.5, 1.0],
      );
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      canvas.drawCircle(
        const Offset(160, 120),
        64,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.25),
      );
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(size.width.toInt(), size.height.toInt());
      } finally {
        picture.dispose();
      }
    });
    return out.png;
  }

  Future<void> _openCropperPreview() async {
    final bytes = await _sampleCropPng();
    if (!mounted) return;
    final cropped = await showMediaCropper(
      context: context,
      imageBytes: bytes,
      cropShape: CropShape.round,
    );
    if (!mounted) return;
    _report(
      cropped == null
          ? 'Media cropper cancelled.'
          : 'Cropped ${cropped.width}x${cropped.height} (${cropped.bytes.lengthInBytes} B).',
    );
  }

  Future<void> _openAvatarPickerPreview() async {
    final chosen = await showAvatarPickerSheet(
      context: context,
      onUpload: () => _report('Avatar picker upload tapped.'),
    );
    if (!mounted) return;
    _report(chosen == null ? 'Avatar picker closed.' : 'Avatar selected.');
  }

  /// Shows a state view as a page of its own: in a list's place under 243 px
  /// of page (as Home's feed puts it), or filling the screen.
  void _openState(Widget state, {bool top = true, bool cover = false}) {
    unawaited(
      Navigator.of(context).push(
        PageRouteBuilder<void>(
          pageBuilder: (context, _, _) {
            final colors = context.colors;
            if (cover) return state;
            final padding = MediaQuery.paddingOf(context);
            return ColoredBox(
              color: colors.bgMain,
              child: Padding(
                padding: EdgeInsets.only(top: padding.top, bottom: padding.bottom),
                child: top
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(8, 243 - 32, 8, 0),
                        child: Align(alignment: Alignment.topCenter, child: state),
                      )
                    : state,
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    _refreshes++;
    _report('Refreshed ($_refreshes).');
  }
  Timer? _laterToast;

  @override
  void dispose() {
    _laterToast?.cancel();
    super.dispose();
  }

  ToastController get _toasts => ref.read(toastsProvider);

  void _toastLater() {
    _laterToast?.cancel();
    _laterToast = Timer(const Duration(seconds: 2), () => _toasts.info('Shown 2 s after the tap'));
    _report('A toast in 2 s: open a field to see it over the keyboard.');
  }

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
        padding: EdgeInsets.fromLTRB(16, 12, 16, padding.bottom + 32),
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
                        group: 'Keyboard lag',
                        label: '$ms',
                        selected: ref.read(keyboardMotionProvider).lag.inMilliseconds == ms,
                        onTap: () => setState(() => ref.read(keyboardMotionProvider).lag = Duration(milliseconds: ms)),
                      ),
                    _KeyboardReadout(motion: ref.read(keyboardMotionProvider)),
                    if (FrameReport.enabled) const _FrameReadout(),
                    Text('Text size', style: context.text.label),
                    for (final (label, value) in const [('System', null), ('1.0', 1.0), ('1.3', 1.3), ('2.0', 2.0)])
                      _Chip(
                        group: 'Text size',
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
            title: 'Toasts',
            children: [
              _Row(title: 'Success', detail: 'Post saved', onTap: () => _toasts.success('Post saved')),
              _Row(
                title: 'Error',
                detail: 'Could not send the message',
                onTap: () => _toasts.error('Could not send the message'),
              ),
              _Row(
                title: 'Warning',
                detail: "You're sending messages too fast",
                onTap: () => _toasts.warning("You're sending messages too fast"),
              ),
              _Row(title: 'Info', detail: 'Link copied', onTap: () => _toasts.info('Link copied')),
              _Row(
                title: 'Plain, long',
                detail: 'No tile; clamped to two lines',
                onTap: () => _toasts.show(
                  'This is a much longer notice that keeps going so it has to wrap onto a second line '
                  'and then be clamped after it',
                ),
              ),
              _Row(
                title: 'Notice: offline',
                detail: "Centred, text only, 2 s: You're offline",
                onTap: () => _toasts.notice("You're offline"),
              ),
              _Row(title: 'Notice: copied', detail: 'Centred, like the offline one', onTap: () => _toasts.notice('Copied')),
              _Row(
                title: 'Same text again',
                detail: 'Ignored within 1.5 s of the last',
                onTap: () => _report(_toasts.success('Post saved') ? 'Shown.' : 'Ignored: a repeat.'),
              ),
              _Row(title: 'In 2 seconds', detail: 'Open a field meanwhile', onTap: _toastLater),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Bottom navigation', style: context.text.label),
                    for (final (label, on) in const [('Off', false), ('On', true)])
                      _Chip(
                        group: 'Bottom navigation',
                        label: label,
                        selected: _navClearance == on,
                        onTap: () => setState(() => _navClearance = on),
                      ),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: 'States',
            children: [
              _Row(
                title: 'Empty (Home feed)',
                detail: "It's quiet here...",
                onTap: () => _openState(
                  EmptyState(
                    title: "It's quiet here...",
                    message: 'Join communities or follow people to see their updates.',
                    icon: StateGlyphs.compose,
                  ),
                ),
              ),
              _Row(
                title: 'Error',
                detail: 'Something went wrong, Try Again',
                onTap: () => _openState(ErrorState(onRetry: () => _report('Try Again.'))),
              ),
              _Row(title: 'Offline', detail: 'Inline, in a list', onTap: () => _openState(const OfflineState())),
              _Row(
                title: 'Offline screen',
                detail: 'Centred in the screen, with Go back',
                onTap: () => _openState(Builder(builder: (context) => OfflineScreen(onBack: () => Navigator.of(context).pop())), top: false),
              ),
              _Row(
                title: 'Not found: post',
                detail: 'Covers the screen',
                onTap: () => _openState(
                  Builder(
                    builder: (context) => NotFoundState(kind: NotFoundKind.post, onAction: () => Navigator.of(context).pop()),
                  ),
                  top: false,
                  cover: true,
                ),
              ),
            ],
          ),
          const _Section(
            title: 'Skeletons',
            children: [
              Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    RowSkeleton(count: 3, rowHeight: 60),
                    SizedBox(height: 16),
                    PostPreviewSkeleton(),
                    SizedBox(height: 16),
                    ProfilePreviewSkeleton(),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: 'Pull to refresh',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Pull this page down from its top: the ring draws itself, pulses at 72 px, '
                  'and spins while the 1.2 s reload runs.',
                  style: context.text.secondary,
                ),
              ),
              _Row(
                title: 'Refresh from code',
                detail: 'As the Home logo does: same indicator',
                onTap: () => unawaited(_pull.refresh()),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    for (final (label, ring) in [
                      ('Pulling', RefreshRing(progress: _ringProgress)),
                      ('Armed', RefreshRing(progress: _ringFull, armed: true)),
                      ('Refreshing', RefreshRing(progress: _ringFull, refreshing: true)),
                    ])
                      Column(
                        children: [
                          SizedBox.square(dimension: 44, child: Center(child: ring)),
                          const SizedBox(height: 6),
                          Text(label, style: context.text.caption),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: 'Spinners',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('global.css .spinner: this phone\'s size, then 22 / 28 / 32', style: context.text.label),
                    const SizedBox(height: 12),
                    const Row(
                      children: [
                        MeetifyySpinner(),
                        SizedBox(width: 20),
                        MeetifyySpinner(size: 22),
                        SizedBox(width: 20),
                        MeetifyySpinner(size: 28),
                        SizedBox(width: 20),
                        MeetifyySpinner(size: 32),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text('In a button', style: context.text.label),
                    const SizedBox(height: 10),
                    GlassSurface(
                      tone: GlassTone.primary,
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const MeetifyySpinner.button(color: Color(0xFFFFFFFF)),
                          const SizedBox(width: 8),
                          Text('Saving', style: context.text.button.copyWith(color: const Color(0xFFFFFFFF))),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: 'Glass',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Pills (a post\'s actions, Follow)', style: context.text.label),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _GlassSample(tone: GlassTone.neutral, icon: MeetifyyIcons.heart, label: '132', onTap: _report),
                        _GlassSample(
                          tone: GlassTone.neutral,
                          icon: MeetifyyIcons.messageCircle,
                          label: '18',
                          onTap: _report,
                        ),
                        _GlassSample(tone: GlassTone.primary, icon: MeetifyyIcons.userPlus, label: 'Follow', onTap: _report),
                        _GlassSample(tone: GlassTone.danger, icon: MeetifyyIcons.trash2, label: 'Remove', onTap: _report),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text('Circles (header, post menu, share)', style: context.text.label),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      children: [
                        _GlassSample(tone: GlassTone.neutral, icon: MeetifyyIcons.menu, onTap: _report),
                        _GlassSample(tone: GlassTone.neutral, icon: MeetifyyIcons.share2, onTap: _report),
                        _GlassSample(tone: GlassTone.primary, icon: MeetifyyIcons.plus, onTap: _report),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text('Translucent, over a cover', style: context.text.label),
                    const SizedBox(height: 10),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFF6C85F), Color(0xFFF08A5D), Color(0xFF6A4C93)],
                        ),
                        borderRadius: BorderRadius.circular(Radii.md),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            _GlassSample(tone: GlassTone.translucent, icon: MeetifyyIcons.camera, onTap: _report),
                            const SizedBox(width: 10),
                            _GlassSample(
                              tone: GlassTone.translucent,
                              icon: MeetifyyIcons.pencil,
                              label: 'Edit cover',
                              onTap: _report,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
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
          _Section(
            title: 'P3 Auth & Gates',
            children: [
              _Row(
                title: 'Profile completion sheet',
                detail: 'Gender + personal email steps',
                onTap: () => unawaited(showProfileCompletionPreview(context)),
              ),
              _Row(
                title: 'Verification sheet',
                detail: 'Unverified account prompt',
                onTap: () => unawaited(
                  showVerificationSheet(
                    context,
                    onVerify: () => _report('Verification action tapped.'),
                  ),
                ),
              ),
              _Row(
                title: 'Verification sheet (pending)',
                detail: 'Under moderator review banner',
                onTap: () => unawaited(
                  showVerificationSheet(
                    context,
                    isPending: true,
                    onVerify: () => _report('Check status tapped.'),
                  ),
                ),
              ),
              _Row(
                title: 'Verified welcome',
                detail: 'Transition celebration sheet',
                onTap: () => unawaited(showVerifiedWelcomePreview(context)),
              ),
              _Row(
                title: 'Avatar picker sheet',
                detail: '6 styles, lazy tabs, refresh + upload',
                onTap: () => unawaited(_openAvatarPickerPreview()),
              ),
              _Row(
                title: 'Media cropper',
                detail: 'Pan, pinch & zoom to 512 px PNG',
                onTap: () => unawaited(_openCropperPreview()),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Verification banner (compact)', style: context.text.label),
                    const SizedBox(height: 8),
                    VerificationBanner(
                      onVerify: () => _report('Banner verify tapped.'),
                    ),
                    const SizedBox(height: 12),
                    VerificationBanner(
                      isPending: true,
                      onVerify: () => _report('Pending banner tapped.'),
                    ),
                    const SizedBox(height: 16),
                    Text('OTP code input', style: context.text.label),
                    const SizedBox(height: 8),
                    OtpCodeInput(
                      value: _labOtp,
                      onChanged: (next) => setState(() => _labOtp = next),
                      onComplete: (code) => _report('OTP complete: $code'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    return ToastClearanceRegion(
      clearance: _navClearance ? const ToastClearance(bar: LayoutTokens.bottomNavHeight) : ToastClearance.none,
      child: ColoredBox(
        color: colors.bgMain,
        // Below the status bar, so the pull's ring shows in full.
        child: Padding(
          padding: EdgeInsets.only(top: padding.top),
          child: AppPullToRefresh(controller: _pull, onRefresh: _refresh, child: list),
        ),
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
  const _Chip({required this.group, required this.label, required this.selected, required this.onTap});

  /// What the chip sets, for screen readers ("Text size 1.3, selected").
  final String group;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: '$group $label${selected ? ', selected' : ''}',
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
                cursorColor: colors.primaryInk,
                backgroundCursorColor: colors.textLight,
                selectionColor: colors.primaryInk.withValues(alpha: 0.25),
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

/// One glass surface as the app uses it: a pill with an icon and a label, or
/// a 40 px circle with an icon. Pressing it reports its label.
class _GlassSample extends StatelessWidget {
  const _GlassSample({required this.tone, required this.icon, this.label, required this.onTap});

  final GlassTone tone;
  final IconPathData icon;
  final String? label;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final coloured = tone == GlassTone.primary || tone == GlassTone.danger;
    final foreground = coloured ? const Color(0xFFFFFFFF) : colors.textMain;
    final label = this.label;
    final name = '${tone.name} ${label ?? 'circle'}';
    return Pressable(
      onTap: () => onTap('Glass: $name.'),
      semanticLabel: name,
      pressedScale: 0.96,
      child: label == null
          ? SizedBox.square(
              dimension: 40,
              child: GlassSurface(
                tone: tone,
                shape: GlassShape.circle,
                child: Center(child: MeetifyyIcon(icon, size: 18, color: foreground)),
              ),
            )
          : GlassSurface(
              tone: tone,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MeetifyyIcon(icon, size: 18, color: foreground),
                  const SizedBox(width: 6),
                  Text(label, style: context.text.button.copyWith(color: foreground)),
                ],
              ),
            ),
    );
  }
}

/// The last burst of frames (measurement builds): count, build and raster
/// times, frames over budget, read on the phone without logcat.
class _FrameReadout extends StatelessWidget {
  const _FrameReadout();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: FrameReport.last,
      builder: (context, line, _) => SizedBox(
        width: double.infinity,
        child: Text(
          line == null ? 'frames: none yet' : line.replaceFirst('meetifyy frames', 'frames:'),
          style: context.text.caption,
        ),
      ),
    );
  }
}
