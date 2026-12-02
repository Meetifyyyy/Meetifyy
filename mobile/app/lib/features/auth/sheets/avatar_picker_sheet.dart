import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../shared/users/dicebear.dart';
import '../widgets/auth_palette.dart';

/// Opens the DiceBear avatar picker sheet (`AvatarPickerModal.jsx`).
/// Returns the chosen avatar URL, or null when cancelled or handing off to upload.
Future<String?> showAvatarPickerSheet({
  required BuildContext context,
  String? selectedUrl,
  VoidCallback? onUpload,
}) {
  return showDragSheet<String>(
    context: context,
    scrollable: false,
    handle: false,
    semanticLabel: 'Choose an Avatar',
    style: const DragSheetStyle(
      padding: EdgeInsets.zero,
      bottomPadding: 0,
      dialogWidth: 500,
      dialogPadding: EdgeInsets.zero,
    ),
    builder: (sheetContext) => _AvatarPickerBody(
      initialSelected: selectedUrl ?? '',
      onUpload: onUpload,
    ),
  );
}

class _AvatarPickerBody extends ConsumerStatefulWidget {
  const _AvatarPickerBody({
    required this.initialSelected,
    this.onUpload,
  });

  final String initialSelected;
  final VoidCallback? onUpload;

  @override
  ConsumerState<_AvatarPickerBody> createState() => _AvatarPickerBodyState();
}

class _AvatarPickerBodyState extends ConsumerState<_AvatarPickerBody> {
  static const _allTab = 'all';

  late final ValueNotifier<String> _selected = ValueNotifier<String>('');
  final PageStorageBucket _storageBucket = PageStorageBucket();
  final Map<String, List<DicebearAvatar>> _cache = <String, List<DicebearAvatar>>{};
  final Map<String, int> _tabRevision = <String, int>{};
  final Map<String, GlobalKey> _tabKeys = <String, GlobalKey>{};

  String _activeTab = _allTab;
  MediaCancelGroup _cancelGroup = MediaCancelGroup();
  double _refreshTurns = 0;

  @override
  void initState() {
    super.initState();
    _ensureTab(_allTab);
    _syncInitialSelection(_cache[_allTab] ?? const []);
  }

  @override
  void dispose() {
    _cancelGroup.cancel('disposed');
    _selected.dispose();
    super.dispose();
  }

  void _syncInitialSelection(List<DicebearAvatar> items) {
    final raw = widget.initialSelected.trim();
    if (raw.isEmpty) return;
    final normalizedInitial = MediaRefs.normalizeDicebear(raw);
    for (final item in items) {
      if (item.url == raw || MediaRefs.normalizeDicebear(item.url) == normalizedInitial) {
        _selected.value = item.url;
        return;
      }
    }
  }

  GlobalKey _tabKey(String tab) => _tabKeys.putIfAbsent(tab, () => GlobalKey(debugLabel: 'avatar-tab-$tab'));

  void _ensureTab(String tab) {
    final existing = _cache[tab];
    if (existing != null && existing.isNotEmpty) return;
    _cache[tab] = tab == _allTab
        ? generateAvatarCollection(countPerStyle: 4)
        : generateCategoryAvatars(tab, count: 20);
  }

  void _selectTab(String tab) {
    if (_activeTab == tab) return;
    setState(() {
      _activeTab = tab;
      _ensureTab(tab);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _tabKeys[tab]?.currentContext;
      if (ctx != null) {
        unawaited(
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.5,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  void _refreshTab() {
    _cancelGroup.cancel('refreshed');
    setState(() {
      _cancelGroup = MediaCancelGroup();
      _refreshTurns += 0.5;
      _tabRevision[_activeTab] = (_tabRevision[_activeTab] ?? 0) + 1;
      _cache[_activeTab] = _activeTab == _allTab
          ? generateAvatarCollection(countPerStyle: 4)
          : generateCategoryAvatars(_activeTab, count: 20);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final screenSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final loader = ref.watch(mediaLoaderProvider);
    final isWide = screenSize.width >= LayoutTokens.compactMaxWidth;

    final avatars = _cache[_activeTab] ?? const <DicebearAvatar>[];
    final tabs = <({String key, String label})>[
      const (key: _allTab, label: 'All'),
      for (final style in supportedDicebearStyles) (key: style, label: dicebearStyleLabels[style] ?? style),
    ];

    return LayoutBuilder(
      builder: (context, sheetConstraints) {
        final maxH = sheetConstraints.maxHeight;
        final targetH = isWide
            ? math.min(maxH, 560.0)
            : math.min(maxH, math.min(600.0, screenSize.height * 0.72));
        final sheetH = math.max(math.min(320.0, maxH), targetH);
        final hPad = sheetConstraints.maxWidth <= 360 ? 16.0 : 20.0;

        return SizedBox(
          height: sheetH,
          child: ColoredBox(
            color: colors.bgWhite,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DragSheetHandle(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!isWide)
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 6),
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.sheetHandle,
                                borderRadius: const BorderRadius.all(Radius.circular(2)),
                              ),
                              child: const SizedBox(width: 40, height: 4),
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(hPad, isWide ? 16 : 8, hPad, 14),
                        child: Text(
                          'Choose an Avatar',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 18,
                            weight: FontWeight.w700,
                            height: 1.25,
                            letterSpacingEm: -0.01,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(height: 1, color: colors.border),
                ColoredBox(
                  color: colors.bgSoft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
                    child: Row(
                      children: [
                        for (var i = 0; i < tabs.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          _TabChip(
                            key: _tabKey(tabs[i].key),
                            label: tabs[i].label,
                            active: _activeTab == tabs[i].key,
                            colors: colors,
                            onTap: () => _selectTab(tabs[i].key),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(height: 1, color: colors.border),
                Expanded(
                  child: RepaintBoundary(
                    child: PageStorage(
                      bucket: _storageBucket,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final gridPad = constraints.maxWidth <= 360 ? 16.0 : 20.0;
                          final gap = constraints.maxWidth <= 360 ? 12.0 : 14.0;
                          final cols = constraints.maxWidth >= 460 ? 5 : 4;
                          final cellSize = math.max(
                            48.0,
                            (constraints.maxWidth - (gridPad * 2) - (gap * (cols - 1))) / cols,
                          );
                          final pixelSize = (cellSize * dpr).round().clamp(128, 256);

                          return GridView.builder(
                            key: PageStorageKey<String>('avatar-grid-$_activeTab-${_tabRevision[_activeTab] ?? 0}'),
                            padding: EdgeInsets.fromLTRB(gridPad, 16, gridPad, 20),
                            scrollCacheExtent: const ScrollCacheExtent.pixels(400),
                            addAutomaticKeepAlives: false,
                            addRepaintBoundaries: true,
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              mainAxisSpacing: gap,
                              crossAxisSpacing: gap,
                              childAspectRatio: 1.0,
                            ),
                            itemCount: avatars.length,
                            itemBuilder: (context, index) {
                              final item = avatars[index];
                              return _AvatarGridItem(
                                avatar: item,
                                selectedListenable: _selected,
                                colors: colors,
                                loader: loader,
                                cancelGroup: _cancelGroup,
                                pixelSize: pixelSize,
                                onTap: () => _selected.value = item.url,
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
                Container(height: 1, color: colors.border),
                ColoredBox(
                  color: colors.bgWhite,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 14),
                    child: Row(
                      children: [
                        Pressable(
                          onTap: _refreshTab,
                          semanticLabel: 'Generate new avatars',
                          pressedScale: 0.94,
                          pressedOpacity: 1,
                          duration: const Duration(milliseconds: 100),
                          child: GlassSurface(
                            tone: GlassTone.neutral,
                            shape: GlassShape.circle,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: AnimatedRotation(
                                  turns: _refreshTurns,
                                  duration: const Duration(milliseconds: 360),
                                  curve: Curves.easeOutCubic,
                                  child: MeetifyyIcon(MeetifyyIcons.refreshCw, size: 18, color: colors.textMain),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (widget.onUpload != null) ...[
                          const SizedBox(width: 10),
                          Pressable(
                            onTap: () {
                              final cb = widget.onUpload;
                              DragSheet.of(context).close(null);
                              cb?.call();
                            },
                            semanticLabel: 'Upload custom photo',
                            pressedScale: 0.97,
                            pressedOpacity: 1,
                            duration: const Duration(milliseconds: 100),
                            child: GlassSurface(
                              tone: GlassTone.neutral,
                              shape: GlassShape.pill,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 40),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      MeetifyyIcon(MeetifyyIcons.upload, size: 16, color: colors.textMain),
                                      const SizedBox(width: 7),
                                      ExcludeSemantics(
                                        child: Text(
                                          'Upload',
                                          style: MeetifyyFonts.interStyle(
                                            size: 14,
                                            weight: TypeScale.semibold,
                                            color: colors.textMain,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const Spacer(),
                        ValueListenableBuilder<String>(
                          valueListenable: _selected,
                          builder: (context, selectedUrl, _) {
                            final hasSelection = selectedUrl.isNotEmpty;
                            return AnimatedOpacity(
                              opacity: hasSelection ? 1.0 : 0.48,
                              duration: const Duration(milliseconds: 150),
                              child: Pressable(
                                onTap: !hasSelection ? null : () => DragSheet.of(context).close(selectedUrl),
                                enabled: hasSelection,
                                pressedScale: 0.97,
                                pressedOpacity: 1,
                                duration: const Duration(milliseconds: 100),
                                child: GlassSurface(
                                  tone: GlassTone.primary,
                                  shape: GlassShape.pill,
                                  drop: hasSelection ? null : const <BoxShadow>[],
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(minHeight: 40),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                                      child: Center(
                                        widthFactor: 1,
                                        heightFactor: 1,
                                        child: Text(
                                          'Select',
                                          style: MeetifyyFonts.interStyle(
                                            size: 14.4,
                                            weight: TypeScale.semibold,
                                            color: const Color(0xFFFFFFFF),
                                          ).copyWith(shadows: _glassLabelShadow),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    super.key,
    required this.label,
    required this.active,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final bool active;
  final MeetifyyColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      style: MeetifyyFonts.interStyle(
        size: 13,
        weight: active ? FontWeight.w700 : TypeScale.semibold,
        color: active ? colors.textMain : colors.textMuted,
      ),
    );
    const chipPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 7);
    return Semantics(
      selected: active,
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.97,
        pressedOpacity: 1,
        duration: const Duration(milliseconds: 100),
        child: active
            ? GlassSurface(
                tone: GlassTone.neutral,
                shape: GlassShape.pill,
                padding: chipPadding,
                child: text,
              )
            : Padding(
                padding: chipPadding,
                child: text,
              ),
      ),
    );
  }
}

const List<Shadow> _glassLabelShadow = [Shadow(offset: Offset(0, 1), color: Color(0x1A000000))];

/// Rebuilds ONLY when this cell's own selection boolean flips (at most 2 cells
/// per tap instead of all 20), keeps image padding constant (no per-frame
/// ClipOval/Image relayout), and mounts the checkmark badge only when selected.
class _AvatarGridItem extends StatefulWidget {
  const _AvatarGridItem({
    required this.avatar,
    required this.selectedListenable,
    required this.colors,
    required this.loader,
    required this.cancelGroup,
    required this.pixelSize,
    required this.onTap,
  });

  final DicebearAvatar avatar;
  final ValueNotifier<String> selectedListenable;
  final MeetifyyColors colors;
  final MediaLoader loader;
  final MediaCancelGroup cancelGroup;
  final int pixelSize;
  final VoidCallback onTap;

  @override
  State<_AvatarGridItem> createState() => _AvatarGridItemState();
}

class _AvatarGridItemState extends State<_AvatarGridItem> {
  late bool _selected = widget.selectedListenable.value == widget.avatar.url;

  @override
  void initState() {
    super.initState();
    widget.selectedListenable.addListener(_sync);
  }

  @override
  void didUpdateWidget(_AvatarGridItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.selectedListenable, widget.selectedListenable)) {
      oldWidget.selectedListenable.removeListener(_sync);
      widget.selectedListenable.addListener(_sync);
    }
    _selected = widget.selectedListenable.value == widget.avatar.url;
  }

  void _sync() {
    final next = widget.selectedListenable.value == widget.avatar.url;
    if (next != _selected && mounted) {
      setState(() => _selected = next);
    }
  }

  @override
  void dispose() {
    widget.selectedListenable.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final avatar = widget.avatar;
    final colors = widget.colors;
    final selected = _selected;
    final normalizedUrl = MediaRefs.normalizeDicebear(avatar.url);
    // Dicebear's own PNG, as everywhere else (MediaRefs.dicebearPng): the
    // preview must show the face that will be saved.
    final uri = MediaRefs.dicebearPng(normalizedUrl) ?? Uri.tryParse(normalizedUrl);
    final pastel = _parseHexBg(avatar.backgroundColor, colors.bgSoft);

    final imageChild = ClipOval(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: pastel),
          if (uri != null)
            Image(
              image: TransientMediaImage(
                url: uri,
                pixelSize: widget.pixelSize,
                loader: widget.loader,
                cancelGroup: widget.cancelGroup,
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded) return child;
                return AnimatedOpacity(
                  opacity: frame != null ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: child,
                );
              },
              errorBuilder: (context, error, stack) => const DefaultAvatarGlyph(),
            )
          else
            const DefaultAvatarGlyph(),
        ],
      ),
    );

    return Semantics(
      selected: selected,
      child: Pressable(
        semanticLabel: 'Select ${avatar.styleLabel} avatar',
        onTap: widget.onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.bgSoft,
                  border: Border.all(
                    color: selected ? AuthPalette.brand : colors.border,
                    width: selected ? 2.5 : 1.5,
                  ),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: AuthPalette.brand.withValues(alpha: 0.24),
                            spreadRadius: 2.5,
                          ),
                        ]
                      : const [],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2.5),
                  child: imageChild,
                ),
              ),
            ),
            if (selected)
              Positioned(
                top: -1,
                right: -1,
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0.6, end: 1.0),
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutBack,
                    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: AuthPalette.brand,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.bgWhite, width: 2),
                        boxShadow: [
                          cssShadow(0, 2, 6, const Color(0xFF000000).withValues(alpha: 0.3)),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: const MeetifyyIcon(
                        MeetifyyIcons.check,
                        size: 12,
                        color: Color(0xFFFFFFFF),
                      ),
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

Color _parseHexBg(String hex, Color fallback) {
  final cleaned = hex.trim().replaceFirst('#', '');
  if (cleaned.length != 6) return fallback;
  final rgb = int.tryParse(cleaned, radix: 16);
  return rgb == null ? fallback : Color(0xFF000000 | rgb);
}
