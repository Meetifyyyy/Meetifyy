import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../application/community_detail_controller.dart';
import '../domain/community_meta.dart';

const List<String> _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _formatMonthYear(String? iso) {
  final parsed = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
  final dt = parsed ?? DateTime(2024, 10, 15);
  return '${_months[dt.month - 1]} ${dt.year}';
}

/// Full-screen About & Guidelines page opened when tapping a community's name
/// on mobile (`CommunityView.jsx` → `mobileAboutOverlay`).
class CommunityAboutPage extends ConsumerWidget {
  const CommunityAboutPage({
    super.key,
    required this.communityId,
    this.initialCommunity,
  });

  final String communityId;
  final CommunityDetail? initialCommunity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final community = ref.watch(
          communityDetailProvider(communityId).select((s) => s.community),
        ) ??
        initialCommunity;
    if (community == null) {
      return SystemBarsRegion(
        child: ColoredBox(color: colors.bgMain),
      );
    }

    final viewPadding = MediaQuery.viewPaddingOf(context);
    final bottomClearance = math.max(
          MediaQuery.paddingOf(context).bottom,
          viewPadding.bottom,
        ) +
        24.0;
    final aboutDesc = normalizeMultilineText(community.description);
    final formattedDate = _formatMonthYear(community.createdAt);

    return SystemBarsRegion(
      child: ColoredBox(
        color: colors.bgMain,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgWhite,
                border: Border(
                  bottom: BorderSide(color: colors.border, width: 1),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12 + viewPadding.left,
                  viewPadding.top + 8,
                  16 + viewPadding.right,
                  10,
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: () => Navigator.of(context).pop(),
                      semanticLabel: 'Go back',
                      pressedScale: 0.94,
                      child: SizedBox.square(
                        dimension: 36,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 20,
                            strokeWidth: 2.0,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        community.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 18.4,
                          weight: FontWeight.w800,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  12 + viewPadding.left,
                  14,
                  12 + viewPadding.right,
                  bottomClearance,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: colors.bgWhite,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: colors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'About',
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          if (aboutDesc.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              aboutDesc,
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                height: 1.55,
                                color: colors.textMain,
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              MeetifyyIcon(
                                MeetifyyIcons.calendar,
                                size: 15,
                                strokeWidth: 2.3,
                                color: colors.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Flexible(child: Text(
                                'Created $formattedDate',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.5,
                                  weight: FontWeight.w500,
                                  color: colors.textMuted,
                                ),
                              )),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              MeetifyyIcon(
                                community.isPrivate
                                    ? MeetifyyIcons.lock
                                    : MeetifyyIcons.globe2,
                                size: 15,
                                strokeWidth: 2.3,
                                color: colors.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Flexible(child: Text(
                                community.isPrivate ? 'Private' : 'Public',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.5,
                                  weight: FontWeight.w500,
                                  color: colors.textMuted,
                                ),
                              )),
                            ],
                          ),
                          if (community.interests.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            Text(
                              'Interests',
                              style: MeetifyyFonts.interStyle(
                                size: 13.5,
                                weight: FontWeight.w700,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final tag in community.interests)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          colors.primary.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      tag,
                                      style: MeetifyyFonts.interStyle(
                                        size: 13,
                                        weight: FontWeight.w600,
                                        color: colors.primary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          if (community.rules.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            Container(height: 1, color: colors.border),
                            const SizedBox(height: 16),
                            Text(
                              'Community rules',
                              style: MeetifyyFonts.interStyle(
                                size: 13.5,
                                weight: FontWeight.w700,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 10),
                            for (var i = 0; i < community.rules.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.check,
                                      size: 14,
                                      strokeWidth: 2.5,
                                      color: colors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      community.rules[i],
                                      style: MeetifyyFonts.interStyle(
                                        size: 13.8,
                                        height: 1.4,
                                        color: colors.textMain,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: colors.bgWhite,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: colors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Guidelines',
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 4),
                          for (var i = 0;
                              i < communityGuidelines.length;
                              i++) ...[
                            if (i > 0)
                              Container(height: 1, color: colors.border),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 26,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        communityGuidelines[i].number,
                                        style: MeetifyyFonts.interStyle(
                                          size: 12,
                                          weight: FontWeight.w600,
                                          color: colors.textMuted,
                                        ).copyWith(
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          communityGuidelines[i].title,
                                          style: MeetifyyFonts.interStyle(
                                            size: 14.2,
                                            weight: FontWeight.w600,
                                            color: colors.textMain,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          communityGuidelines[i].body,
                                          style: MeetifyyFonts.interStyle(
                                            size: 13,
                                            height: 1.4,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
