import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/offline/core/offline_keys.dart';
import 'package:krishi_karobar/offline/offline_exceptions.dart';

void main() {
  group('workspace id', () {
    test('accepts exactly environment|owner', () {
      expect(OfflineKeys.isWorkspaceId('dev|u1'), isTrue);
    });

    test('rejects missing, blank, padded and legacy shapes', () {
      for (final bad in [
        null,
        '',
        'dev',
        'dev|',
        '|u1',
        'dev| u1',
        ' dev|u1',
        'dev|u1|v1',
        'dev||u1',
      ]) {
        expect(OfflineKeys.isWorkspaceId(bad), isFalse, reason: '$bad');
      }
    });
  });

  group('record key', () {
    test('is workspaceId|entityType|recordId and parses back', () {
      final key = OfflineKeys.record('dev|u1', 'activity', 'a1');
      expect(key, 'dev|u1|activity|a1');

      final parts = OfflineKeys.parseRecord(key);
      expect(parts.environment, 'dev');
      expect(parts.ownerUserId, 'u1');
      expect(parts.entityType, 'activity');
      expect(parts.recordId, 'a1');
      expect(parts.workspaceId, 'dev|u1');
    });

    test('a record id containing the separator still round-trips', () {
      final key = OfflineKeys.record('dev|u1', 'customer', 'a|b|c');
      expect(OfflineKeys.parseRecord(key).recordId, 'a|b|c');
    });

    test('the same record id in two workspaces gives two keys', () {
      expect(
        OfflineKeys.record('dev|u1', 'customer', 'c1'),
        isNot(OfflineKeys.record('dev|u2', 'customer', 'c1')),
      );
      expect(
        OfflineKeys.record('dev|u1', 'customer', 'c1'),
        isNot(OfflineKeys.record('prod|u1', 'customer', 'c1')),
      );
    });

    test('refuses a malformed workspace id or entity type or record id', () {
      expect(
        () => OfflineKeys.record('dev', 'activity', 'a1'),
        throwsA(isA<OfflineScopeException>()),
      );
      expect(
        () => OfflineKeys.record('dev|u1|v1', 'activity', 'a1'),
        throwsA(isA<OfflineScopeException>()),
      );
      expect(
        () => OfflineKeys.record('dev|u1', 'a|b', 'a1'),
        throwsA(isA<OfflineDataException>()),
      );
      expect(
        () => OfflineKeys.record('dev|u1', '', 'a1'),
        throwsA(isA<OfflineDataException>()),
      );
      expect(
        () => OfflineKeys.record('dev|u1', 'activity', ' '),
        throwsA(isA<OfflineDataException>()),
      );
    });

    test('tryParseRecord returns null for old or broken keys', () {
      expect(OfflineKeys.tryParseRecord('activity|a1'), isNull);
      expect(OfflineKeys.tryParseRecord('dev|u1|activity'), isNull);
      expect(OfflineKeys.tryParseRecord(''), isNull);
      expect(OfflineKeys.tryParseRecord('dev||activity|a1'), isNull);
      expect(
        () => OfflineKeys.parseRecord('activity|a1'),
        throwsA(isA<OfflineDataException>()),
      );
    });
  });

  group('conflict key', () {
    test('is workspaceId|conflictId and parses back', () {
      final key = OfflineKeys.conflict('dev|u1', 'abc-123');
      expect(key, 'dev|u1|abc-123');
      expect(OfflineKeys.tryParseConflict(key), ('dev|u1', 'abc-123'));
    });

    test('rejects a malformed workspace or conflict id', () {
      expect(
        () => OfflineKeys.conflict('dev', 'x'),
        throwsA(isA<OfflineScopeException>()),
      );
      expect(
        () => OfflineKeys.conflict('dev|u1', 'a|b'),
        throwsA(isA<OfflineDataException>()),
      );
      expect(OfflineKeys.tryParseConflict('abc-123'), isNull);
    });
  });
}
