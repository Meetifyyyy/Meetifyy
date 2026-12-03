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
import '../../../shared/widgets/floating_glass_card.dart';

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

  /// The card built for each confession, reused while that confession is
  /// unchanged: a live reaction then rebuilds one card, not every one on
  /// screen.
  final Map<String, (Confession, Widget)> _cards = {};

  @override
  void initState() {
    super.initState();
    _ctrl = ref.read(confessionsProvider.notifier)..openScreen();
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

  Widget _cardFor(Confession confession) {
    final held = _cards[confession.id];
    if (held != null && identical(held.$1, confession)) return held.$2;
    final card = _buildCard(confession);
    _cards[confession.id] = (confession, card);
    return card;
  }

  Widget _buildCard(Confession confession, {bool highlight = false}) => ConfessionCard(
        confession: confession,
        highlight: highlight,
        onReact: (next) => ref.read(confessionReactionsProvider.notifier).react(confession, next),
        onShare: () => unawaited(
          showShareConfessionSheet(context: context, confession: confession),
        ),
        onReport: () => unawaited(
          showReportSheet(
            context: context,
            targetType: ReportTargetType.confession,
            targetId: confession.id,
            targetTitle: '@${confession.handle}',
            targetSnippet: confession.content,
          ),
        ),
        onDelete: () => unawaited(_confirmDelete(confession)),
      );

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
      color: CampusPalette.page(colors),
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

            const gap = SizedBox(height: 8);
            // Everything above the confessions themselves.
            final leading = <Widget>[
              ConfessionComposerTrigger(
                handle: handle,
                onOpen: () => unawaited(showConfessionComposerSheet(context)),
              ),
              gap,
              if (state.focusedLoading && focused == null) ...const [
                _ConfessionCardSkeleton(short: false),
                gap,
              ] else if (state.focusedMissing) ...[
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'This confession is no longer available.',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(size: 13.8, color: colors.textMuted),
                  ),
                ),
                gap,
              ] else if (focused != null) ...[
                _buildCard(focused, highlight: true),
                gap,
              ],
              if (!state.feedLoaded && state.feedError != null && !state.feedLoading)
                ErrorState(
                  message: "Couldn't load confessions.",
                  onRetry: () => unawaited(ref.read(confessionsProvider.notifier).refreshFeed()),
                )
              else if (!state.feedLoaded) ...const [
                _ConfessionCardSkeleton(short: false),
                gap,
                _ConfessionCardSkeleton(short: true),
                gap,
                _ConfessionCardSkeleton(short: false),
              ] else if (feedItems.isEmpty && focused == null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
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
                        style: MeetifyyFonts.interStyle(size: 14, color: colors.textMuted),
                      ),
                    ],
                  ),
                ),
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
                    ringBackdrop: CampusPalette.pullBackdrop,
                    ringTrack: CampusPalette.pullTrack,
                    onRefresh: () =>
                        ref.read(confessionsProvider.notifier).refreshFeed(),
                    child: ListView.builder(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(10, 8, 10, bottomPad),
                      itemCount: leading.length + feedItems.length + (state.loadingMore ? 1 : 0),
                      // New confessions arrive on top: each card keeps its
                      // own state (and is not rebuilt) as it moves down.
                      findChildIndexCallback: (key) {
                        if (key is! ValueKey<String>) return null;
                        final at = feedItems.indexWhere((c) => c.id == key.value);
                        return at < 0 ? null : leading.length + at;
                      },
                      itemBuilder: (context, index) {
                        if (index < leading.length) return leading[index];
                        final at = index - leading.length;
                        if (at >= feedItems.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Center(
                              child: MeetifyySpinner(size: 20, color: colors.textMuted),
                            ),
                          );
                        }
                        final confession = feedItems[at];
                        return Padding(
                          key: ValueKey<String>(confession.id),
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _cardFor(confession),
                        );
                      },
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
    final colors = context.colors;
    final screenW = MediaQuery.sizeOf(context).width;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: screenW * 0.52),
      child: SizedBox(
        height: 36,
        child: Container(
          decoration: CampusPalette.darkButtonDecoration(colors),
          padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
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
                      color: CampusPalette.onDarkButton,
                    ),
                  ),
                )
              else
                Container(
                  width: 72,
                  height: 9,
                  decoration: BoxDecoration(
                    color: const Color(0x40FFFFFF),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
            ],
          ),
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
        // Same header as the loaded page (handle pill, still a placeholder)
        // so the title doesn't start centred and then jump left.
        CampusCompactHeader(
          title: 'Confessions',
          onBack: onBack,
          trailing: const [_HandleHeaderPill(handle: null)],
        ),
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
    return FloatingGlassCard(
      child: Padding(
      padding: const EdgeInsets.all(14),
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
      ),
    );
  }
}
