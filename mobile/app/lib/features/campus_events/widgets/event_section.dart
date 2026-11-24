import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../application/events_controller.dart';
import '../sheets/event_form_sheet.dart';
import 'event_card.dart';
import 'event_skeleton.dart';

/// Horizontal carousel of Campus Events for one [scope] (`CampusEventSection.jsx`).
class CampusEventSection extends ConsumerStatefulWidget {
  const CampusEventSection({
    super.key,
    required this.scope,
    this.title,
    this.leading,
    this.showHeader = true,
    this.showCount = false,
    this.emptyText = 'No events here yet.',
    this.canManage = false,
    this.hideWhenEmpty = false,
  });

  final CampusEventScope scope;
  final String? title;
  final Widget? leading;
  final bool showHeader;
  final bool showCount;
  final String emptyText;
  final bool canManage;
  final bool hideWhenEmpty;

  @override
  ConsumerState<CampusEventSection> createState() => _CampusEventSectionState();
}

class _CampusEventSectionState extends ConsumerState<CampusEventSection> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref.read(campusEventsProvider(widget.scope).notifier).ensureLoaded(),
        );
      }
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 260) {
      unawaited(
        ref.read(campusEventsProvider(widget.scope).notifier).loadMore(),
      );
    }
  }

  Future<void> _deleteEvent(CampusEvent event) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete Event',
      description: '"${event.title}" will be permanently removed.',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(apiProvider).campusEvents.delete(event.id);
      removeEventAcrossScopes(ref, event.id);
      ref.read(toastsProvider).success('Event deleted');
    } on ApiFailure catch (err) {
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : "Couldn't delete event",
          );
    } on Object {
      ref.read(toastsProvider).error("Couldn't delete event");
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(campusEventsProvider(widget.scope));

    if (widget.hideWhenEmpty && !state.loading && state.events.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showHeader && widget.title != null) ...[
          Row(
            children: [
              if (widget.leading != null) ...[
                widget.leading!,
                const SizedBox(width: 8),
              ],
              Text(
                widget.title!,
                style: MeetifyyFonts.changaOneStyle(
                  size: 19.2,
                  letterSpacingEm: -0.01,
                  color: colors.textMain,
                ),
              ),
              if (widget.showCount && state.events.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${state.events.length}',
                    style: MeetifyyFonts.interStyle(
                      size: 12,
                      weight: FontWeight.w700,
                      color: colors.textLight,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (state.loading && state.events.isEmpty)
          const CampusEventCarouselSkeleton()
        else if (state.events.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              widget.emptyText,
              style: MeetifyyFonts.interStyle(
                size: 14,
                color: colors.textMuted,
              ),
            ),
          )
        else
          Builder(
            builder: (context) {
              final extraText =
                  (MediaQuery.textScalerOf(context).scale(38) - 38)
                      .clamp(0.0, 48.0)
                      .toDouble();
              return SizedBox(
                height: 326 + extraText,
                child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: state.events.length + (state.loadingMore ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(width: 13.6),
              itemBuilder: (context, index) {
                if (index >= state.events.length) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: MeetifyySpinner(size: 20),
                    ),
                  );
                }
                final ev = state.events[index];
                return CampusEventCard(
                  event: ev,
                  canManage: widget.canManage,
                  onTap: () => unawaited(
                    context.push<void>(
                      Routes.campusEvent(ev.id),
                      extra: const PageOpen(),
                    ),
                  ),
                  onEdit: widget.canManage
                      ? () => unawaited(
                            showCampusEventFormSheet(context, event: ev),
                          )
                      : null,
                  onDelete:
                      widget.canManage ? () => unawaited(_deleteEvent(ev)) : null,
                );
              },
            ),
              );
            },
          ),
      ],
    );
  }
}
