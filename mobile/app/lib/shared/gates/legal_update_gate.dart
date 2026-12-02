import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/api_error_hooks.dart';
import '../../core/network/api_provider.dart';
import '../../core/network/connectivity.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_status.dart';
import '../../core/network/retry_hint.dart';

const Map<String, String> _legalTypeLabels = {
  'TERMS_OF_SERVICE': 'Terms of Service',
  'PRIVACY_POLICY': 'Privacy Policy',
  'COOKIE_POLICY': 'Cookie Policy',
  'COMMUNITY_GUIDELINES': 'Community Guidelines',
};

const List<String> _legalTypeOrder = [
  'TERMS_OF_SERVICE',
  'PRIVACY_POLICY',
];

/// Display name for a pending legal document (`LegalUpdateGate.jsx` `legalDocName`).
String legalDocName(PendingLegalDocument doc) {
  if (doc.label.trim().isNotEmpty) return doc.label.trim();
  final mapped = _legalTypeLabels[doc.documentType];
  if (mapped != null) return mapped;
  if (doc.title.trim().isNotEmpty) return doc.title.trim();
  return 'document';
}

/// `"A"`, `"A and B"`, `"A, B and C"` (`LegalUpdateGate.jsx` `joinNames`).
String joinLegalDocNames(List<String> names) {
  if (names.isEmpty) return '';
  if (names.length == 1) return names.first;
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

List<PendingLegalDocument> _sortDocs(List<PendingLegalDocument> docs) {
  int rank(PendingLegalDocument d) {
    final i = _legalTypeOrder.indexOf(d.documentType);
    return i == -1 ? _legalTypeOrder.length : i;
  }

  final indexed = [for (var i = 0; i < docs.length; i++) (doc: docs[i], idx: i)];
  indexed.sort((a, b) {
    final r = rank(a.doc).compareTo(rank(b.doc));
    return r != 0 ? r : a.idx.compareTo(b.idx);
  });
  return [for (final item in indexed) item.doc];
}

/// `"Updates to our Terms of Service and Privacy Policy"`, etc.
String legalUpdateTitle(List<PendingLegalDocument> docs) =>
    'Updates to our ${joinLegalDocNames(_sortDocs(docs).map(legalDocName).toList())}';

/// Converts sanitized legal HTML into readable plain-text paragraphs for the
/// in-app reader.
String formatLegalHtmlAsText(String html) {
  if (html.trim().isEmpty) return '';
  var text = html
      .replaceAll(RegExp(r'<\s*br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</\s*(p|div|h[1-6]|li|tr|section|article)\s*>', caseSensitive: false),
        '\n\n',
      )
      .replaceAll(RegExp(r'<\s*li[^>]*>', caseSensitive: false), '• ')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Full-screen blocking gate shown when Meetifyy publishes a mandatory policy
/// update (`shared/components/LegalUpdateGate/LegalUpdateGate.jsx`).
class LegalUpdateGate extends ConsumerStatefulWidget {
  const LegalUpdateGate({super.key});

  @override
  ConsumerState<LegalUpdateGate> createState() => _LegalUpdateGateState();
}

class _LegalUpdateGateState extends ConsumerState<LegalUpdateGate> {
  List<PendingLegalDocument> _pending = const <PendingLegalDocument>[];
  String? _readingVersionId;
  bool _submitting = false;
  String? _error;
  int _checkSeq = 0;
  String? _lastCheckedUserId;
  int _lastTriggerEpoch = 0;
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _makeRecognizer(VoidCallback onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(r);
    return r;
  }

  void _scheduleCheck({required bool directConsent}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_check(directConsent: directConsent));
    });
  }

  Future<void> _check({required bool directConsent}) async {
    final session = ref.read(sessionControllerProvider);
    if (session.status != SessionStatus.signedIn || session.user == null) {
      if (mounted && _pending.isNotEmpty) {
        setState(() {
          _pending = const <PendingLegalDocument>[];
          _readingVersionId = null;
          _error = null;
        });
      }
      return;
    }

    final seq = ++_checkSeq;
    final api = ref.read(apiProvider);
    try {
      if (!directConsent) {
        final docs = await api.legal.listDocuments();
        if (!mounted || seq != _checkSeq) return;
        if (!docs.any((d) => d.requiresAcknowledgement)) {
          setState(() {
            _pending = const <PendingLegalDocument>[];
            _readingVersionId = null;
            _error = null;
          });
          ref.read(legalGateTriggerProvider.notifier).clear();
          return;
        }
      }

      final consent = await api.legal.getConsentState();
      if (!mounted || seq != _checkSeq) return;
      if (consent.satisfied || consent.pending.isEmpty) {
        setState(() {
          _pending = const <PendingLegalDocument>[];
          _readingVersionId = null;
          _error = null;
        });
        ref.read(legalGateTriggerProvider.notifier).clear();
      } else {
        setState(() {
          _pending = consent.pending;
          _error = null;
        });
      }
    } on Object {
      // Fail open: the server refuses protected requests either way.
      if (!mounted || seq != _checkSeq) return;
    }
  }

  Future<void> _handleAccept() async {
    if (_submitting || _pending.isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiProvider).legal.acknowledge(
        [for (final doc in _pending) doc.versionId],
      );
      if (!mounted) return;
      if (res.satisfied) {
        setState(() {
          _pending = const <PendingLegalDocument>[];
          _readingVersionId = null;
          _submitting = false;
          _error = null;
        });
        ref.read(legalGateTriggerProvider.notifier).clear();
      } else {
        setState(() {
          _readingVersionId = null;
          _submitting = false;
        });
        await _check(directConsent: true);
      }
    } on HttpFailure catch (err) {
      if (!mounted) return;
      if (err.status == 429) {
        final wait = err.retryAfter;
        final mins = wait != null && wait.inSeconds > 0
            ? (wait.inSeconds / 60).ceil()
            : null;
        setState(() {
          _submitting = false;
          _error = mins != null
              ? 'Too many attempts. Please try again in $mins minute${mins == 1 ? '' : 's'}.'
              : 'Too many attempts. Please try again in a little while.';
        });
      } else {
        setState(() {
          _submitting = false;
          _error = 'We could not record your acceptance. Please try again.';
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'We could not record your acceptance. ${retryHint(error)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    final trigger = ref.watch(legalGateTriggerProvider);
    final online = ref.watch(onlineProvider);
    final user = session.user;

    if (session.status != SessionStatus.signedIn || user == null) {
      _lastCheckedUserId = null;
      _lastTriggerEpoch = trigger.epoch;
      if (_pending.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _pending = const <PendingLegalDocument>[];
              _readingVersionId = null;
              _error = null;
            });
          }
        });
      }
      return const SizedBox.shrink();
    }

    if (trigger.triggered && trigger.epoch != _lastTriggerEpoch) {
      _lastTriggerEpoch = trigger.epoch;
      _lastCheckedUserId = user.id;
      _scheduleCheck(directConsent: true);
    } else if (_lastCheckedUserId != user.id && !session.fromCache && online) {
      _lastCheckedUserId = user.id;
      _scheduleCheck(directConsent: false);
    }

    if (_pending.isEmpty) return const SizedBox.shrink();

    _disposeRecognizers();
    final colors = context.colors;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final docs = _sortDocs(_pending);
    final single = docs.length == 1;

    PendingLegalDocument? readingDoc;
    if (_readingVersionId != null) {
      for (final d in _pending) {
        if (d.versionId == _readingVersionId) {
          readingDoc = d;
          break;
        }
      }
    }

    final bodyStyle = MeetifyyFonts.interStyle(
      size: 14.5,
      height: 1.55,
      color: colors.textMuted,
    );
    final linkStyle = bodyStyle.copyWith(
      color: colors.primaryInk,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
    );

    final subtitleSpans = <InlineSpan>[
      const TextSpan(text: "We've updated our "),
      for (var i = 0; i < docs.length; i++) ...[
        if (i > 0) TextSpan(text: i == docs.length - 1 ? ' and ' : ', '),
        TextSpan(
          text: legalDocName(docs[i]),
          style: linkStyle,
          recognizer: _makeRecognizer(
            () => setState(() => _readingVersionId = docs[i].versionId),
          ),
        ),
      ],
      TextSpan(
        text: '. Please take a moment to review ${single ? 'it' : 'them'} before you continue.',
      ),
    ];

    return PopScope(
      canPop: false,
      child: ColoredBox(
        color: colors.bgWhite,
        child: Padding(
          // The reader's header sits where every other page's does (10 in,
          // 8 below the status bar); its text keeps the 24 px margin.
          padding: readingDoc != null
              ? EdgeInsets.fromLTRB(10, viewPadding.top + 8, 10, viewPadding.bottom + 20)
              : EdgeInsets.fromLTRB(24, viewPadding.top + 20, 24, viewPadding.bottom + 20),
          child: readingDoc != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        // The app's glass back button.
                        Pressable(
                          onTap: () => setState(() => _readingVersionId = null),
                          semanticLabel: 'Back to the summary',
                          pressedScale: 0.94,
                          child: SizedBox.square(
                            dimension: 36,
                            child: GlassSurface(
                              shape: GlassShape.circle,
                              child: Center(
                                child: MeetifyyIcon(MeetifyyIcons.chevronLeft, size: 20, color: colors.textMain),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            readingDoc.title.isNotEmpty
                                ? readingDoc.title
                                : legalDocName(readingDoc),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 18,
                              weight: FontWeight.w700,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text(
                          formatLegalHtmlAsText(readingDoc.content).isNotEmpty
                              ? formatLegalHtmlAsText(readingDoc.content)
                              : 'Review the latest ${legalDocName(readingDoc)}.',
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            height: 1.6,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // The artwork, title and line as one centred block in the
                    // space above the buttons (scrolls if text is very large).
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) => SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: box.maxHeight),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Builder(
                                  builder: (context) {
                                    final size = math.min(230.0, box.maxWidth * 0.62);
                                    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
                                    return Image.asset(
                                      'assets/images/info/legal_update_3d.webp',
                                      width: size,
                                      height: size,
                                      cacheWidth: px,
                                      cacheHeight: px,
                                      filterQuality: FilterQuality.medium,
                                      excludeFromSemantics: true,
                                    );
                                  },
                                ),
                                const SizedBox(height: 28),
                                Text(
                                  legalUpdateTitle(docs),
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 24,
                                    weight: FontWeight.w800,
                                    height: 1.25,
                                    color: colors.textMain,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Text.rich(
                                    TextSpan(style: bodyStyle, children: subtitleSpans),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.danger.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              MeetifyyIcon(
                                MeetifyyIcons.alertCircle,
                                size: 16,
                                color: colors.danger,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13,
                                    color: colors.danger,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    ActionButton(
                      label: _submitting ? 'Saving…' : 'Got it',
                      tone: ActionButtonTone.primary,
                      onPressed: _submitting ? null : () => unawaited(_handleAccept()),
                    ),
                    const SizedBox(height: 10),
                    ActionButton(
                      label: 'Sign out',
                      tone: ActionButtonTone.secondary,
                      onPressed: _submitting
                          ? null
                          : () => unawaited(
                                ref.read(sessionControllerProvider.notifier).logout(),
                              ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
