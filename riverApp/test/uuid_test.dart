import 'package:flutter_test/flutter_test.dart';

import 'package:cmms_river/core/uuid.dart';

void main() {
  test('uuidV4 has v4 shape and does not repeat', () {
    final re = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    final seen = <String>{};
    for (var i = 0; i < 1000; i++) {
      final id = uuidV4();
      expect(id, matches(re));
      expect(seen.add(id), isTrue);
    }
  });
}
