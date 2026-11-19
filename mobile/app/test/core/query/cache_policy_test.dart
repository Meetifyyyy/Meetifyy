import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/query/cache_policy.dart';

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

/// Riverpod rebuilds an invalidated provider on the next frame.
const _frame = Duration(milliseconds: 16);

void main() {
  late DateTime now;
  late int builds;
  late int disposed;
  late ProviderContainer container;

  FutureProvider<int> query(CachePolicy policy) => FutureProvider.autoDispose<int>((ref) async {
    ref
      ..usePolicy(policy, clock: () => now)
      ..onDispose(() => disposed++);
    return ++builds;
  });

  setUp(() {
    now = DateTime(2026, 11, 19, 12);
    builds = 0;
    disposed = 0;
    container = ProviderContainer.test(overrides: [onlineProvider.overrideWith(_Online.new)]);
  });

  testWidgets('kept 30 minutes after its last listener, then let go', (tester) async {
    final provider = query(CachePolicy.standard);
    final sub = container.listen(provider, (_, _) {});
    await tester.pump();
    expect(builds, 1);
    sub.close();
    await tester.pump(const Duration(minutes: 29));
    expect(disposed, 0);
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    expect(disposed, 1);
  });

  testWidgets('listened to again: fresh is reused; stale refetches with its data kept', (tester) async {
    final provider = query(CachePolicy.standard);
    var sub = container.listen(provider, (_, _) {});
    await tester.pump();
    sub.close();
    await tester.pump();
    now = now.add(const Duration(minutes: 4));
    sub = container.listen(provider, (_, _) {});
    await tester.pump();
    expect(builds, 1, reason: 'still fresh');
    sub.close();
    await tester.pump();
    now = now.add(const Duration(minutes: 2));
    sub = container.listen(provider, (_, _) {});
    await tester.pump();
    final during = container.read(provider);
    expect(during.isReloading, isTrue);
    expect(during.value, 1, reason: 'stale while revalidating');
    await tester.pump(_frame);
    expect(builds, 2);
    expect(container.read(provider).value, 2);
    sub.close();
    // Its 30-minute release timer goes with the container.
    container.dispose();
  });

  testWidgets('resume and reconnect refetch stale queries; lists are left alone', (tester) async {
    final standard = query(CachePolicy.standard);
    final list = query(CachePolicy.list);
    container
      ..listen(standard, (_, _) {})
      ..listen(list, (_, _) {});
    await tester.pump();
    expect(builds, 2);
    final signals = container.read(querySignalsProvider.notifier);
    signals.emit(QuerySignal.resumed);
    await tester.pump(_frame);
    expect(builds, 2, reason: 'nothing stale yet');
    now = now.add(const Duration(minutes: 6));
    signals.emit(QuerySignal.resumed);
    await tester.pump(_frame);
    expect(builds, 3, reason: 'only the standard query');
    now = now.add(const Duration(minutes: 6));
    signals.emit(QuerySignal.reconnected);
    await tester.pump(_frame);
    expect(builds, 4);
  });
}
