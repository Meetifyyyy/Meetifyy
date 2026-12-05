import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/media/voice_recorder.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/media/video/video_source_resolver.dart';

final RegExp _videoExtRegex = RegExp(
  r'\.(mp4|webm|ogv|mov|m4v)(?:[?#]|$)',
  caseSensitive: false,
);

/// Returns a usable image poster ref, ignoring empty strings, identical
/// references to [mediaUrl], and video URLs mistakenly stored as thumbnails.
String? sanitizeVideoPosterUrl(String? thumbUrl, [String? mediaUrl]) {
  final t = thumbUrl?.trim();
  if (t == null || t.isEmpty) return null;
  if (mediaUrl != null && t == mediaUrl.trim()) return null;
  if (_videoExtRegex.hasMatch(t)) return null;
  return t;
}

bool isLocalFileRef(String? ref) {
  if (ref == null) return false;
  final t = ref.trim();
  if (t.isEmpty) return false;
  if (t.startsWith('/api/')) return false;
  return t.startsWith('/') || t.startsWith('file://');
}

String stripFileScheme(String path) =>
    path.startsWith('file://') ? path.substring('file://'.length) : path;

String formatMediaDurationSec(double? seconds) {
  final s = (seconds ?? 0).floor().clamp(0, 86400);
  final mins = s ~/ 60;
  final rem = (s % 60).toString().padLeft(2, '0');
  return '$mins:$rem';
}

String formatCompactCount(num n) {
  final val = n.toDouble();
  if (val >= 1000000) {
    final s = (val / 1000000).toStringAsFixed(1);
    return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s}M';
  }
  if (val >= 1000) {
    final s = (val / 1000).toStringAsFixed(1);
    return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s}K';
  }
  return '${n.round()}';
}

String formatRelativeShort(String? isoOrRaw) {
  if (isoOrRaw == null || isoOrRaw.trim().isEmpty) return '';
  final dt = DateTime.tryParse(isoOrRaw.trim())?.toLocal();
  if (dt == null) return '';
  final diff = DateTime.now().difference(dt);
  if (diff.inSeconds < 60) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[dt.month - 1]} ${dt.day}';
}

/// Unavailable / failed-to-load media placeholder (`MediaUnavailable.jsx`).
class ChatMediaUnavailable extends StatelessWidget {
  const ChatMediaUnavailable({
    super.key,
    required this.isVideo,
    this.isGone = false,
    this.onRetry,
    this.compact = false,
  });

  final bool isVideo;
  final bool isGone;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final badgeBg = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.08)
        : const Color.fromRGBO(0, 0, 0, 0.06);
    final title = isVideo
        ? (isGone ? 'Video unavailable' : "Video couldn't load")
        : (isGone ? 'Photo unavailable' : "Photo couldn't load");

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF1F2024) : colors.bgSoft,
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(compact ? 6 : 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 28 : 36,
                height: compact ? 28 : 36,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: MeetifyyIcon(
                    isVideo ? MeetifyyIcons.video : MeetifyyIcons.imageOff,
                    size: compact ? 14 : 16,
                    color: colors.textMuted,
                  ),
                ),
              ),
              SizedBox(height: compact ? 4 : 7),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(
                  size: compact ? 10.5 : 12,
                  weight: FontWeight.w500,
                  color: colors.textMuted,
                ),
              ),
              if (!isGone && onRetry != null && !compact) ...[
                const SizedBox(height: 8),
                Pressable(
                  onTap: onRetry,
                  semanticLabel: 'Retry loading media',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: colors.isDark
                          ? const Color(0xFF2D2E35)
                          : const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: colors.borderLight),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MeetifyyIcon(
                          MeetifyyIcons.refreshCw,
                          size: 12,
                          color: colors.textMain,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Retry',
                          style: MeetifyyFonts.interStyle(
                            size: 11.5,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pulsing loading tile with centered subtle image glyph matching `SignedChatImage`.
class ChatMediaLoadingTile extends StatefulWidget {
  const ChatMediaLoadingTile({
    super.key,
    this.isVideo = false,
    this.iconSize = 22,
  });

  final bool isVideo;
  final double iconSize;

  @override
  State<ChatMediaLoadingTile> createState() => _ChatMediaLoadingTileState();
}

class _ChatMediaLoadingTileState extends State<ChatMediaLoadingTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    lowerBound: 0.45,
    upperBound: 1.0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
      _pulse.value = 0.85;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bg = colors.isDark ? const Color(0xFF252730) : const Color(0xFFE4E4EA);
    return FadeTransition(
      opacity: _pulse,
      child: ColoredBox(
        color: bg,
        child: Center(
          child: MeetifyyIcon(
            widget.isVideo ? MeetifyyIcons.video : MeetifyyIcons.imageIcon,
            size: widget.iconSize,
            color: colors.textMuted.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

/// What a picture shows while the phone has no network and the picture was never
/// kept on disk: a still tile with a quiet glyph. No text, no retry button, no
/// animation: it loads by itself when the network returns.
class ChatMediaOfflineTile extends StatelessWidget {
  const ChatMediaOfflineTile({super.key, this.isVideo = false, this.iconSize = 22});

  final bool isVideo;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ColoredBox(
      color: colors.isDark ? const Color(0xFF252730) : const Color(0xFFE4E4EA),
      child: Center(
        child: MeetifyyIcon(
          isVideo ? MeetifyyIcons.video : MeetifyyIcons.imageIcon,
          size: iconSize,
          color: colors.textMuted.withValues(alpha: 0.35),
        ),
      ),
    );
  }
}

/// Signed image renderer for chat messages & previews with automatic
/// `[primaryRef] -> [fallbackRef]` fallback chain, loading shimmer, natural
/// dimension callback, local file support, and [ChatMediaUnavailable] retry state.
class SignedChatImage extends ConsumerStatefulWidget {
  const SignedChatImage({
    super.key,
    required this.primaryRef,
    this.fallbackRef,
    this.variant = 'chat-image',
    this.fit = BoxFit.cover,
    this.isVideo = false,
    this.compactUnavailable = false,
    this.maxDecodeDimension = 720,
    this.onDimensionsResolved,
    this.onFailed,
  });

  final String? primaryRef;
  final String? fallbackRef;
  final String variant;
  final BoxFit fit;
  final bool isVideo;
  final bool compactUnavailable;
  final int maxDecodeDimension;
  final ValueChanged<({int width, int height})>? onDimensionsResolved;
  final VoidCallback? onFailed;

  @override
  ConsumerState<SignedChatImage> createState() => _SignedChatImageState();
}

class _SignedChatImageState extends ConsumerState<SignedChatImage> {
  int _retryEpoch = 0;
  bool _failed = false;

  /// The load failed with no network: a quiet tile until the network returns.
  bool _waitingForNetwork = false;
  bool _isGone = false;
  bool _reportedDims = false;
  String? _reportedFailureKey;
  String? _pendingProbeIdentity;
  ImageStream? _dimStream;
  ImageStreamListener? _dimListener;

  String get _cacheIdentity =>
      '${widget.primaryRef ?? ''}::${widget.fallbackRef ?? ''}::$_retryEpoch';

  @override
  void didUpdateWidget(SignedChatImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.primaryRef != widget.primaryRef ||
        oldWidget.fallbackRef != widget.fallbackRef) {
      _failed = false;
      _waitingForNetwork = false;
      _isGone = false;
      _reportedDims = false;
      _reportedFailureKey = null;
      _pendingProbeIdentity = null;
      _detachDimStream();
    } else if (oldWidget.onDimensionsResolved == null &&
        widget.onDimensionsResolved != null) {
      _pendingProbeIdentity = null;
    }
  }

  @override
  void dispose() {
    _detachDimStream();
    super.dispose();
  }

  void _detachDimStream() {
    if (_dimStream != null && _dimListener != null) {
      _dimStream!.removeListener(_dimListener!);
    }
    _dimStream = null;
    _dimListener = null;
  }

  void _scheduleDimensionProbe(ImageProvider provider, String identity) {
    if (_reportedDims ||
        widget.onDimensionsResolved == null ||
        _pendingProbeIdentity == identity) {
      return;
    }
    _pendingProbeIdentity = identity;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _reportedDims ||
          widget.onDimensionsResolved == null ||
          _pendingProbeIdentity != _cacheIdentity) {
        return;
      }
      _attachDimensionProbe(provider);
    });
  }

  void _attachDimensionProbe(ImageProvider provider) {
    if (_reportedDims || widget.onDimensionsResolved == null) return;
    _detachDimStream();
    final stream = provider.resolve(const ImageConfiguration());
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _reportedDims) return;
        final w = info.image.width;
        final h = info.image.height;
        if (w > 0 && h > 0) {
          _reportedDims = true;
          widget.onDimensionsResolved?.call((width: w, height: h));
        }
      },
      onError: (_, _) {},
    );
    _dimStream = stream;
    _dimListener = listener;
    stream.addListener(listener);
  }

  void _handleError(Object error) {
    if (!mounted) return;
    // Only the status decides "gone"; the error's text is never shown.
    final msg = error.toString();
    final gone = msg.contains('403') || msg.contains('404') || msg.contains('410');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!gone && !ref.read(onlineProvider)) {
        // Nothing wrong with the picture: there is no network. Wait quietly.
        setState(() => _waitingForNetwork = true);
        return;
      }
      setState(() {
        _failed = true;
        _isGone = gone;
      });
      if (_reportedFailureKey != _cacheIdentity) {
        _reportedFailureKey = _cacheIdentity;
        widget.onFailed?.call();
      }
    });
  }

  void _retry() {
    setState(() {
      _failed = false;
      _waitingForNetwork = false;
      _isGone = false;
      _retryEpoch++;
      _reportedFailureKey = null;
      _pendingProbeIdentity = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Back on the network: whatever waited for it loads again by itself.
    ref.listen<int>(reconnectEpochProvider, (previous, next) {
      if (_waitingForNetwork && previous != next) _retry();
    });
    final primary = widget.primaryRef?.trim();
    final fallback = widget.fallbackRef?.trim();
    final localPath = isLocalFileRef(primary)
        ? stripFileScheme(primary!)
        : (isLocalFileRef(fallback) ? stripFileScheme(fallback!) : null);

    if (_waitingForNetwork) return ChatMediaOfflineTile(isVideo: widget.isVideo);
    if (_failed) {
      return ChatMediaUnavailable(
        isVideo: widget.isVideo,
        isGone: _isGone,
        compact: widget.compactUnavailable,
        onRetry: _isGone ? null : _retry,
      );
    }

    ImageProvider provider;
    if (localPath != null) {
      provider = FileImage(File(localPath));
    } else {
      final loader = ref.watch(mediaLoaderProvider);
      final seen = <String>{};
      final sources = <MediaSource>[];
      void addCandidate(String? rawRef) {
        if (rawRef == null || rawRef.trim().isEmpty || isLocalFileRef(rawRef)) {
          return;
        }
        for (final s in loader.signedSources(rawRef)) {
          if (seen.add(s.cacheKey)) {
            sources.add(s);
          }
        }
      }

      addCandidate(primary);
      addCandidate(fallback);

      if (sources.isEmpty) {
        return ChatMediaUnavailable(
          isVideo: widget.isVideo,
          isGone: true,
          compact: widget.compactUnavailable,
        );
      }

      provider = MediaImage(
        ref: '${sources.map((s) => s.cacheKey).join('|')}::$_retryEpoch',
        variant: widget.variant,
        sources: sources,
        loader: loader,
      );
    }

    final resized = widget.maxDecodeDimension > 0
        ? ResizeImage(
            provider,
            width: widget.maxDecodeDimension,
            height: widget.maxDecodeDimension,
            policy: ResizeImagePolicy.fit,
          )
        : provider;

    _scheduleDimensionProbe(resized, _cacheIdentity);

    return Image(
      image: resized,
      fit: widget.fit,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSync) {
        if (wasSync || frame != null) {
          return child;
        }
        return ChatMediaLoadingTile(isVideo: widget.isVideo);
      },
      errorBuilder: (context, error, stack) {
        _handleError(error);
        return ref.read(onlineProvider)
            ? ChatMediaLoadingTile(isVideo: widget.isVideo)
            : ChatMediaOfflineTile(isVideo: widget.isVideo);
      },
    );
  }
}

/// Renders a video poster image, falling back to Android `MediaMetadataRetriever`
/// frame extraction whenever [thumbnailUrl] is absent, invalid, or fails.
class ChatVideoPosterImage extends ConsumerStatefulWidget {
  const ChatVideoPosterImage({
    super.key,
    required this.mediaUrl,
    this.thumbnailUrl,
    this.localPosterPath,
    this.fit = BoxFit.cover,
    this.compactUnavailable = false,
    this.maxDecodeDimension = 720,
    this.onMetadataResolved,
  });

  final String? mediaUrl;
  final String? thumbnailUrl;
  final String? localPosterPath;
  final BoxFit fit;
  final bool compactUnavailable;
  final int maxDecodeDimension;
  final ValueChanged<VideoMetadataResult>? onMetadataResolved;

  @override
  ConsumerState<ChatVideoPosterImage> createState() =>
      _ChatVideoPosterImageState();
}

class _ChatVideoPosterImageState extends ConsumerState<ChatVideoPosterImage> {
  VideoMetadataResult? _extracted;
  bool _extracting = false;
  bool _explicitPosterFailed = false;
  bool _extractFailed = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _maybeExtract(fromLifecycle: true);
  }

  @override
  void didUpdateWidget(ChatVideoPosterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaUrl != widget.mediaUrl ||
        oldWidget.thumbnailUrl != widget.thumbnailUrl ||
        oldWidget.localPosterPath != widget.localPosterPath) {
      _extracted = null;
      _extracting = false;
      _explicitPosterFailed = false;
      _extractFailed = false;
      _gen++;
      _maybeExtract(fromLifecycle: true);
    }
  }

  String? get _effectiveExplicitPoster {
    if (_explicitPosterFailed) return null;
    final lp = widget.localPosterPath?.trim();
    if (lp != null && lp.isNotEmpty) return lp;
    return sanitizeVideoPosterUrl(widget.thumbnailUrl, widget.mediaUrl);
  }

  void _maybeExtract({bool fromLifecycle = false}) {
    if (_effectiveExplicitPoster != null) return;
    final raw = widget.mediaUrl?.trim();
    if (raw == null || raw.isEmpty) return;
    unawaited(_extractFrame(raw, skipSyncSetState: fromLifecycle));
  }

  Future<void> _extractFrame(String raw, {bool skipSyncSetState = false}) async {
    if (_extracting) return;
    final gen = ++_gen;
    if (skipSyncSetState) {
      _extracting = true;
      _extractFailed = false;
    } else if (mounted) {
      setState(() {
        _extracting = true;
        _extractFailed = false;
      });
    }
    try {
      String? resolvedSource;
      if (isLocalFileRef(raw)) {
        resolvedSource = stripFileScheme(raw);
      } else {
        final loader = ref.read(mediaLoaderProvider);
        final resolved = await resolveVideoSource(loader, raw);
        resolvedSource = resolved?.uri.toString();
      }
      if (!mounted || gen != _gen) return;
      if (resolvedSource == null || resolvedSource.isEmpty) {
        setState(() {
          _extracting = false;
          _extractFailed = true;
        });
        return;
      }
      final meta = await ref.read(videoMetadataProvider).extract(
            resolvedSource,
            cacheKey: raw,
          );
      if (!mounted || gen != _gen) return;
      if (meta != null && meta.thumbnailPath != null) {
        setState(() {
          _extracted = meta;
          _extracting = false;
        });
        widget.onMetadataResolved?.call(meta);
      } else {
        setState(() {
          _extracting = false;
          _extractFailed = true;
        });
      }
    } on Object {
      if (!mounted || gen != _gen) return;
      setState(() {
        _extracting = false;
        _extractFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final explicit = _effectiveExplicitPoster;
    if (explicit != null) {
      return SignedChatImage(
        primaryRef: explicit,
        variant: 'chat-video-poster',
        fit: widget.fit,
        isVideo: true,
        compactUnavailable: widget.compactUnavailable,
        maxDecodeDimension: widget.maxDecodeDimension,
        onDimensionsResolved: (dims) {
          widget.onMetadataResolved?.call(
            VideoMetadataResult(
              width: dims.width,
              height: dims.height,
              durationSeconds: 0,
              thumbnailPath: explicit,
            ),
          );
        },
        onFailed: () {
          if (mounted) {
            setState(() => _explicitPosterFailed = true);
            _maybeExtract();
          }
        },
      );
    }

    final thumbPath = _extracted?.thumbnailPath;
    if (thumbPath != null && thumbPath.isNotEmpty) {
      final FileImage thumbProvider = FileImage(File(thumbPath));
      return Image(
        image: widget.maxDecodeDimension > 0
            ? ResizeImage(
                thumbProvider,
                width: widget.maxDecodeDimension,
                height: widget.maxDecodeDimension,
                policy: ResizeImagePolicy.fit,
              )
            : thumbProvider,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(
          color: const Color(0xFF16181C),
          child: ChatMediaUnavailable(
            isVideo: true,
            compact: widget.compactUnavailable,
            onRetry: () {
              final raw = widget.mediaUrl?.trim();
              if (raw != null && raw.isNotEmpty) unawaited(_extractFrame(raw));
            },
          ),
        ),
      );
    }

    if (_extractFailed) {
      return ColoredBox(
        color: const Color(0xFF16181C),
        child: Center(
          child: MeetifyyIcon(
            MeetifyyIcons.video,
            size: widget.compactUnavailable ? 20 : 28,
            color: const Color(0x88FFFFFF),
          ),
        ),
      );
    }

    return const ColoredBox(color: Color(0xFF16181C));
  }
}

/// Dashed rounded container used for deleted / unavailable shared entities & replies.
class DashedRoundedBorder extends StatelessWidget {
  const DashedRoundedBorder({
    super.key,
    required this.color,
    this.radius = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.backgroundColor,
    required this.child,
  });

  final Color color;
  final double radius;
  final EdgeInsets padding;
  final Color? backgroundColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedRRectPainter(color: color, radius: radius),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: child,
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  _DashedRRectPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  Size? _cachedSize;
  double? _cachedRadius;
  ui.Path? _cachedDashPath;
  Paint? _cachedPaint;
  Color? _cachedColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (_cachedDashPath == null ||
        _cachedSize != size ||
        _cachedRadius != radius) {
      final rect = Offset.zero & size;
      final rrect = RRect.fromRectAndRadius(
        rect.deflate(0.5),
        Radius.circular(radius),
      );
      final source = ui.Path()..addRRect(rrect);
      final dashed = ui.Path();
      const dashWidth = 5.0;
      const dashSpace = 4.0;
      for (final metric in source.computeMetrics()) {
        var dist = 0.0;
        while (dist < metric.length) {
          final next = math.min(dist + dashWidth, metric.length);
          dashed.addPath(metric.extractPath(dist, next), Offset.zero);
          dist = next + dashSpace;
        }
      }
      _cachedSize = size;
      _cachedRadius = radius;
      _cachedDashPath = dashed;
    }

    if (_cachedPaint == null || _cachedColor != color) {
      _cachedPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = color;
      _cachedColor = color;
    }

    canvas.drawPath(_cachedDashPath!, _cachedPaint!);
  }

  @override
  bool shouldRepaint(_DashedRRectPainter old) =>
      old.color != color || old.radius != radius;
}

/// Inline bubble timestamp (`msgTimeLabel` in `MessageBubble.jsx`).
class BubbleTimeLabel extends StatelessWidget {
  const BubbleTimeLabel({
    super.key,
    required this.timeText,
    required this.isMe,
    this.opacity = 0.78,
  });

  final String timeText;
  final bool isMe;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    if (timeText.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final color = isMe
        ? Color.fromRGBO(255, 255, 255, opacity.clamp(0.4, 0.92))
        : colors.textMuted.withValues(alpha: opacity.clamp(0.4, 0.9));
    return Text(
      timeText,
      style: MeetifyyFonts.interStyle(
        size: 10.5,
        weight: FontWeight.w400,
        color: color,
        height: 1.1,
      ),
    );
  }
}

/// Compact pill timestamp placed directly below standalone media, voice notes,
/// and shared entity cards (`.msgImageFooter` in `ChatMessageList.module.css`).
class StandaloneTimeFooter extends StatelessWidget {
  const StandaloneTimeFooter({
    super.key,
    required this.timeText,
    required this.isMe,
  });

  final String timeText;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    if (timeText.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final bg = isMe
        ? colors.primary
        : (colors.isDark ? const Color(0xFF23242A) : const Color(0xFFF4F4F5));
    final fg = isMe
        ? const Color(0xBFFFFFFF)
        : colors.textMuted.withValues(alpha: 0.78);

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          timeText,
          style: MeetifyyFonts.interStyle(
            size: 10.4,
            weight: FontWeight.w400,
            color: fg,
            height: 1.1,
          ),
        ),
      ),
    );
  }
}

