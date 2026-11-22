import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'account_deletion_gate.dart';
import 'legal_update_gate.dart';
import 'profile_completion_sheet.dart';
import 'suspension_gate.dart';
import 'verification_sheet.dart';
import 'verified_welcome.dart';

/// Mounts the non-blocking, app-wide gates over [child] without living inside
/// any single tab's subtree. Dialogs are pushed via [navigatorKey] because this
/// host renders inside `WidgetsApp.router`'s `builder`, above the [Navigator].
class GateHost extends StatefulWidget {
  const GateHost({
    super.key,
    required this.navigatorKey,
    required this.router,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final GoRouter router;
  final Widget child;

  @override
  State<GateHost> createState() => _GateHostState();
}

class _GateHostState extends State<GateHost> {
  String _currentPath = '';

  @override
  void initState() {
    super.initState();
    _syncPath();
    widget.router.routerDelegate.addListener(_syncPath);
  }

  @override
  void didUpdateWidget(GateHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.router, widget.router)) {
      oldWidget.router.routerDelegate.removeListener(_syncPath);
      widget.router.routerDelegate.addListener(_syncPath);
      _syncPath();
    }
  }

  void _syncPath() {
    final next = widget.router.routeInformationProvider.value.uri.path;
    if (next != _currentPath && mounted) {
      setState(() => _currentPath = next);
    } else {
      _currentPath = next;
    }
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_syncPath);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        ProfileCompletionHost(navigatorKey: widget.navigatorKey, currentPath: _currentPath),
        VerificationSheetHost(navigatorKey: widget.navigatorKey),
        VerifiedWelcomeHost(navigatorKey: widget.navigatorKey),
        const Positioned.fill(child: LegalUpdateGate()),
        const Positioned.fill(child: AccountDeletionGate()),
        const Positioned.fill(child: SuspensionGate()),
      ],
    );
  }
}
