import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/api_provider.dart';
import '../../core/session/session_controller.dart';
import 'account_errors.dart';

const String reauthCancelledCode = 'reauth_cancelled';

class ReauthCancelledException implements Exception {
  const ReauthCancelledException();
}

const Duration _freshnessMargin = Duration(seconds: 30);

String? _reauthMethodsUserId;
List<String>? _reauthMethodsCache;

/// Clears the cached reauth methods (`resetReauthMethodsCache` in `ReauthModal.jsx`).
void resetReauthMethodsCache() {
  _reauthMethodsUserId = null;
  _reauthMethodsCache = null;
}

/// Runs [request] with a live grant from [session], retrying once if the
/// server returns `reauth_required` (`withReauth.js`).
Future<T> withReauth<T>({
  required ReauthSession session,
  required BuildContext context,
  required Future<T> Function(String? reauthToken) request,
  bool optional = false,
}) async {
  final token = optional ? session.current() : await session.ensure(context);
  try {
    return await request(token);
  } on HttpFailure catch (error) {
    if (error.code != 'reauth_required') rethrow;
    session.invalidate();
    if (!context.mounted) throw const ReauthCancelledException();
    return request(await session.ensure(context));
  }
}

/// Holds a single-use reauthentication grant in memory for a mounted flow.
class ReauthSession {
  ReauthSession({
    required this.purpose,
    this.title = "Confirm it's you",
    this.description,
  });

  final String purpose;
  final String title;
  final String? description;

  ReauthGrant? _grant;
  Future<String>? _pending;

  bool _isFresh(ReauthGrant? grant) {
    final expires = grant?.expiresAt;
    if (grant == null || expires == null) return false;
    return expires.difference(DateTime.now()) > _freshnessMargin;
  }

  String? current() => _isFresh(_grant) ? _grant!.reauthToken : null;

  void invalidate() {
    _grant = null;
  }

  Future<String> ensure(BuildContext context) {
    final live = current();
    if (live != null) return Future<String>.value(live);
    if (_pending != null) return _pending!;

    final completer = Completer<String>();
    _pending = completer.future;

    unawaited(_openAndResolve(context, completer));
    return completer.future;
  }

  Future<void> _openAndResolve(BuildContext context, Completer<String> completer) async {
    final busy = ValueNotifier<bool>(false);
    try {
      final grant = await showDragSheet<ReauthGrant>(
        context: context,
        centered: true,
        handle: false,
        drag: false,
        dismissible: true,
        canDismiss: () => !busy.value,
        onBack: () => busy.value,
        semanticLabel: title,
        builder: (sheetContext) => _ReauthDialogBody(
          purpose: purpose,
          title: title,
          description: description,
          busyNotifier: busy,
        ),
      );
      if (grant != null) {
        _grant = grant;
        if (!completer.isCompleted) completer.complete(grant.reauthToken);
      } else {
        if (!completer.isCompleted) completer.completeError(const ReauthCancelledException());
      }
    } catch (error, stack) {
      if (!completer.isCompleted) completer.completeError(error, stack);
    } finally {
      busy.dispose();
      _pending = null;
    }
  }
}

class _ReauthDialogBody extends ConsumerStatefulWidget {
  const _ReauthDialogBody({
    required this.purpose,
    required this.title,
    required this.busyNotifier,
    this.description,
  });

  final String purpose;
  final String title;
  final ValueNotifier<bool> busyNotifier;
  final String? description;

  @override
  ConsumerState<_ReauthDialogBody> createState() => _ReauthDialogBodyState();
}

class _ReauthDialogBodyState extends ConsumerState<_ReauthDialogBody> {
  final TextEditingController _password = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();
  final GlobalKey<EditableTextState> _passwordEditableKey = GlobalKey<EditableTextState>();

  List<String>? _methods;
  OtpChallenge? _challenge;
  String _code = '';
  String? _error;
  bool _busy = false;
  int _cooldown = 0;
  Timer? _timer;

  void _setBusy(bool value) {
    widget.busyNotifier.value = value;
    if (mounted) {
      setState(() => _busy = value);
    } else {
      _busy = value;
    }
  }

  @override
  void initState() {
    super.initState();
    final uid = ref.read(sessionControllerProvider).user?.id;
    if (_reauthMethodsUserId != uid) {
      _reauthMethodsUserId = uid;
      _reauthMethodsCache = null;
    }
    _methods = _reauthMethodsCache;
    if (_methods == null) {
      unawaited(_loadMethods(uid));
    }
  }

  Future<void> _loadMethods(String? uid) async {
    try {
      final list = await ref.read(apiProvider).account.reauthMethods();
      final resolved = list.isNotEmpty ? list : const <String>['password'];
      if (_reauthMethodsUserId == uid) {
        _reauthMethodsCache = resolved;
      }
      if (mounted) setState(() => _methods = resolved);
    } catch (_) {
      if (mounted) setState(() => _methods = const <String>['password']);
    }
  }

  void _startCooldown(DateTime? availableAt) {
    _timer?.cancel();
    if (availableAt == null) {
      if (mounted) setState(() => _cooldown = 0);
      return;
    }
    void tick() {
      final secs = math.max(0, (availableAt.difference(DateTime.now()).inMilliseconds / 1000).ceil());
      if (!mounted) {
        _timer?.cancel();
        return;
      }
      setState(() => _cooldown = secs);
      if (secs <= 0) _timer?.cancel();
    }

    tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  Future<void> _submitPassword() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() => _error = null);
    _setBusy(true);
    try {
      final grant = await ref.read(apiProvider).account.reauthWithPassword(
            purpose: widget.purpose,
            password: _password.text,
          );
      _password.clear();
      if (mounted) DragSheet.of(context).close(grant);
    } on HttpFailure catch (error) {
      if (!mounted) return;
      setState(() {
        _error = describeReauthError(error);
        if (error.code == 'password_not_set') {
          _reauthMethodsUserId = ref.read(sessionControllerProvider).user?.id;
          _reauthMethodsCache = const <String>['email_code'];
          _methods = _reauthMethodsCache;
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = describeReauthError(error));
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _sendCode() async {
    if (_busy) return;
    setState(() => _error = null);
    _setBusy(true);
    try {
      final challenge = await ref.read(apiProvider).account.sendReauthCode(purpose: widget.purpose);
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _code = '';
      });
      _startCooldown(challenge.resendAvailableAt);
    } on HttpFailure catch (error) {
      if (!mounted) return;
      if (error.code == 'use_password') {
        _reauthMethodsUserId = ref.read(sessionControllerProvider).user?.id;
        _reauthMethodsCache = const <String>['password'];
        setState(() => _methods = _reauthMethodsCache);
        return;
      }
      setState(() => _error = describeReauthError(error));
    } catch (error) {
      if (mounted) setState(() => _error = describeReauthError(error));
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _submitCode(String value) async {
    if (_busy || !RegExp(r'^\d{6}$').hasMatch(value)) return;
    setState(() => _error = null);
    _setBusy(true);
    try {
      final grant = await ref.read(apiProvider).account.reauthWithCode(
            purpose: widget.purpose,
            code: value,
          );
      if (mounted) DragSheet.of(context).close(grant);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = describeReauthError(error);
        _code = '';
      });
    } finally {
      _setBusy(false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final method = (_methods != null && _methods!.isNotEmpty) ? _methods!.first : null;
    final defaultDesc = method == 'email_code'
        ? 'For your security, confirm with a code sent to your sign-in email.'
        : 'For your security, enter your password to continue.';

    final errorRow = SizedBox(
      height: _error != null ? null : 21,
      child: _error == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 14, color: colors.danger),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _error!,
                      style: MeetifyyFonts.interStyle(size: 13.4, height: 1.4, color: colors.danger),
                    ),
                  ),
                ],
              ),
            ),
    );

    Widget body;
    if (_methods == null) {
      body = Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Center(child: MeetifyySpinner(size: 20, color: colors.textMuted)),
      );
    } else if (method == 'password') {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Password',
            style: MeetifyyFonts.interStyle(size: 13.1, weight: TypeScale.semibold, color: colors.textMain),
          ),
          const SizedBox(height: 6.4),
          GestureDetector(
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              if (_busy) return;
              _passwordEditableKey.currentState?.renderEditable.handleTapDown(d);
            },
            onTap: () {
              if (_busy) return;
              final editable = _passwordEditableKey.currentState;
              if (editable != null) {
                editable.renderEditable.selectPosition(cause: SelectionChangedCause.tap);
                editable.requestKeyboard();
              } else {
                _passwordFocus.requestFocus();
              }
            },
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerUp: (_) {
                if (!_busy) _passwordEditableKey.currentState?.requestKeyboard();
              },
              child: ListenableBuilder(
                listenable: _passwordFocus,
                builder: (context, child) {
                  final focused = _passwordFocus.hasFocus;
                  return Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 13.6),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(
                        color: focused
                            ? colors.primaryInk
                            : (colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : colors.border),
                      ),
                    ),
                    alignment: Alignment.centerLeft,
                    child: child,
                  );
                },
                child: EditableText(
                  key: _passwordEditableKey,
                  controller: _password,
                  focusNode: _passwordFocus,
                  obscureText: true,
                  obscuringCharacter: '•',
                  autofocus: true,
                  readOnly: _busy,
                  autofillHints: const [AutofillHints.password],
                  style: MeetifyyFonts.interStyle(size: 16, color: colors.textMain),
                  cursorColor: colors.primaryInk,
                  backgroundCursorColor: colors.textLight,
                  selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                  selectionControls: materialTextSelectionHandleControls,
                  contextMenuBuilder: (ctx, state) => AdaptiveTextSelectionToolbar.editableText(editableTextState: state),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _submitPassword(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          errorRow,
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ActionButton(
                label: 'Cancel',
                tone: ActionButtonTone.secondary,
                onPressed: _busy ? null : () => DragSheet.of(context).close(null),
              ),
              const SizedBox(width: 10),
              ListenableBuilder(
                listenable: _password,
                builder: (context, _) => ActionButton(
                  label: _busy ? 'Checking…' : 'Continue',
                  tone: ActionButtonTone.primary,
                  onPressed: (_busy || _password.text.isEmpty) ? null : _submitPassword,
                ),
              ),
            ],
          ),
        ],
      );
    } else if (method == 'email_code') {
      final challenge = _challenge;
      if (challenge != null) {
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text.rich(
              TextSpan(
                style: MeetifyyFonts.interStyle(size: 14, height: 1.55, color: colors.textLight),
                children: [
                  const TextSpan(text: 'We sent a 6-digit code to '),
                  TextSpan(
                    text: challenge.emailMasked.isNotEmpty ? challenge.emailMasked : 'your email',
                    style: MeetifyyFonts.interStyle(size: 14, weight: TypeScale.semibold, color: colors.textMain),
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            OtpCodeInput(
              value: _code,
              enabled: !_busy,
              invalid: _error != null,
              autofocus: true,
              onChanged: (next) => setState(() {
                _code = next;
                if (_error != null) _error = null;
              }),
              onComplete: _submitCode,
            ),
            const SizedBox(height: 8),
            errorRow,
            const SizedBox(height: 6),
            _cooldown > 0
                ? Text(
                    'Resend in ${_cooldown}s',
                    style: MeetifyyFonts.interStyle(size: 13.4, color: colors.textLight),
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: Pressable(
                      onTap: _busy ? null : _sendCode,
                      enabled: !_busy,
                      child: Text(
                        'Send a new code',
                        style: MeetifyyFonts.interStyle(
                          size: 13.6,
                          weight: TypeScale.semibold,
                          color: colors.primaryInk,
                        ),
                      ),
                    ),
                  ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ActionButton(
                  label: 'Cancel',
                  tone: ActionButtonTone.secondary,
                  onPressed: _busy ? null : () => DragSheet.of(context).close(null),
                ),
                const SizedBox(width: 10),
                ActionButton(
                  label: 'Confirm',
                  tone: ActionButtonTone.primary,
                  onPressed: (_busy || _code.length != 6) ? null : () => _submitCode(_code),
                ),
              ],
            ),
          ],
        );
      } else {
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "We'll email a code to the address you sign in with.",
              style: MeetifyyFonts.interStyle(size: 14, height: 1.55, color: colors.textLight),
            ),
            const SizedBox(height: 8),
            errorRow,
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ActionButton(
                  label: 'Cancel',
                  tone: ActionButtonTone.secondary,
                  onPressed: _busy ? null : () => DragSheet.of(context).close(null),
                ),
                const SizedBox(width: 10),
                ActionButton(
                  label: 'Send code',
                  tone: ActionButtonTone.primary,
                  onPressed: _busy ? null : _sendCode,
                ),
              ],
            ),
          ],
        );
      }
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "We can't confirm it's you from here. Contact support to make this change.",
            style: MeetifyyFonts.interStyle(size: 14, height: 1.55, color: colors.textLight),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: ActionButton(
              label: 'Close',
              tone: ActionButtonTone.secondary,
              onPressed: () => DragSheet.of(context).close(null),
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.confirmIconPrimaryBg,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: MeetifyyIcon(
              MeetifyyIcons.shieldCheck,
              size: 24,
              color: colors.confirmIconPrimary,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          widget.title,
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          widget.description ?? defaultDesc,
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 14,
            height: 1.5,
            color: colors.textLight,
          ),
        ),
        const SizedBox(height: 18),
        body,
      ],
    );
  }
}
