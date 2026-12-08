import 'record_comparator.dart';

/// Outcome of attempting a field-level 3-way merge between base, local, and remote versions.
class MergeResult {
  const MergeResult({
    required this.success,
    this.mergedData,
    this.conflictingFields = const [],
  });

  /// True when all field edits were non-conflicting and successfully merged.
  final bool success;

  /// The merged map when [success] is true.
  final Map<String, Object?>? mergedData;

  /// List of fields that had conflicting edits from both local and remote.
  final List<String> conflictingFields;
}

/// Implements true field-level three-way merging using base, local and remote maps.
class ThreeWayMerger {
  ThreeWayMerger._();

  static const Set<String> _ignoredFields = {'id', '_lastOpId'};

  static MergeResult merge({
    required Map<String, Object?>? base,
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
  }) {
    final baseMap = base ?? {};
    final result = <String, Object?>{};
    final conflictingFields = <String>[];

    final allKeys = <String>{...baseMap.keys, ...local.keys, ...remote.keys};

    for (final key in allKeys) {
      if (_ignoredFields.contains(key)) {
        if (local.containsKey(key)) {
          result[key] = local[key];
        } else if (remote.containsKey(key)) {
          result[key] = remote[key];
        } else if (baseMap.containsKey(key)) {
          result[key] = baseMap[key];
        }
        continue;
      }

      final baseVal = baseMap[key];
      final localVal = local[key];
      final remoteVal = remote[key];

      final localChanged = !RecordComparator.sameValue(baseVal, localVal);
      final remoteChanged = !RecordComparator.sameValue(baseVal, remoteVal);

      if (localChanged && !remoteChanged) {
        if (localVal != null) {
          result[key] = localVal;
        }
      } else if (!localChanged && remoteChanged) {
        if (remoteVal != null) {
          result[key] = remoteVal;
        }
      } else if (!localChanged && !remoteChanged) {
        if (localVal != null) {
          result[key] = localVal;
        }
      } else {
        // Both local and remote changed relative to base
        if (RecordComparator.sameValue(localVal, remoteVal)) {
          if (localVal != null) {
            result[key] = localVal;
          }
        } else {
          conflictingFields.add(key);
        }
      }
    }

    if (conflictingFields.isNotEmpty) {
      return MergeResult(
        success: false,
        conflictingFields: conflictingFields,
      );
    }

    return MergeResult(
      success: true,
      mergedData: result,
    );
  }
}
