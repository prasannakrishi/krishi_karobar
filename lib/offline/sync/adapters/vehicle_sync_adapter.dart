import '../../offline_constants.dart';
import '../../offline_models.dart';
import '../sync_adapter.dart';

/// Vehicle registration records (`vehicles/{id}`) written by the Settings
/// vehicle management screen.
///
/// `driverId` and `supervisorId` are dynamic fields: they are set only while
/// an activity is running and are written straight to Firebase by the
/// Activity Monitor. A local vehicle record can hold a stale copy of them,
/// so this adapter never sends them - syncing a registration edit can not
/// overwrite the live values.
class VehicleSyncAdapter extends SyncAdapter {
  const VehicleSyncAdapter();

  /// Fields owned by the live Activity Monitor, never by this adapter.
  static const List<String> dynamicFields = ['driverId', 'supervisorId'];

  @override
  String get entityType => SyncEntity.vehicle;

  @override
  String get remotePath => 'vehicles';

  @override
  String? get referenceType => ReferenceType.vehicle;

  @override
  int get dependencyRank => 3;

  @override
  Map<String, Object?> buildCreatePayload(LocalRecord record, {String? opId}) {
    final payload = super.buildCreatePayload(record, opId: opId);
    for (final field in dynamicFields) {
      payload.remove(field);
    }
    return payload;
  }

  @override
  Map<String, Object?> buildUpdatePatch(LocalRecord record, {String? opId}) {
    final patch = super.buildUpdatePatch(record, opId: opId);
    for (final field in dynamicFields) {
      patch.remove(field);
    }
    return patch;
  }
}
