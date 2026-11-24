import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/session/session_controller.dart';
import 'follow_state.dart';

enum FollowButtonSize { sm, md }

/// Three-state follow button (`shared/components/ui/FollowButton.jsx`):
/// - `Follow` → primary (or orange glass when [glass] is true)
/// - `Requested` → neutral/translucent; tapping withdraws immediately
/// - `Following` → neutral/translucent; tapping asks `"Unfollow @handle?"` first
class FollowButton extends ConsumerStatefulWidget {
  const FollowButton({
    super.key,
    required this.targetUsername,
    this.initialFollowing,
    this.initialRequested = false,
    this.size = FollowButtonSize.md,
    this.glass = false,
    this.expand = false,
    this.height,
  });

  final String targetUsername;
  final bool? initialFollowing;
  final bool initialRequested;
  final FollowButtonSize size;
  final bool glass;
  final bool expand;

  /// Fixed pill height; overrides the size's natural height (a roomier row).
  final double? height;

  @override
  ConsumerState<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends ConsumerState<FollowButton> {
  @override
  void initState() {
    super.initState();
    _seedInitial();
  }

  @override
  void didUpdateWidget(covariant FollowButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetUsername != widget.targetUsername ||
        oldWidget.initialFollowing != widget.initialFollowing ||
        oldWidget.initialRequested != widget.initialRequested) {
      _seedInitial();
    }
  }

  void _seedInitial() {
    if (widget.initialFollowing == null) return;
    final status = widget.initialFollowing!
        ? FollowStatus.following
        : (widget.initialRequested
            ? FollowStatus.requested
            : FollowStatus.notFollowing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(followGraphProvider.notifier)
          .writeServerState(widget.targetUsername, status);
    });
  }

  Future<void> _onTap(FollowStatus status) async {
    if (status == FollowStatus.following) {
      final handle = '@${widget.targetUsername.replaceFirst(RegExp(r'^@'), '')}';
      final confirmed = await showConfirmSheet(
        context: context,
        title: 'Unfollow $handle?',
        description:
            'Their posts will no longer appear in your feed. You can follow $handle again at any time.',
        confirmText: 'Unfollow',
        cancelText: 'Cancel',
        destructive: true,
        icon: MeetifyyIcons.userX,
      );
      if (!confirmed || !mounted) return;
      unawaited(
        ref
            .read(followGraphProvider.notifier)
            .toggle(widget.targetUsername, desiredOn: false),
      );
      return;
    }

    final nextOn = !status.isOn;
    unawaited(
      ref
          .read(followGraphProvider.notifier)
          .toggle(widget.targetUsername, desiredOn: nextOn),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUsername =
        ref.watch(sessionControllerProvider.select((s) => s.user?.username));
    final cleanTarget = widget.targetUsername.trim().toLowerCase();
    final cleanSelf = currentUsername?.trim().toLowerCase() ?? '';
    if (cleanTarget.isEmpty || cleanTarget == cleanSelf) {
      return const SizedBox.shrink();
    }

    final shared = ref.watch(followStatusProvider(cleanTarget));
    final status = shared ??
        (widget.initialFollowing == true
            ? FollowStatus.following
            : (widget.initialRequested
                ? FollowStatus.requested
                : FollowStatus.notFollowing));

    final label = switch (status) {
      FollowStatus.following => 'Following',
      FollowStatus.requested => 'Requested',
      FollowStatus.notFollowing => 'Follow',
    };

    final colors = context.colors;
    final isSm = widget.size == FollowButtonSize.sm;
    final minWidth = isSm && !widget.expand ? 80.0 : 0.0;
    final fontSize = isSm ? 12.16 : 14.0;
    final hPad = isSm ? 14.4 : 18.0;
    final vPad = isSm ? 5.6 : 0.0;
    final height = widget.height ?? (isSm ? null : 42.0);

    Widget pill;
    if (widget.glass) {
      final isFollow = status == FollowStatus.notFollowing;
      pill = GlassSurface(
        shape: GlassShape.pill,
        tone: isFollow ? GlassTone.primary : GlassTone.neutral,
        child: Container(
          constraints: BoxConstraints(
            minWidth: minWidth,
            minHeight: height ?? 0,
          ),
          height: height,
          width: widget.expand ? double.infinity : null,
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
          child: Center(
            widthFactor: widget.expand ? null : 1.0,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeetifyyFonts.interStyle(
                size: fontSize,
                height: 1.0,
                weight: FontWeight.w700,
                color: isFollow ? const Color(0xFFFFFFFF) : colors.textMain,
              ),
            ),
          ),
        ),
      );
    } else {
      final isOn = status.isOn;
      pill = Container(
        constraints: BoxConstraints(
          minWidth: minWidth,
          minHeight: height ?? 0,
        ),
        height: height,
        width: widget.expand ? double.infinity : null,
        padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
        decoration: BoxDecoration(
          color: isOn ? colors.bgSoft : colors.primary,
          borderRadius: BorderRadius.circular(Radii.full),
          border: isOn ? Border.all(color: colors.border, width: isSm ? 1.5 : 1.0) : null,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MeetifyyFonts.interStyle(
            size: fontSize,
            height: 1.0,
            weight: FontWeight.w600,
            color: isOn ? colors.textMain : const Color(0xFFFFFFFF),
          ),
        ),
      );
    }

    return Pressable(
      onTap: () => unawaited(_onTap(status)),
      semanticLabel: '$label @${widget.targetUsername}',
      child: pill,
    );
  }
}
