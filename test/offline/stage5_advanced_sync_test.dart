import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/offline/sync/three_way_merger.dart';

void main() {
  group('Stage 5 Advanced Sync Tests', () {
    test('ThreeWayMerger merges non-overlapping edits successfully', () {
      final base = {'id': 'c1', 'name': 'A', 'phone': '111', 'address': 'X'};
      final local = {'id': 'c1', 'name': 'B', 'phone': '111', 'address': 'X'};
      final remote = {'id': 'c1', 'name': 'A', 'phone': '222', 'address': 'X'};

      final result = ThreeWayMerger.merge(
        base: base,
        local: local,
        remote: remote,
      );
      expect(result.success, isTrue);
      expect(result.mergedData!['name'], 'B');
      expect(result.mergedData!['phone'], '222');
    });

    test('ThreeWayMerger detects conflicts on overlapping edits', () {
      final base = {'id': 'c1', 'name': 'A', 'phone': '111'};
      final local = {'id': 'c1', 'name': 'B', 'phone': '111'};
      final remote = {'id': 'c1', 'name': 'C', 'phone': '111'};

      final result = ThreeWayMerger.merge(
        base: base,
        local: local,
        remote: remote,
      );
      expect(result.success, isFalse);
      expect(result.conflictingFields, contains('name'));
    });
  });
}
