import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/saved_copies.dart';

void main() {
  test('a path is a saved copy until the server answers it again', () {
    final container = ProviderContainer.test();
    final saved = container.read(savedCopiesProvider.notifier);

    saved.answered('/api/communities/campus', saved: true);
    saved.answered('/api/activities', saved: true);
    expect(container.read(savedCopiesProvider), {'/api/communities/campus', '/api/activities'});

    saved.answered('/api/activities', saved: false);
    expect(container.read(savedCopiesProvider), {'/api/communities/campus'});

    saved.answered('/api/never-saved', saved: false);
    expect(container.read(savedCopiesProvider), {'/api/communities/campus'});
  });
}
