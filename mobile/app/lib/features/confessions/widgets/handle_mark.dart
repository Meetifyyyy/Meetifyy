import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/confession_rules.dart';

/// Deterministic circular monogram mark for an anonymous confession `@handle`
/// (`HandleMark.jsx`). Zero connection to the author's real account.
class HandleMark extends StatelessWidget {
  const HandleMark({super.key, required this.handle, this.size = 36});

  final String? handle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final raw = handle?.trim() ?? '';
    if (raw.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          color: Color.fromRGBO(255, 255, 255, 0.32),
          shape: BoxShape.circle,
        ),
      );
    }
    final appearance = handleMarkAppearance(raw);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color(appearance.colorHex),
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.14),
            blurRadius: 3,
            offset: Offset(0, 1),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        appearance.letter,
        style: MeetifyyFonts.changaOneStyle(
          size: size * 0.44,
          height: 1.0,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}
