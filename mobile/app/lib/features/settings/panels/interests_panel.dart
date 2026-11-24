import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/session/session_controller.dart';
import '../application/settings_controller.dart';
import '../domain/settings_tree.dart';
import '../widgets/settings_primitives.dart';

/// Interests & Topics panel (`SettingsRoute.jsx` `panel === 'interests'`).
/// Freezes initial selection order on open and pins the liquid-glass
/// `Save Interests` bar at the bottom above the safe-area inset.
class InterestsPanel extends ConsumerStatefulWidget {
  const InterestsPanel({
    super.key,
    required this.onDirtyChanged,
    this.bottomInset = 0,
  });

  final ValueChanged<bool> onDirtyChanged;
  final double bottomInset;

  @override
  ConsumerState<InterestsPanel> createState() => _InterestsPanelState();
}

class _InterestsPanelState extends ConsumerState<InterestsPanel> {
  static const int _maxInterests = 10;

  late Set<String> _initialOrder;
  late Set<String> _baseSelected;
  late List<String> _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _seed(ref.read(sessionControllerProvider).user?.interests ?? const <String>[]);
  }

  void _seed(List<String> saved) {
    _initialOrder = Set<String>.from(saved);
    _baseSelected = Set<String>.from(saved);
    _selected = List<String>.from(saved);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emitDirty();
    });
  }

  bool get _isDirty {
    final current = Set<String>.from(_selected);
    if (current.length != _baseSelected.length) return true;
    return !current.containsAll(_baseSelected);
  }

  void _emitDirty() => widget.onDirtyChanged(_isDirty);

  void _toggle(String label) {
    if (_saving) return;
    if (_selected.contains(label)) {
      setState(() => _selected.remove(label));
      _emitDirty();
      return;
    }
    if (_selected.length >= _maxInterests) {
      ref.read(toastsProvider).error('Maximum 10 interests');
      return;
    }
    setState(() => _selected.add(label));
    _emitDirty();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final toasts = ref.read(toastsProvider);
    try {
      await ref
          .read(settingsControllerProvider.notifier)
          .saveInterests(List<String>.from(_selected));
      if (!mounted) return;
      _baseSelected = Set<String>.from(_selected);
      _emitDirty();
      toasts.success('Interests saved');
    } on ApiFailure catch (err) {
      if (!mounted) return;
      toasts.error(
        err.message.trim().isNotEmpty ? err.message.trim() : "Couldn't save interests",
      );
    } catch (_) {
      if (mounted) toasts.error("Couldn't save interests");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final surface = colors.surfaceScreen(MediaQuery.sizeOf(context).width);
    final settings = ref.watch(settingsControllerProvider).settings;
    final ctrl = ref.read(settingsControllerProvider.notifier);

    ref.listen<List<String>>(
      sessionControllerProvider.select((s) => s.user?.interests ?? const <String>[]),
      (prev, next) {
        if (!_isDirty && !_saving) {
          setState(() => _seed(next));
        }
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(0, 10, 0, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(settingsGutter + 4, 2, settingsGutter + 4, 12),
                  child: Text(
                    'Select up to $_maxInterests topics to customize your experience (${_selected.length}/$_maxInterests)',
                    style: MeetifyyFonts.interStyle(
                      size: 13.5,
                      height: 1.45,
                      color: colors.textMuted,
                    ),
                  ),
                ),
                SettingsCardGroup(
                  children: [
                    SettingsToggleRow(
                      label: 'Show college and course',
                      description: 'Display them as tags on your profile',
                      value: settings.showCollegeOnProfile,
                      onChanged: (next) => unawaited(
                        ctrl.saveToggle(
                          key: 'showCollegeOnProfile',
                          next: next,
                          errorFallback: "Couldn't save the college tag setting",
                        ),
                      ),
                    ),
                  ],
                ),
                for (final category in interestsByCategory) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      settingsGutter + 4,
                      14,
                      settingsGutter + 4,
                      8,
                    ),
                    child: Text(
                      category.title,
                      style: MeetifyyFonts.interStyle(
                        size: TypeScale.sizeSm,
                        weight: TypeScale.medium,
                        height: TypeScale.leadingSnug,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  _TwoRowTagScroller(
                    tags: _orderedForDisplay(category.tags),
                    selected: _selected,
                    onToggle: _toggle,
                  ),
                ],
              ],
            ),
          ),
        ),
        // Pinned bottom bar so Save Interests is always reachable above 140 pills
        Container(
          padding: EdgeInsets.fromLTRB(
            settingsGutter,
            12,
            settingsGutter,
            widget.bottomInset + 12,
          ),
          decoration: BoxDecoration(
            color: surface,
            border: Border(top: BorderSide(color: colors.borderLight)),
          ),
          child: SettingsPrimaryButton(
            label: _saving ? 'Saving…' : 'Save Interests',
            loading: _saving,
            margin: EdgeInsets.zero,
            onPressed: _saving ? null : () => unawaited(_save()),
          ),
        ),
      ],
    );
  }

  List<InterestOption> _orderedForDisplay(List<InterestOption> tags) {
    final pinned = <InterestOption>[];
    final rest = <InterestOption>[];
    for (final tag in tags) {
      if (_initialOrder.contains(tag.label)) {
        pinned.add(tag);
      } else {
        rest.add(tag);
      }
    }
    return [...pinned, ...rest];
  }
}

class _TwoRowTagScroller extends StatelessWidget {
  const _TwoRowTagScroller({
    required this.tags,
    required this.selected,
    required this.onToggle,
  });

  final List<InterestOption> tags;
  final List<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final row1 = <InterestOption>[];
    final row2 = <InterestOption>[];
    for (var i = 0; i < tags.length; i++) {
      if (i.isEven) {
        row1.add(tags[i]);
      } else {
        row2.add(tags[i]);
      }
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: settingsGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < row1.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _InterestPill(
                  option: row1[i],
                  active: selected.contains(row1[i].label),
                  onTap: () => onToggle(row1[i].label),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < row2.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _InterestPill(
                  option: row2[i],
                  active: selected.contains(row2[i].label),
                  onTap: () => onToggle(row2[i].label),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _InterestPill extends StatelessWidget {
  const _InterestPill({
    required this.option,
    required this.active,
    required this.onTap,
  });

  final InterestOption option;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? colors.primary
              : (colors.isDark ? colors.bgAlt : colors.bgWhite),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? colors.primary : colors.borderLight,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              option.emoji,
              style: TextStyle(
                fontSize: 14,
                fontFamilyFallback: MeetifyyFonts.emojiFallback,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              option.label,
              style: MeetifyyFonts.interStyle(
                size: 13.2,
                weight: TypeScale.medium,
                color: active ? const Color(0xFFFFFFFF) : colors.textMain,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
