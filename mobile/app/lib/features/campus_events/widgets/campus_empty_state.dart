import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../campus/campus.dart';

/// An empty Campus section: a quiet message in a neutral rounded card
/// (redesign 2026-11-27). [emoji] is accepted for older callers and ignored:
/// the redesign uses no emoji.
class CampusEmptyState extends StatelessWidget {
  const CampusEmptyState({super.key, required this.text, this.emoji});

  final String text;
  final String? emoji;

  @override
  Widget build(BuildContext context) => CampusEmptyCard(icon: MeetifyyIcons.calendar, text: text, boxed: false);
}
