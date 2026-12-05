import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../application/colleges_provider.dart';
import '../sheets/request_college_sheet.dart';
import 'campus_hero.dart';
import 'campus_skeleton.dart';
import 'college_logo.dart';
import '../../../core/network/retry_hint.dart';

const int _searchThreshold = 8;

/// Step one of joining Campus (`CollegePicker.jsx`).
class CollegePicker extends ConsumerStatefulWidget {
  const CollegePicker({
    super.key,
    required this.onSelect,
    this.onCancel,
  });

  final ValueChanged<CollegeOption> onSelect;
  final VoidCallback? onCancel;

  @override
  ConsumerState<CollegePicker> createState() => _CollegePickerState();
}

class _CollegePickerState extends ConsumerState<CollegePicker> {
  final TextEditingController _queryCtrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  String _query = '';

  @override
  void dispose() {
    _queryCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final collegesAsync = ref.watch(collegesProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final surface = colors.isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

    return SystemBarsRegion(
      dark: colors.isDark,
      child: ColoredBox(
        color: surface,
        child: KeyboardPadding(base: 0, child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            collegesAsync.when(
              // A failure on screen stays up while it is retried (the button spins).
              skipLoadingOnReload: true,
              loading: () => const SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(child: CampusHero()),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: CollegePickerSkeletonGrid(),
                    ),
                  ),
                ],
              ),
              error: (error, _) => SliverMainAxisGroup(
                slivers: [
                  const SliverToBoxAdapter(child: CampusHero()),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _PickerState(
                      icon: isConnectionFailure(error) ? MeetifyyIcons.wifiOff : MeetifyyIcons.alertCircle,
                      title: "Couldn't load colleges",
                      body: retryHint(error),
                      action: ActionButton(
                        label: collegesAsync.isLoading
                            ? 'Retrying…'
                            : 'Try again',
                        tone: ActionButtonTone.secondary,
                        icon: MeetifyyIcons.refreshCw,
                        onPressed: collegesAsync.isLoading
                            ? null
                            : () => ref.invalidate(collegesProvider),
                      ),
                    ),
                  ),
                ],
              ),
              data: (colleges) {
                final showSearch = colleges.length > _searchThreshold;
                final term = _query.trim().toLowerCase();
                final visible = term.isEmpty
                    ? colleges
                    : [
                        for (final c in colleges)
                          if (c.name.toLowerCase().contains(term)) c,
                      ];

                return SliverMainAxisGroup(
                  slivers: [
                    if (showSearch)
                      SliverToBoxAdapter(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(bottom: 20),
                              child: CampusHero(),
                            ),
                            Positioned(
                              left: 12,
                              right: 12,
                              bottom: 0,
                              child: _GlassCollegeSearchField(
                                controller: _queryCtrl,
                                focusNode: _focus,
                                onChanged: (v) => setState(() => _query = v),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      const SliverToBoxAdapter(child: CampusHero()),
                    if (colleges.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _PickerState(
                          icon: MeetifyyIcons.graduationCap,
                          title: 'No colleges yet',
                          body: "Add yours and we'll let you know when it opens.",
                          action: ActionButton(
                            label: 'Add your campus',
                            tone: ActionButtonTone.primary,
                            icon: MeetifyyIcons.plus,
                            onPressed: () => unawaited(
                              showRequestCollegeSheet(
                                context,
                                initialCollegeName: _query.trim(),
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (visible.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _PickerState(
                          icon: MeetifyyIcons.search,
                          title: 'No match for “${_query.trim()}”',
                          body: 'Check the spelling, or add it.',
                          action: ActionButton(
                            label: 'Add your campus',
                            tone: ActionButtonTone.secondary,
                            icon: MeetifyyIcons.plus,
                            onPressed: () => unawaited(
                              showRequestCollegeSheet(
                                context,
                                initialCollegeName: _query.trim(),
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          showSearch ? 0 : 12,
                          12,
                          12,
                        ),
                        sliver: SliverGrid.builder(
                          itemCount: visible.length,
                          // Square at the default font size; taller as the
                          // text grows, so a three-line name is never clipped
                          // (D-099).
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: 1 /
                                (1 + 0.4 * (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0.0, 2.0)),
                          ),
                          itemBuilder: (context, index) {
                            final college = visible[index];
                            return _CollegeSquareCard(
                              college: college,
                              onTap: () => widget.onSelect(college),
                            );
                          },
                        ),
                      ),
                    if (colleges.isNotEmpty && visible.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                          child: RequestCollegeCard(
                            initialCollegeName: _query.trim(),
                          ),
                        ),
                      ),
                    if (widget.onCancel != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Center(
                            child: Pressable(
                              onTap: widget.onCancel,
                              semanticLabel: 'Keep my current college email',
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Text(
                                  'Keep my current college email',
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.6,
                                    weight: FontWeight.w600,
                                    color: colors.primaryInk,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: KeyboardClearance(base: bottomInset + 72),
                      ),
                    ),
                  ],
                );
              },
            ),
          ]),
        ),
      ),
    );
  }
}

class _GlassCollegeSearchField extends StatelessWidget {
  const _GlassCollegeSearchField({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = colors.isDark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(27),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: FieldTapArea(focusNode: focusNode, child: Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 17.6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(27),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? const [
                      Color.fromRGBO(255, 255, 255, 0.2),
                      Color.fromRGBO(255, 255, 255, 0.07),
                    ]
                  : const [
                      Color.fromRGBO(255, 255, 255, 0.62),
                      Color.fromRGBO(255, 255, 255, 0.34),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? const Color.fromRGBO(255, 255, 255, 0.22)
                  : const Color.fromRGBO(255, 255, 255, 0.9),
              width: 1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(15, 23, 42, 0.14),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              MeetifyyIcon(
                MeetifyyIcons.search,
                size: 16,
                color: colors.textMain.withValues(alpha: 0.7),
              ),
              const SizedBox(width: 9.6),
              Expanded(
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => controller.text.isEmpty
                          ? Text(
                              'Search colleges',
                              style: MeetifyyFonts.interStyle(
                                size: 16,
                                color: colors.textMain.withValues(alpha: 0.65),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    EditableText(
                      controller: controller,
                      focusNode: focusNode,
                      maxLines: 1,
                      style: MeetifyyFonts.interStyle(
                        size: 16,
                        color: colors.textMain,
                      ),
                      cursorColor: colors.primaryInk,
                      backgroundCursorColor: colors.textLight,
                      selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                      selectionControls: materialTextSelectionHandleControls,
                      contextMenuBuilder: (ctx, state) =>
                          AdaptiveTextSelectionToolbar.editableText(
                        editableTextState: state,
                      ),
                      onChanged: onChanged,
                    ),
                  ],
                ),
              ),
              if (controller.text.isNotEmpty)
                Pressable(
                  onTap: () {
                    controller.clear();
                    onChanged('');
                  },
                  semanticLabel: 'Clear college search',
                  child: MeetifyyIcon(
                    MeetifyyIcons.x,
                    size: 16,
                    color: colors.textMuted,
                  ),
                ),
            ],
          ),
        )),
      ),
    );
  }
}

class _CollegeSquareCard extends StatelessWidget {
  const _CollegeSquareCard({required this.college, required this.onTap});

  final CollegeOption college;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = colors.isDark;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.97,
      semanticLabel: college.name,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final logoSize = (constraints.maxWidth * 0.52).clamp(64.0, 92.0);
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 9.6, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              border: isDark
                  ? null
                  : Border.all(
                      color: const Color.fromRGBO(15, 23, 42, 0.22),
                      width: 0.5,
                    ),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? const [
                        Color.fromRGBO(255, 255, 255, 0.2),
                        Color.fromRGBO(255, 255, 255, 0.07),
                      ]
                    : const [
                        Color.fromRGBO(255, 255, 255, 0.95),
                        Color.fromRGBO(236, 240, 246, 0.8),
                      ],
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CollegeLogo(
                  name: college.name,
                  logoUrl: college.logoUrl,
                  size: logoSize,
                  radius: logoSize * 0.28,
                ),
                const SizedBox(height: 11),
                Text(
                  college.name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: MeetifyyFonts.interStyle(
                    size: 14.1,
                    weight: FontWeight.w600,
                    height: 1.3,
                    color: colors.textMain,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PickerState extends StatelessWidget {
  const _PickerState({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconPathData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colors.isDark
                    ? const Color.fromRGBO(255, 255, 255, 0.06)
                    : colors.bgSoft,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(icon, size: 24, color: colors.textLight),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 16.8,
                weight: FontWeight.w700,
                height: 1.3,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14.4,
                height: 1.5,
                color: colors.textLight,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
