import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import 'college_email_verify.dart';
import 'college_picker.dart';

/// Orchestrates [CollegePicker] -> [CollegeEmailVerify] (`CampusJoinFlow.jsx`).
///
/// Automatically restores a pending OTP challenge returned by
/// `GET /api/campus/affiliation`.
class CampusJoinFlow extends ConsumerStatefulWidget {
  const CampusJoinFlow({
    super.key,
    this.pending,
    this.onVerified,
    this.onCancel,
  });

  final PendingCampusAffiliation? pending;
  final ValueChanged<CampusAffiliationView>? onVerified;
  final VoidCallback? onCancel;

  @override
  ConsumerState<CampusJoinFlow> createState() => _CampusJoinFlowState();
}

class _CampusJoinFlowState extends ConsumerState<CampusJoinFlow> {
  CollegeOption? _selected;
  bool _pendingDismissed = false;

  @override
  Widget build(BuildContext context) {
    final pending = _pendingDismissed ? null : widget.pending;
    final activeCollege = _selected ??
        (pending != null
            ? CollegeOption(
                id: pending.collegeId,
                name: pending.collegeName.isEmpty
                    ? 'Your college'
                    : pending.collegeName,
              )
            : null);

    return Stack(
      fit: StackFit.expand,
      children: [
        CollegePicker(
          onSelect: (college) => setState(() {
            _selected = college;
          }),
          onCancel: widget.onCancel,
        ),
        if (activeCollege != null)
          Positioned.fill(
            child: CollegeEmailVerify(
              key: ValueKey('verify-${activeCollege.id}'),
              college: activeCollege,
              initialChallenge: _selected == null ? pending : null,
              animateEntry: _selected != null,
              onBack: () => setState(() {
                _selected = null;
                _pendingDismissed = true;
              }),
              onVerified: (aff) {
                widget.onVerified?.call(aff);
              },
            ),
          ),
      ],
    );
  }
}
