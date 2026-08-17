import 'package:flutter_test/flutter_test.dart';

import 'package:cmms_river/core/relative_time.dart';

void main() {
  final now = DateTime(2025, 7, 10, 12, 0); // Thu Jul 10 2025, noon
  String rel(DateTime t) => relativeTime(t, now: now);

  test('relative time buckets', () {
    expect(rel(DateTime(2025, 7, 10, 11, 59, 40)), 'Just now');
    expect(rel(DateTime(2025, 7, 10, 11, 15)), '45m ago');
    expect(rel(DateTime(2025, 7, 10, 10, 0)), '2h ago');
    expect(rel(DateTime(2025, 7, 9, 23, 0)), 'Yesterday'); // 13h ago but prev calendar day
    expect(rel(DateTime(2025, 7, 7, 9, 0)), 'Monday');
    expect(rel(DateTime(2025, 7, 1)), 'Jul 1, 2025');
  });
}
