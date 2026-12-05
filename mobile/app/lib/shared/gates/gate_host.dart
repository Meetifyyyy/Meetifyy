import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/session/introduction_due.dart';
import 'account_deletion_gate.dart';
import 'legal_update_gate.dart';
import 'profile_completion_sheet.dart';
import 'suspension_gate.dart';
import 'verification_sheet.dart';
import 'verified_welcome.dart';

/// Mounts the non-blocking, app-wide gates over [child] without living inside
/// any single tab's subtree. Dialogs are pushed via [navigatorKey] because this
/// host renders inside `WidgetsApp.router`'s `builder`, above the [Navigator].
class GateHost extends ConsumerStatefulWidget {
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
  ConsumerState<GateHost> createState() => _GateHostState();
}

class _GateHostState extends ConsumerState<GateHost> {
  String _currentPath = '';

  @override
  void initState() {
    super.initState();
    _currentPath = widget.router.routeInformationProvider.value.uri.path;
    widget.router.routerDelegate.addListener(_syncPath);
  }

  @override
  void didUpdateWidget(GateHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.router, widget.router)) {
      oldWidget.router.routerDelegate.removeListener(_syncPath);
      widget.router.routerDelegate.addListener(_syncPath);
      _currentPath = widget.router.routeInformationProvider.value.uri.path;
    }
  }

  void _syncPath() {
    if (!mounted) return;
    // The router announces its page while building when it comes back after
    // the introduction.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncPath());
      return;
    }
    final next = widget.router.routeInformationProvider.value.uri.path;
    if (next != _currentPath) {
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
    // Their sheets open over the app, which is not there during the introduction.
    final introducing = ref.watch(introductionDueProvider.select((due) => due > 0));
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        if (!introducing) ...[
          ProfileCompletionHost(navigatorKey: widget.navigatorKey, currentPath: _currentPath),
          VerificationSheetHost(navigatorKey: widget.navigatorKey),
          VerifiedWelcomeHost(navigatorKey: widget.navigatorKey),
        ],
        const Positioned.fill(child: LegalUpdateGate()),
        const Positioned.fill(child: AccountDeletionGate()),
        const Positioned.fill(child: SuspensionGate()),
      ],
    );
  }
}
