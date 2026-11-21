import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/features/auth/application/signup_resume.dart';
import 'package:meetifyy/features/auth/domain/signup_draft.dart';

void main() {
  test('SignupResume encodes without secrets, expires after 30 minutes, and round-trips via store', () async {
    final dir = Directory.systemTemp.createTempSync('meetifyy_resume_test_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final now = DateTime(2026, 11, 21, 10, 0);
    final store = FileSignupResumeStore(
      directory: () async => dir,
      clock: () => now,
    );

    const draft = SignupDraft(
      firstName: 'Sam',
      lastName: 'Lee',
      email: 'sam@example.edu',
      username: 'samlee',
      birthday: '2003-04-10',
      gender: 'MALE',
    );
    const resume = SignupResume(step: 4, draft: draft, pendingEmail: 'sam@example.edu');

    final encoded = encodeSignupResume(resume, now);
    expect(encoded.contains('password'), isFalse);
    expect(decodeSignupResume(encoded, now.add(const Duration(minutes: 29)))?.step, 4);
    expect(decodeSignupResume(encoded, now.add(const Duration(minutes: 31))), isNull);

    await store.save(resume);
    final loaded = await store.take();
    expect(loaded?.step, 4);
    expect(loaded?.draft.username, 'samlee');
    expect(loaded?.pendingEmail, 'sam@example.edu');
    // take() consumes the stored record so a second open starts fresh.
    expect(await store.take(), isNull);
  });

  test('FileLocalFlagsStore writes atomically, reads, removes, and survives corrupted files', () async {
    final dir = Directory.systemTemp.createTempSync('meetifyy_flags_test_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final store = FileLocalFlagsStore(directory: () async => dir);
    expect(await store.readString('missing'), isNull);

    await Future.wait([
      store.writeString('k1', 'v1'),
      store.writeString('k2', 'v2'),
    ]);
    expect(await store.readString('k1'), 'v1');
    expect(await store.readString('k2'), 'v2');

    await store.remove('k1');
    expect(await store.readString('k1'), isNull);
    expect(await store.readString('k2'), 'v2');

    // Corrupt the JSON on disk and verify read/write recover cleanly.
    File('${dir.path}${Platform.pathSeparator}${store.fileName}').writeAsStringSync('{not valid');
    expect(await store.readString('k2'), isNull);
    await store.writeString('k3', 'v3');
    expect(await store.readString('k3'), 'v3');
  });
}
