import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/router/routes.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/system_ui/system_bars.dart';
import '../../../shared/media/viewer/media_viewer_sheet.dart';
import '../../campus/campus.dart';
import '../application/event_detail_controller.dart';
import '../domain/event_date_time.dart';
import '../widgets/event_3d_icons.dart';
import '../widgets/event_skeleton.dart';

/// Full-screen Campus Event Detail view (`/campus/events/:id`,
/// `CampusEventDetailPage.jsx`). BottomNav is hidden on this route.
class CampusEventDetailScreen extends ConsumerWidget {
  const CampusEventDetailScreen({super.key, required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    return SystemBarsRegion(
      dark: colors.isDark,
      child: ColoredBox(
        color: colors.isDark ? const Color(0xFF000000) : colors.bgWhite,
        child: CampusAffiliationGate(
          child: _CampusEventDetailBody(eventId: eventId),
        ),
      ),
    );
  }
}

class _CampusEventDetailBody extends ConsumerWidget {
  const _CampusEventDetailBody({required this.eventId});

  final String eventId;

  void _goBack(BuildContext context) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.campus);
    }
  }

  Future<void> _openRegistration(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final detailAsync = ref.watch(campusEventDetailProvider(eventId));
    final cached = findCachedCampusEvent(ref, eventId);
    final event = detailAsync.maybeWhen(
      data: (v) => v,
      orElse: () => cached,
    );

    if (detailAsync.isLoading && event == null) {
      return const CampusEventDetailSkeleton();
    }

    if (event == null || (detailAsync.hasError && cached == null)) {
      return NotFoundState(
        kind: NotFoundKind.event,
        onAction: () => GoRouter.of(context).go(Routes.home),
      );
    }

    final scope = event.computedState(DateTime.now());
    final isPast = scope == CampusEventScope.past;
    final hasLink = isSafeRegistrationUrl(event.registrationUrl);
    final canRegister = hasLink && !isPast;
    final padding = MediaQuery.paddingOf(context);
    final loader = ref.watch(mediaLoaderProvider);
    final posterSources = loader.signedSources(event.posterUrl);
    final fallbackSources = loader.postThumbSources(event.posterUrl);

    final fallbackHero = Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF9F121A), Color(0xFF5D070C)],
        ),
      ),
      padding: const EdgeInsets.all(24),
      alignment: Alignment.center,
      child: Text(
        event.title,
        textAlign: TextAlign.center,
        style: MeetifyyFonts.changaOneStyle(
          size: 28,
          height: 1.15,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );

    return Column(
      children: [
              // Sticky topbar (`Back` + `Register` / `Ended`).
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  padding.top + 10,
                  16,
                  8,
                ),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      Pressable(
                        onTap: () => _goBack(context),
                        semanticLabel: 'Back',
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: colors.isDark
                                ? const Color(0xFF25252B)
                                : colors.bgSoft,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: colors.isDark
                                  ? const Color.fromRGBO(255, 255, 255, 0.08)
                                  : const Color.fromRGBO(0, 0, 0, 0.06),
                            ),
                          ),
                          alignment: Alignment.center,
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 20,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (hasLink)
                        Pressable(
                          onTap: canRegister
                              ? () => unawaited(
                                    _openRegistration(event.registrationUrl!),
                                  )
                              : null,
                          enabled: canRegister,
                          semanticLabel: canRegister ? 'Register' : 'Ended',
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            decoration: BoxDecoration(
                              color: canRegister
                                  ? colors.primary
                                  : colors.bgSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  canRegister ? 'Register' : 'Ended',
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.8,
                                    weight: FontWeight.w700,
                                    color: canRegister
                                        ? const Color(0xFFFFFFFF)
                                        : colors.textLight,
                                  ),
                                ),
                                if (canRegister) ...[
                                  const SizedBox(width: 6),
                                  const MeetifyyIcon(
                                    MeetifyyIcons.externalLink,
                                    size: 15,
                                    color: Color(0xFFFFFFFF),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    padding.bottom + 36,
                  ),
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Hero(
                        tag: 'campus-event-poster-${event.id}',
                        child: posterSources.isEmpty
                            ? AspectRatio(
                                aspectRatio: 3 / 4,
                                child: fallbackHero,
                              )
                            : GestureDetector(
                                onTap: () => unawaited(
                                  showMediaViewer(
                                    context: context,
                                    items: [
                                      PostMediaItem(
                                        rawSrc: event.posterUrl!,
                                        type: 'image',
                                      ),
                                    ],
                                  ),
                                ),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(minHeight: 240),
                                  child: Image(
                                    image: MediaImage(
                                      ref: event.posterUrl!,
                                      variant: 'event-detail',
                                      sources: posterSources,
                                      loader: loader,
                                    ),
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, _, _) => fallbackSources.isEmpty
                                        ? AspectRatio(
                                            aspectRatio: 3 / 4,
                                            child: fallbackHero,
                                          )
                                        : AspectRatio(
                                            aspectRatio: 3 / 4,
                                            child: Image(
                                              image: MediaImage(
                                                ref: event.posterUrl!,
                                                variant: 'event-card',
                                                sources: fallbackSources,
                                                loader: loader,
                                              ),
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) =>
                                                  fallbackHero,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      event.title,
                      style: MeetifyyFonts.interStyle(
                        size: 26.4,
                        weight: FontWeight.w800,
                        height: 1.2,
                        letterSpacingEm: -0.02,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _EventInfoCard(
                      icon: const Calendar3DIcon(size: 28),
                      subtitle: 'Date',
                      value: formatEventDetailDate(event.startTime, event.endTime),
                    ),
                    const SizedBox(height: 12),
                    _EventInfoCard(
                      icon: const Clock3DIcon(size: 28),
                      subtitle: 'Time',
                      value: formatEventDetailTime(event.startTime, event.endTime),
                    ),
                    if (event.venue != null && event.venue!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _EventInfoCard(
                        icon: const Venue3DIcon(size: 28),
                        subtitle: 'Venue',
                        value: event.venue!,
                      ),
                    ],
                    if (event.hostedBy.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _EventInfoCard(
                        icon: const Organizer3DIcon(size: 28),
                        subtitle: 'Organizer',
                        value: event.hostedBy,
                      ),
                    ],
                    if (event.description != null &&
                        event.description!.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      Text(
                        'About this event',
                        style: MeetifyyFonts.interStyle(
                          size: 16,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        event.description!,
                        style: MeetifyyFonts.interStyle(
                          size: 15,
                          height: 1.55,
                          color: colors.textLight,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
  }
}

class _EventInfoCard extends StatelessWidget {
  const _EventInfoCard({
    required this.icon,
    required this.subtitle,
    required this.value,
  });

  final Widget icon;
  final String subtitle;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: colors.isDark ? const Color(0xFF18181D) : colors.bgSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.borderLight),
      ),
      child: Row(
        children: [
          SizedBox.square(dimension: 34, child: Center(child: icon)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subtitle,
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w500,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: MeetifyyFonts.interStyle(
                    size: 15.2,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
