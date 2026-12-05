import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/share/activity_time.dart';

void main() {
  test('a shared activity card shows the date once: the time drops a leading date', () {
    expect(activityTimeOnly('Dec 10 • 5:00 PM – 6:00 PM'), '5:00 PM – 6:00 PM');
    expect(activityTimeOnly('Wed, Dec 10 · 5:00 PM'), '5:00 PM');
    expect(activityTimeOnly('Dec 10, 2026 • 5:00 PM – 6:00 PM'), '5:00 PM – 6:00 PM');
    expect(activityTimeOnly('5:00 PM'), '5:00 PM');
    expect(activityTimeOnly('Dec 10'), '');
    expect(activityTimeOnly('Date TBD'), '');
  });
}
