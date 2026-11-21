import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/signup_draft.dart';

/// A sign-up the app was killed in the middle of (signupResume.js): the step,
/// the non-sensitive answers and the address a code went to. Never the
/// password, a token or the code.
@immutable
class SignupResume {
  const SignupResume({required this.step, required this.draft, this.pendingEmail = ''});

  final int step;
  final SignupDraft draft;
  final String pendingEmail;
}

/// Where a [SignupResume] waits for the next cold start: written only as the
/// app goes to the background mid-signup, read once (and removed) when the
/// signed-out app opens, valid 30 minutes. Removed on completion, cancel,
/// sign-in and a fresh start.
abstract interface class SignupResumeStore {
  Future<void> save(SignupResume resume);

  /// The saved sign-up if it is fresh and well formed; removed either way.
  Future<SignupResume?> take();

  Future<void> clear();
}

/// How long a saved sign-up is offered.
const signupResumeTtl = Duration(minutes: 30);

const _sensitive = {'password', 'confirmPassword', 'token', 'code', 'otp'};

/// Encodes [resume] as the web's record (`v: 1`).
String encodeSignupResume(SignupResume resume, DateTime savedAt) => jsonEncode({
      'v': 1,
      'savedAt': savedAt.millisecondsSinceEpoch,
      'step': resume.step,
      'data': {
        for (final MapEntry(:key, :value) in resume.draft.toJson().entries)
          if (!_sensitive.contains(key)) key: value,
      },
      'pendingEmail': resume.pendingEmail,
    });

/// Reads a record written by [encodeSignupResume]; null when it is malformed,
/// from the future, older than [signupResumeTtl], or past step 5 (step 6 runs
/// signed in, and a signed-in app is never offered a resume).
SignupResume? decodeSignupResume(String raw, DateTime now) {
  try {
    final record = jsonDecode(raw);
    if (record case {'v': 1, 'savedAt': final int savedAt, 'step': final int step}) {
      if (step < 1 || step > 5) return null;
      final age = now.millisecondsSinceEpoch - savedAt;
      if (age < 0 || age > signupResumeTtl.inMilliseconds) return null;
      final data = switch (record['data']) {
        final Map<String, Object?> map => {
            for (final MapEntry(:key, :value) in map.entries)
              if (!_sensitive.contains(key)) key: value,
          },
        _ => const <String, Object?>{},
      };
      final pending = switch (record['pendingEmail']) {
        final String value => value,
        _ => '',
      };
      return SignupResume(step: step, draft: SignupDraft.fromJson(data), pendingEmail: pending);
    }
  } on FormatException {
    return null;
  }
  return null;
}

/// A small file in the app's support directory (not backed up, not shared).
class FileSignupResumeStore implements SignupResumeStore {
  FileSignupResumeStore({Future<Directory> Function()? directory, DateTime Function()? clock})
      : _directory = directory ?? getApplicationSupportDirectory,
        _clock = clock ?? DateTime.now;

  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;

  Future<File> _file() async => File('${(await _directory()).path}/signup_resume_v1.json');

  @override
  Future<void> save(SignupResume resume) async {
    if (resume.step < 1) return;
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(encodeSignupResume(resume, _clock()), flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<SignupResume?> take() async {
    final file = await _file();
    if (!file.existsSync()) return null;
    final raw = await file.readAsString();
    await clear();
    return decodeSignupResume(raw, _clock());
  }

  @override
  Future<void> clear() async {
    final file = await _file();
    if (file.existsSync()) await file.delete();
  }
}
