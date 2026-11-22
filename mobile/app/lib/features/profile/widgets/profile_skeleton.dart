import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/covers/profile_covers.dart';
import '../../../shared/widgets/user_avatar.dart';

/// Full-bleed loading placeholder for `ProfileScreen` (`ProfilePageSkeleton.jsx`).
///
/// When opening the signed-in user's own profile, [seedUser] lets the cover,
/// avatar, display name, and `@username` paint immediately while stats and
/// posts load.
class ProfilePageSkeleton extends StatelessWidget {
  const ProfilePageSkeleton({super.key, this.seedUser});

  final CurrentUser? seedUser;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final screenW = MediaQuery.sizeOf(context).width;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final padding = MediaQuery.paddingOf(context);
    final topInset = viewPadding.top;
    final bottomClearance = math.max(padding.bottom, viewPadding.bottom) + 24.0;
    final coverH = (screenW / 3) + topInset;
    final avatarSize = screenW <= 480 ? 80.0 : 96.0;
    final overlap = avatarSize / 2 + 4;
    final user = seedUser;

    return Semantics(
      label: 'Loading profile',
      liveRegion: true,
      child: ListView(
        padding: EdgeInsets.only(bottom: bottomClearance),
        children: [
          // Profile card
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
              boxShadow: Shadows.sm(colors),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Column(
                  children: [
                    SizedBox(
                      height: coverH,
                      width: double.infinity,
                      child: user != null
                          ? CoverImage(cover: user.cover)
                          : const Skeleton(radius: 0),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(16, overlap + 8, 16, 20),
                      child: Column(
                        children: [
                          if (user != null) ...[
                            Text(
                              user.shownName,
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.changaStyle(
                                size: 26,
                                weight: FontWeight.w800,
                                height: 1.15,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '@${user.username}',
                              style: MeetifyyFonts.interStyle(
                                size: 14,
                                color: colors.textMuted,
                              ),
                            ),
                          ] else ...[
                            const Skeleton.text(width: 160, height: 22),
                            const SizedBox(height: 8),
                            const Skeleton.text(width: 96, height: 14),
                          ],
                          const SizedBox(height: 18),
                          const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Skeleton.text(width: 56, height: 34),
                              SizedBox(width: 28),
                              Skeleton.text(width: 56, height: 34),
                              SizedBox(width: 28),
                              Skeleton.text(width: 56, height: 34),
                            ],
                          ),
                          const SizedBox(height: 18),
                          const Row(
                            children: [
                              Expanded(child: Skeleton(height: 42, radius: Radii.full)),
                              SizedBox(width: 10),
                              Expanded(child: Skeleton(height: 42, radius: Radii.full)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Positioned(
                  top: coverH - overlap,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.bgWhite,
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: user != null
                            ? UserAvatar(
                                avatar: user.avatar,
                                size: avatarSize,
                                name: user.shownName,
                              )
                            : Skeleton.circle(size: avatarSize),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              children: [
                _PostOutlineSkeleton(),
                SizedBox(height: 8),
                _PostOutlineSkeleton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PostOutlineSkeleton extends StatelessWidget {
  const _PostOutlineSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Skeleton.circle(size: 36),
                  const SizedBox(width: 10),
                  Skeleton.text(width: constraints.maxWidth * 0.42, height: 13),
                ],
              ),
              const SizedBox(height: 12),
              const Skeleton(height: 130, radius: 12),
            ],
          ),
        ),
      ),
    );
  }
}
