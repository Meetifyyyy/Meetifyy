import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/share/share_sheet.dart';
import '../../campus/campus.dart';
import '../application/confession_reactions_controller.dart';
import '../application/confessions_controller.dart';
import '../sheets/confession_composer.dart';
import '../widgets/confession_card.dart';
import '../widgets/confessions_deck.dart';
import '../widgets/handle_mark.dart';
import '../widgets/handle_setup.dart';

/// Anonymous campus Confessions flow (`/campus/confessions` &
/// `/campus/confessions/:id`, `ConfessionsPage.jsx`).
class ConfessionsScreen extends ConsumerStatefulWidget {
  const ConfessionsScreen({super.key, this.focusedConfessionId});

  final String? focusedConfessionId;

  @override
  ConsumerState<ConfessionsScreen> createState() => _ConfessionsScreenState();
}

class _ConfessionsScreenState extends ConsumerState<ConfessionsScreen> {
  final ScrollController _scroll = ScrollController();
  late final ConfessionsController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = ref.read(confessionsProvider.notifier);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          _ctrl.enterScreen(
            focusedConfessionId: widget.focusedConfessionId,
          ),
        );
      }
    });
  }

  @override
  void didUpdateWidget(ConfessionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusedConfessionId != widget.focusedConfessionId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(
            _ctrl.enterScreen(
              focusedConfessionId: widget.focusedConfessionId,
            ),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _ctrl.leaveScreen();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) {
      unawaited(ref.read(confessionsProvider.notifier).loadMore());
    }
  }

  void _goBack(BuildContext context) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.campus);
    }
  }

  Future<void> _confirmDelete(Confession target) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete Confession',
      description: 'This confession will be permanently removed.',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    try {
      await ref.read(confessionsProvider.notifier).deleteConfession(target.id);
      ref.read(toastsProvider).success('Confession deleted');
      if (mounted && target.id == widget.focusedConfessionId) {
        context.go(Routes.confessions);
      }
    } on ApiFailure catch (err) {
      ref.read(toastsProvider).error(
            err.message.isNotEmpty
                ? err.message
                : "Couldn't delete it. Try again.",
          );
    } on Object {
      ref.read(toastsProvider).error("Couldn't delete it. Try again.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(confessionsProvider);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 24;

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
      child: CampusAffiliationGate(
        child: Builder(
          builder: (context) {
            if (!state.showHome) {
              if (!state.confirmedNone) {
                if (state.profileError != null) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            "Couldn't open Confessions.",
                            style: MeetifyyFonts.interStyle(
                              size: 16,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 14),
                          ActionButton(
                            label: 'Try again',
                            tone: ActionButtonTone.secondary,
                            onPressed: () => unawaited(
                              ref
                                  .read(confessionsProvider.notifier)
                                  .retryProfile(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return _ConfessionsLoadingShell(
                  onBack: () => _goBack(context),
                );
              }
              if (state.step == OnboardingStep.deck) {
                return ConfessionsDeck(
                  onDone: () => unawaited(
                    ref.read(confessionsProvider.notifier).finishDeck(),
                  ),
                );
              }
              return HandleSetup(
                onBack: () =>
                    ref.read(confessionsProvider.notifier).backToDeck(),
                onCreated: (created) => ref
                    .read(confessionsProvider.notifier)
                    .onProfileCreated(created),
              );
            }

            final handle = state.profile?.handle;
            final focused = state.focused;
            final feedItems = focused == null
                ? state.items
                : [
                    for (final c in state.items)
                      if (c.id != focused.id) c,
                  ];

            return Column(
              children: [
                CampusCompactHeader(
                  title: 'Confessions',
                  onBack: () => _goBack(context),
                  trailing: [
                    _HandleHeaderPill(handle: handle),
                  ],
                ),
                Expanded(
                  child: PullToRefresh(
                    onRefresh: () =>
                        ref.read(confessionsProvider.notifier).refreshFeed(),
                    child: ListView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(10, 8, 10, bottomPad),
                      children: [
                        ConfessionComposerTrigger(
                          handle: handle,
                          onOpen: () => unawaited(
                            showConfessionComposerSheet(context),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (state.focusedLoading && focused == null) ...[
                          const _ConfessionCardSkeleton(short: false),
                          const SizedBox(height: 8),
                        ] else if (state.focusedMissing) ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: colors.borderLight),
                            ),
                            child: Text(
                              'This confession is no longer available.',
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 13.8,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ] else if (focused != null) ...[
                          ConfessionCard(
                            confession: focused,
                            highlight: true,
                            onReact: (next) => ref
                                .read(confessionReactionsProvider.notifier)
                                .react(focused, next),
                            onShare: () => unawaited(
                              showShareConfessionSheet(
                                context: context,
                                confession: focused,
                              ),
                            ),
                            onReport: () => unawaited(
                              showReportSheet(
                                context: context,
                                targetType: ReportTargetType.confession,
                                targetId: focused.id,
                                targetTitle: '@${focused.handle}',
                                targetSnippet: focused.content,
                              ),
                            ),
                            onDelete: () => unawaited(_confirmDelete(focused)),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (state.feedLoading && state.items.isEmpty) ...[
                          const _ConfessionCardSkeleton(short: false),
                          const SizedBox(height: 8),
                          const _ConfessionCardSkeleton(short: true),
                          const SizedBox(height: 8),
                          const _ConfessionCardSkeleton(short: false),
                        ] else if (feedItems.isEmpty && focused == null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 34,
                            ),
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: colors.borderLight),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  'Nothing confessed yet',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 16,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Be the first voice on campus.',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 14,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          for (var i = 0; i < feedItems.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            ConfessionCard(
                              confession: feedItems[i],
                              onReact: (next) => ref
                                  .read(confessionReactionsProvider.notifier)
                                  .react(feedItems[i], next),
                              onShare: () => unawaited(
                                showShareConfessionSheet(
                                  context: context,
                                  confession: feedItems[i],
                                ),
                              ),
                              onReport: () => unawaited(
                                showReportSheet(
                                  context: context,
                                  targetType: ReportTargetType.confession,
                                  targetId: feedItems[i].id,
                                  targetTitle: '@${feedItems[i].handle}',
                                  targetSnippet: feedItems[i].content,
                                ),
                              ),
                              onDelete: () => unawaited(
                                _confirmDelete(feedItems[i]),
                              ),
                            ),
                          ],
                        ],
                        if (state.loadingMore) ...[
                          const SizedBox(height: 16),
                          Center(
                            child: MeetifyySpinner(
                              size: 20,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HandleHeaderPill extends StatelessWidget {
  const _HandleHeaderPill({required this.handle});

  final String? handle;

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: screenW * 0.52),
      child: Container(
        height: 34,
        padding: const EdgeInsets.fromLTRB(3, 2, 12, 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.22),
          ),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.fromRGBO(255, 255, 255, 0.2),
              Color.fromRGBO(255, 255, 255, 0.09),
            ],
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HandleMark(handle: handle, size: 26),
            const SizedBox(width: 7),
            if (handle != null && handle!.isNotEmpty)
              Flexible(
                child: Text(
                  '@$handle',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    weight: FontWeight.w700,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              )
            else
              Container(
                width: 72,
                height: 9,
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(255, 255, 255, 0.28),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ConfessionsLoadingShell extends StatelessWidget {
  const _ConfessionsLoadingShell({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        CampusCompactHeader(title: 'Confessions', onBack: onBack),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
            children: const [
              _ConfessionCardSkeleton(short: false),
              SizedBox(height: 8),
              _ConfessionCardSkeleton(short: true),
              SizedBox(height: 8),
              _ConfessionCardSkeleton(short: false),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConfessionCardSkeleton extends StatelessWidget {
  const _ConfessionCardSkeleton({required this.short});

  final bool short;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Skeleton.circle(size: 40),
              SizedBox(width: 11),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Skeleton.text(width: 96, height: 12),
                  SizedBox(height: 6),
                  Skeleton.text(width: 44, height: 10),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Skeleton.text(width: double.infinity, height: 14),
          const SizedBox(height: 8),
          Skeleton.text(width: short ? 160 : 240, height: 14),
          const SizedBox(height: 16),
          const Row(
            children: [
              Skeleton(width: 78, height: 30, radius: 999),
              Spacer(),
              Skeleton(width: 72, height: 30, radius: 999),
            ],
          ),
        ],
      ),
    );
  }
}
