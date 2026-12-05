import 'dart:io';

/// File backup of the offline database around a schema upgrade (Android and
/// desktop; the web database lives in IndexedDB and has no file).
///
/// The copy is taken before the first upgrade changes anything, is never
/// overwritten by a later run, and a restore never deletes a file: whatever
/// it replaces is kept next to it.
class DatabaseBackup {
  DatabaseBackup._();

  static String backupPathFor(String databasePath, int toVersion) =>
      '$databasePath.pre-v$toVersion.bak';

  /// Copies [databasePath] to its pre-upgrade backup and returns it.
  ///
  /// * No database file: nothing to protect, returns `null`.
  /// * A backup already exists: it is the earliest state and is kept as is.
  /// * The copy is written under a temporary name, checked for its size and
  ///   only then renamed, so a half-written backup is never mistaken for a
  ///   good one. Any failure throws and the caller must not migrate.
  static Future<File?> createBeforeMigration(
    String databasePath, {
    required int toVersion,
  }) async {
    final source = File(databasePath);
    if (!await source.exists()) return null;

    final target = File(backupPathFor(databasePath, toVersion));
    if (await target.exists()) return target;

    final temp = File('${target.path}.tmp');
    if (await temp.exists()) await temp.delete();

    await source.copy(temp.path);

    if (await temp.length() != await source.length()) {
      await temp.delete();
      throw FileSystemException(
        'The backup copy does not match the database file.',
        databasePath,
      );
    }

    await temp.rename(target.path);
    return target;
  }

  /// Puts the pre-upgrade backup back as the database file. The database
  /// must be closed. The file it replaces is kept as
  /// `<db>.replaced-<utc millis>.bak` and the backup itself stays in place.
  static Future<void> restore(
    String databasePath, {
    required int toVersion,
  }) async {
    final backup = File(backupPathFor(databasePath, toVersion));
    if (!await backup.exists()) {
      throw FileSystemException('There is no pre-upgrade backup.', backup.path);
    }

    final current = File(databasePath);
    if (await current.exists()) {
      final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
      await current.rename('$databasePath.replaced-$stamp.bak');
    }

    await backup.copy(databasePath);
  }
}
