import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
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
import '../../../shared/widgets/floating_glass_card.dart';
import '../../campus/campus.dart';
import '../application/event_detail_controller.dart';
import '../domain/event_date_time.dart';
import '../widgets/event_card.dart';
import '../widgets/event_facts.dart';
import '../widgets/event_skeleton.dart';

/// Full-screen Campus Event Detail view (`/campus/events/:id`,
/// `CampusEventDetailPage.jsx`). BottomNav is hidden on this route.
class CampusEventDetailScreen extends ConsumerWidget {
  const CampusEventDetailScreen({super.key, required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The page sets the navigation bar's icons; the poster (below) claims the
    // status bar with light icons over its darkened top.
    return SystemBarsRegion(
      child: ColoredBox(
        color: CampusPalette.page(context.colors),
        child: CampusAffiliationGate(
          child: _CampusEventDetailBody(eventId: eventId),
        ),
      ),
    );
  }
}

class _CampusEventDetailBody extends ConsumerStatefulWidget {
  const _CampusEventDetailBody({required this.eventId});

  final String eventId;

  @override
  ConsumerState<_CampusEventDetailBody> createState() => _CampusEventDetailBodyState();
}

/// Opening is kept free of rebuilds: the fresh copy of the event is fetched
/// from the first frame, but while the route is still animating in the page
/// shows the copy already in the list (same poster, same text) and applies
/// the server's copy only once the transition has settled. Without this the
/// reply (100-300 ms) landed mid-animation and re-laid-out the whole page.
class _CampusEventDetailBodyState extends ConsumerState<_CampusEventDetailBody> {
  String get eventId => widget.eventId;

  bool _settled = false;
  Animation<double>? _routeAnimation;
  ProviderSubscription<AsyncValue<CampusEvent?>>? _keepAlive;
  final ValueNotifier<double> _scrollOffset = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    // Starts the fetch now and keeps the auto-dispose provider alive,
    // without rebuilding this page when it answers.
    _keepAlive = ref.listenManual(campusEventDetailProvider(eventId), (_, _) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (animation == _routeAnimation) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = animation;
    if (animation == null || animation.isCompleted) {
      _settled = true;
    } else {
      animation.addStatusListener(_onRouteStatus);
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status.isCompleted && !_settled && mounted) setState(() => _settled = true);
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _keepAlive?.close();
    _scrollOffset.dispose();
    super.dispose();
  }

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
  Widget build(BuildContext context) {
    final colors = context.colors;
    final cached = findCachedCampusEvent(ref, eventId);
    // With a list copy to show, the server's answer waits for the route to
    // settle; with none (a shared link), it is shown as soon as it comes.
    final detailAsync = _settled || cached == null
        ? ref.watch(campusEventDetailProvider(eventId))
        : AsyncValue<CampusEvent?>.data(cached);
    final event = detailAsync.maybeWhen(
      data: (v) => v,
      orElse: () => cached,
    );

    if (detailAsync.isLoading && event == null) {
      return CampusEventDetailSkeleton(onBack: () => _goBack(context));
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
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final safeBottom = padding.bottom > 0 ? padding.bottom : viewPadding.bottom;
    final loader = ref.watch(mediaLoaderProvider);
    final posterSources = loader.signedSources(event.posterUrl);
    final fallbackSources = loader.postThumbSources(event.posterUrl);

    final fallbackPoster = ColoredBox(
      color: CampusPalette.cycle(event.id.hashCode),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            event.title,
            textAlign: TextAlign.center,
            style: campusHeading(30, CampusPalette.ink),
          ),
        ),
      ),
    );

    Widget poster() {
      if (posterSources.isEmpty) return AspectRatio(aspectRatio: 4 / 5, child: fallbackPoster);
      return GestureDetector(
        onTap: () => unawaited(
          showMediaViewer(
            context: context,
            items: [PostMediaItem(rawSrc: event.posterUrl!, type: 'image')],
          ),
        ),
        // 4:5, the frame the poster is chosen in on the create-event form.
        child: AspectRatio(
          aspectRatio: CampusEventCard.aspect,
          child: Image(
            image: MediaImage(ref: event.posterUrl!, variant: 'event-poster', sources: posterSources, loader: loader),
            fit: BoxFit.cover,
            alignment: Alignment.center,
            filterQuality: FilterQuality.medium,
            width: double.infinity,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallbackSources.isEmpty
                ? AspectRatio(aspectRatio: 4 / 5, child: fallbackPoster)
                : AspectRatio(
                    aspectRatio: 4 / 5,
                    child: Image(
                      image: MediaImage(ref: event.posterUrl!, variant: 'event-card', sources: fallbackSources, loader: loader),
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => fallbackPoster,
                    ),
                  ),
          ),
        ),
      );
    }

    final barHeight = hasLink ? 56.0 + 24 + safeBottom : safeBottom;

    // The bars' icons come from the scroll position, never from whatever is
    // under the bar at that moment: during the centre-zoom opening the page is
    // scaled down, so the bar briefly sat over the page instead of the poster
    // and the icons flickered light → dark → light. Light status icons while
    // the poster is under the bar; the theme's once it has scrolled away. The
    // navigation bar always follows the theme (it sits over the page).
    final posterHeight = MediaQuery.sizeOf(context).width / CampusEventCard.aspect;
    final themed = SystemOverlays.forBackground(dark: colors.isDark);
    final overPoster = SystemOverlays.onDark.copyWith(
      systemNavigationBarIconBrightness: themed.systemNavigationBarIconBrightness,
    );

    return ValueListenableBuilder<double>(
      valueListenable: _scrollOffset,
      builder: (context, offset, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: offset < posterHeight - padding.top ? overPoster : themed,
        child: child!,
      ),
      child: Stack(
      children: [
        NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) {
            if (n.depth == 0) _scrollOffset.value = n.metrics.pixels;
            return false;
          },
          child: ListView(
          padding: EdgeInsets.only(bottom: barHeight + 28),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            // The poster runs to the top and both sides; only its bottom is rounded.
            Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
                  child: poster(),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: padding.top + 70,
                  child: const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x73000000), Color(0x00000000)],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 20, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isPast)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: CampusPalette.control(colors), borderRadius: BorderRadius.circular(999)),
                        child: Text('This event has ended',
                            style: MeetifyyFonts.interStyle(size: 12, weight: FontWeight.w700, color: colors.textMuted)),
                      ),
                    ),
                  Text(event.title, style: campusHeading(30, colors.textMain, height: 1.08)),
                  const SizedBox(height: 16),
                  CampusEventFacts(event: event),
                  if (event.description != null && event.description!.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text('About', style: campusHeading(18.5, colors.textMain)),
                    const SizedBox(height: 10),
                    FloatingGlassCard(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          event.description!,
                          style: MeetifyyFonts.interStyle(size: 15, height: 1.55, color: colors.textLight),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        ),
        // Same spot as every Campus back button (16 px in, 12 px under the
        // status bar); frosted so it stays legible over any cover photo.
        Positioned(
          top: padding.top + 12,
          left: 16,
          child: ClipOval(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: CampusHeaderSquareButton(
                icon: MeetifyyIcons.chevronLeft,
                semanticLabel: 'Back to Events',
                onTap: () => _goBack(context),
              ),
            ),
          ),
        ),
        if (hasLink)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(12, 12, 12, safeBottom + 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    CampusPalette.page(colors).withValues(alpha: 0),
                    CampusPalette.page(colors),
                  ],
                  stops: const [0, 0.35],
                ),
              ),
              child: Pressable(
                onTap: canRegister ? () => unawaited(_openRegistration(event.registrationUrl!)) : null,
                enabled: canRegister,
                semanticLabel: canRegister ? 'Register' : 'Ended',
                child: Container(
                  height: 56,
                  decoration: BoxDecoration(
                    color: canRegister ? CampusPalette.accentStrongFor(colors) : CampusPalette.control(colors),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        canRegister ? 'Register' : 'Ended',
                        style: MeetifyyFonts.interStyle(
                          size: 16,
                          weight: FontWeight.w800,
                          color: canRegister ? CampusPalette.onAccentStrong : colors.textMuted,
                        ),
                      ),
                      if (canRegister) ...[
                        const SizedBox(width: 8),
                        const MeetifyyIcon(MeetifyyIcons.externalLink, size: 16, color: CampusPalette.onAccentStrong),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
      ),
    );
  }
}
