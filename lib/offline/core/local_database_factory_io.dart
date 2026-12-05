import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_io.dart';

import '../offline_exceptions.dart';
import 'database_backup.dart';

/// Android / desktop: one file in the app documents directory.
///
/// Before a schema upgrade changes anything, the existing file is copied to
/// `<name>.pre-v<N>.bak` (see [DatabaseBackup]). If that copy cannot be made
/// the upgrade is refused and the database is left as it was.
Future<Database> openPlatformDatabase(
  String name, {
  required int version,
  OnVersionChangedFunction? onVersionChanged,
  SembastCodec? codec,
}) async {
  final directory = await getApplicationDocumentsDirectory();
  await directory.create(recursive: true);

  final path = p.join(directory.path, name);

  return databaseFactoryIo.openDatabase(
    path,
    version: version,
    onVersionChanged: (db, oldVersion, newVersion) async {
      if (oldVersion > 0 && oldVersion < newVersion) {
        try {
          await DatabaseBackup.createBeforeMigration(
            path,
            toVersion: newVersion,
          );
        } catch (error) {
          throw OfflineStorageException.migrationFailed(
            details: 'backup before upgrade failed: $error',
          );
        }
      }
      if (onVersionChanged != null) {
        await onVersionChanged(db, oldVersion, newVersion);
      }
    },
    codec: codec,
  );
}
