import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/offline_reads.dart';
import 'package:meetifyy/core/storage/response_vault.dart';

void main() {
  late Directory root;
  late String? signedIn;
  var now = DateTime.utc(2026, 12, 5, 12);

  FileResponseVault open({int maxEntries = 160, int maxEntryBytes = 384 * 1024, int trimEvery = 25}) => FileResponseVault(
        directory: () async => root,
        ownerOf: () => signedIn,
        keepsRequest: (path, query) => path.startsWith('/api/kept'),
        clock: () => now,
        maxEntries: maxEntries,
        maxEntryBytes: maxEntryBytes,
        trimEvery: trimEvery,
      );

  Directory folder() => Directory('${root.path}/responses');
  List<File> files() => folder().existsSync() ? folder().listSync().whereType<File>().toList() : <File>[];

  setUp(() {
    root = Directory.systemTemp.createTempSync('vault_test_');
    signedIn = 'u1';
    now = DateTime.utc(2026, 12, 5, 12);
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('an answer survives a restart (a new vault over the same folder)', () async {
    final first = open();
    first.write('u1', '/api/kept/a', {'x': 1});
    await first.flush();
    final second = open();
    expect(second.peek('u1', '/api/kept/a'), isNull, reason: 'memory only until read or preloaded');
    expect(await second.read('u1', '/api/kept/a'), {'x': 1});
    expect(second.peek('u1', '/api/kept/a'), {'x': 1}, reason: 'read once, then answered at once');
  });

  test('preload puts the first screen\'s answers in memory', () async {
    final first = open();
    first.write('u1', '/api/kept/a', [1, 2]);
    await first.flush();
    final second = open();
    await second.preload('u1', ['/api/kept/a', '/api/kept/missing']);
    expect(second.peek('u1', '/api/kept/a'), [1, 2]);
    expect(second.peek('u1', '/api/kept/missing'), isNull);
  });

  test('another account never reads it, and the file is removed', () async {
    final first = open();
    first.write('u1', '/api/kept/a', {'x': 1});
    await first.flush();
    final second = open();
    expect(await second.read('u2', '/api/kept/a'), isNull);
    await second.flush();
    expect(files(), isEmpty);
    expect(await second.read('u1', '/api/kept/a'), isNull);
  });

  test('a write for an account that is no longer signed in is not kept', () async {
    final vault = open();
    signedIn = 'u2';
    vault.write('u1', '/api/kept/a', {'x': 1});
    await vault.flush();
    expect(files(), isEmpty);
    expect(await vault.read('u1', '/api/kept/a'), isNull);
  });

  test('clearAll removes everything, and a write still on its way does not survive it', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    await vault.flush();
    vault.write('u1', '/api/kept/b', {'x': 2});
    final cleared = vault.clearAll();
    vault.write('u1', '/api/kept/c', {'x': 3}); // after the wipe started: a new epoch's write is kept
    await cleared;
    await vault.flush();
    expect(await open().read('u1', '/api/kept/a'), isNull);
    expect(await open().read('u1', '/api/kept/b'), isNull);
    expect(vault.peek('u1', '/api/kept/a'), isNull);
  });

  test('a corrupt file reads as nothing kept and is deleted (self-heal)', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    await vault.flush();
    final file = files().single..writeAsStringSync('{"v":1,"o":"u1","k":"/api/kept/a","t":');
    expect(await open().read('u1', '/api/kept/a'), isNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(file.existsSync(), isFalse);
    // And the next write works.
    final again = open();
    again.write('u1', '/api/kept/a', {'x': 2});
    await again.flush();
    expect(await open().read('u1', '/api/kept/a'), {'x': 2});
  });

  test('a file in an older format, or for another key (a name collision), is ignored', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    await vault.flush();
    final file = files().single;
    final envelope = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    file.writeAsStringSync(jsonEncode({...envelope, 'v': 0}));
    expect(await open().read('u1', '/api/kept/a'), isNull);
    vault.write('u1', '/api/kept/a', {'x': 1}, force: true);
    await vault.flush();
    final other = jsonDecode(files().single.readAsStringSync()) as Map<String, Object?>;
    files().single.writeAsStringSync(jsonEncode({...other, 'k': '/api/kept/other'}));
    expect(await open().read('u1', '/api/kept/a'), isNull);
  });

  test('an answer older than two weeks is not served', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    await vault.flush();
    now = now.add(const Duration(days: 15));
    expect(await open().read('u1', '/api/kept/a'), isNull);
  });

  test('a kill mid-write leaves the old answer, never half of one', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    await vault.flush();
    // What a kill during the next write leaves behind: a half-written temp file.
    File('${files().single.path}.tmp').writeAsStringSync('{"v":1,"o":"u1"');
    expect(await open().read('u1', '/api/kept/a'), {'x': 1});
  });

  test('no temporary file is left behind', () async {
    final vault = open();
    for (var i = 0; i < 5; i++) {
      vault.write('u1', '/api/kept/$i', {'i': i});
    }
    await vault.flush();
    expect(files().where((f) => f.path.endsWith('.tmp')), isEmpty);
    expect(files(), hasLength(5));
  });

  test('a request kept again within the gap is not written again; force is', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    vault.write('u1', '/api/kept/a', {'x': 2});
    await vault.flush();
    expect(await open().read('u1', '/api/kept/a'), {'x': 1});
    vault.write('u1', '/api/kept/a', {'x': 3}, force: true);
    await vault.flush();
    expect(await open().read('u1', '/api/kept/a'), {'x': 3});
    now = now.add(const Duration(seconds: 21));
    vault.write('u1', '/api/kept/a', {'x': 4});
    await vault.flush();
    expect(await open().read('u1', '/api/kept/a'), {'x': 4});
  });

  test('an answer over the size limit is not kept', () async {
    final vault = open(maxEntryBytes: 200);
    vault.write('u1', '/api/kept/big', {'text': 'x' * 500});
    await vault.flush();
    expect(files(), isEmpty);
  });

  test('the folder is cut back when it holds too many answers (storage limit)', () async {
    final vault = open(maxEntries: 10, trimEvery: 5);
    for (var i = 0; i < 24; i++) {
      now = now.add(const Duration(seconds: 1));
      vault.write('u1', '/api/kept/$i', {'i': i});
      await vault.flush();
      // The files' own clock decides which is oldest.
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(files().length, lessThanOrEqualTo(12));
    expect(files().length, greaterThan(0));
  });

  test('remove forgets one answer', () async {
    final vault = open();
    vault.write('u1', '/api/kept/a', {'x': 1});
    vault.write('u1', '/api/kept/b', {'x': 2});
    await vault.flush();
    vault.remove('u1', '/api/kept/a');
    await vault.flush();
    expect(await open().read('u1', '/api/kept/a'), isNull);
    expect(await open().read('u1', '/api/kept/b'), {'x': 2});
  });

  group('what is kept (OfflineReads)', () {
    test('screens people reopen', () {
      for (final path in [
        '/api/communities/mine',
        '/api/communities/campus',
        '/api/communities/c-1',
        '/api/posts/p-1',
        '/api/posts/p-1/comments',
        '/api/posts/user/aarav',
        '/api/posts/bookmarks',
        '/api/users/aarav',
        '/api/users/aarav/followers',
        '/api/campus/affiliation',
        '/api/activities',
        '/api/activities/discover',
        '/api/activities/me',
        '/api/activities/a-1',
        '/api/campus-events',
        '/api/campus-events/e-1',
        '/api/notifications',
        '/api/academics/colleges',
      ]) {
        expect(OfflineReads.keeps(path, null), isTrue, reason: path);
      }
    });

    test('never credentials, account state, chats, confessions, Instant Match or settings', () {
      for (final path in [
        '/api/auth/session',
        '/api/auth/sessions',
        '/api/account/deletion-status',
        '/api/legal/consent',
        '/api/users/me/settings',
        '/api/users/me',
        '/api/messages',
        '/api/dm/lookup/u1',
        '/api/group-chats/g1/details',
        '/api/confessions',
        '/api/confessions/me',
        '/api/instant-match/state',
        '/api/posts/feed',
        '/api/communities/moderator-permissions',
        '/api/users/directory',
        '/api/users/mention-search',
        '/api/notifications/unread-count',
        '/api/media/presigned-url',
        '/api/app/version',
      ]) {
        expect(OfflineReads.keeps(path, null), isFalse, reason: path);
      }
    });

    test('never a search or a later page', () {
      expect(OfflineReads.keeps('/api/notifications', {'limit': 20}), isTrue);
      expect(OfflineReads.keeps('/api/notifications', {'cursor': 'abc'}), isFalse);
      expect(OfflineReads.keeps('/api/activities', {'q': 'chess'}), isFalse);
      expect(OfflineReads.keeps('/api/communities/campus', {'limit': '20', 'offset': '0'}), isTrue);
      expect(OfflineReads.keeps('/api/communities/campus', {'limit': '20', 'offset': '20'}), isFalse);
      expect(OfflineReads.keeps('/api/posts/user/aarav', {'before': 'x'}), isFalse);
    });
  });
}
