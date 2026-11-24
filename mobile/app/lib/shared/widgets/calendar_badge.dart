import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

enum CalendarBadgeSize {
  normal,
  badge,
  micro,
  large,
  glass,
}

const List<String> _shortMonths = [
  'JAN',
  'FEB',
  'MAR',
  'APR',
  'MAY',
  'JUN',
  'JUL',
  'AUG',
  'SEP',
  'OCT',
  'NOV',
  'DEC',
];

final RegExp _monthWordRe = RegExp(r'\b([A-Za-z]{3})\b');
final RegExp _dayNumRe = RegExp(r'\b(\d{1,2})\b');

/// Renders the red-header + gradient-paper calendar badge matching Capacitor's
/// `CalendarIcon.jsx` + `CalendarIcon.module.css`.
class CalendarBadge extends StatelessWidget {
  const CalendarBadge({
    super.key,
    this.date,
    this.dateLabel,
    this.size = CalendarBadgeSize.normal,
    this.sentenceCaseMonth = false,
    this.borderColor,
    this.borderWidth,
  });

  final String? date;
  final String? dateLabel;
  final CalendarBadgeSize size;
  final bool sentenceCaseMonth;
  final Color? borderColor;
  final double? borderWidth;

  (String month, int day) _resolveDateParts() {
    final target = (date != null && date!.trim().isNotEmpty)
        ? date!.trim()
        : dateLabel?.trim();
    if (target != null && target.isNotEmpty) {
      final parsed = DateTime.tryParse(target);
      if (parsed != null) {
        final local = parsed.toLocal();
        var month = _shortMonths[local.month - 1];
        if (sentenceCaseMonth) {
          month = month[0] + month.substring(1).toLowerCase();
        }
        return (month, local.day);
      }
      final mMatch = _monthWordRe.firstMatch(target);
      final dMatch = _dayNumRe.firstMatch(target);
      final now = DateTime.now();
      var month =
          (mMatch != null ? mMatch.group(1)! : _shortMonths[now.month - 1])
              .toUpperCase();
      if (sentenceCaseMonth) {
        month = month[0] + month.substring(1).toLowerCase();
      }
      final day =
          dMatch != null ? (int.tryParse(dMatch.group(1)!) ?? now.day) : now.day;
      return (month, day);
    }

    final now = DateTime.now();
    var month = _shortMonths[now.month - 1];
    if (sentenceCaseMonth) {
      month = month[0] + month.substring(1).toLowerCase();
    }
    return (month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (month, day) = _resolveDateParts();
    if (size == CalendarBadgeSize.glass) {
      return Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: const Color.fromRGBO(255, 255, 255, 0.10),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.14),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 11,
                color: const Color.fromRGBO(255, 255, 255, 0.16),
                alignment: Alignment.center,
                child: Text(
                  month,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: MeetifyyFonts.interStyle(
                    size: 6.5,
                    weight: FontWeight.w700,
                    height: 1.0,
                    letterSpacingEm: 0.04,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    '$day',
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: MeetifyyFonts.interStyle(
                      size: 12.5,
                      weight: FontWeight.w800,
                      height: 1.0,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final frameBorder = borderColor ?? colors.bgWhite;

    final (
      double width,
      double height,
      double radius,
      double defaultBorderW,
      double monthFontSize,
      FontWeight monthWeight,
      double monthLetterSpacing,
      double? monthHeight,
      double dayFontSize,
      FontWeight dayWeight,
    ) = switch (size) {
      CalendarBadgeSize.large => (
          100.0,
          104.0,
          24.0,
          3.0,
          20.0,
          FontWeight.w700,
          0.06,
          null,
          40.0,
          FontWeight.w800,
        ),
      CalendarBadgeSize.micro => (
          21.0,
          22.0,
          6.0,
          3.0,
          4.8,
          FontWeight.w800,
          0.02,
          7.0,
          8.0,
          FontWeight.w900,
        ),
      CalendarBadgeSize.badge => (
          28.0,
          29.0,
          8.0,
          3.0,
          6.1,
          FontWeight.w800,
          0.03,
          10.0,
          11.2,
          FontWeight.w900,
        ),
      CalendarBadgeSize.normal || CalendarBadgeSize.glass => (
          44.0,
          46.0,
          12.0,
          3.0,
          9.28,
          FontWeight.w700,
          0.06,
          null,
          17.28,
          FontWeight.w800,
        ),
    };

    final bw = borderWidth ?? defaultBorderW;
    final innerRadius = (radius - bw).clamp(2.0, radius);

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: frameBorder,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: frameBorder, width: bw),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(innerRadius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: monthHeight,
              padding: monthHeight == null
                  ? EdgeInsets.only(
                      top: size == CalendarBadgeSize.large ? 8 : 4,
                      bottom: size == CalendarBadgeSize.large ? 5 : 2,
                    )
                  : EdgeInsets.zero,
              decoration: BoxDecoration(
                color: (size == CalendarBadgeSize.badge ||
                        size == CalendarBadgeSize.micro)
                    ? const Color(0xFFEF4444)
                    : null,
                gradient: (size == CalendarBadgeSize.badge ||
                        size == CalendarBadgeSize.micro)
                    ? null
                    : cssLinearGradient(
                        135,
                        const [Color(0xFFEF4444), Color(0xFFE11D48)],
                      ),
              ),
              alignment: Alignment.center,
              child: Text(
                month,
                maxLines: 1,
                textScaler: TextScaler.noScaling,
                style: MeetifyyFonts.interStyle(
                  size: monthFontSize,
                  weight: monthWeight,
                  height: 1.0,
                  letterSpacingEm: monthLetterSpacing,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: cssLinearGradient(
                    145,
                    const [
                      Color(0xFFFFFFFF),
                      Color(0xFFF8FAFC),
                      Color(0xFFE2E8F0),
                      Color(0xFFCBD5E1),
                    ],
                    stops: const [0.0, 0.35, 0.70, 1.0],
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: 1,
                      child: ColoredBox(color: Color(0xE6FFFFFF)),
                    ),
                    Center(
                      child: Text(
                        '$day',
                        maxLines: 1,
                        textScaler: TextScaler.noScaling,
                        style: MeetifyyFonts.interStyle(
                          size: dayFontSize,
                          weight: dayWeight,
                          height: 1.0,
                          color: const Color(0xFF0F172A),
                        ),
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
