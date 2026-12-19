import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/backup/backup_file.dart';
import '../features/backup/backup_service.dart';
import 'vellum_providers.dart';

final backupControllerProvider =
    Provider<BackupController>((ref) => BackupController(ref));

/// Connects [BackupService] to file dialogs, the player, and the rest of the
/// app. Failures the user can act on are thrown as [BackupException].
class BackupController {
  BackupController(this._ref);

  final Ref _ref;

  static const _maxFileBytes = 512 * 1024 * 1024;

  BackupService get _service => BackupService(
        db: _ref.read(vellumDatabaseProvider),
        coverCacheDirPath: _ref.read(coverCacheDirProvider),
      );

  /// Asks where to save and writes the backup. Returns null if cancelled.
  Future<BackupExport?> exportToFile() async {
    // Include the position of whatever is playing right now.
    await _ref.read(audioHandlerProvider).persistCurrentSpot(force: true);
    final export = await _service.export();
    final date = DateTime.now().toIso8601String().substring(0, 10);
    final saved = await FilePicker.saveFile(
      dialogTitle: 'Export library data',
      fileName: 'vellum-backup-$date.vellum',
      bytes: export.bytes,
    );
    return saved == null ? null : export;
  }

  /// Asks for a backup file and reads it. Returns null if cancelled.
  Future<BackupData?> pickBackup() async {
    _ensureCanImport();
    // Android has no known type for .vellum, so filtering would hide the file.
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Import library data',
    );
    if (files.isEmpty) return null;
    final file = files.first;
    if ((await file.length() ?? 0) > _maxFileBytes) {
      throw const BackupException('This file is too large to be a backup.');
    }
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      throw BackupException("Couldn't read that file: ${e.message}.");
    }
    return BackupService.decode(bytes);
  }

  Future<RestorePlan> preview(BackupData data) => _service.plan(data);

  Future<RestorePlan> restore(
    BackupData data, {
    required bool restoreSettings,
  }) async {
    // Before touching playback, so a refused import doesn't pause anything.
    _ensureCanImport();
    late RestorePlan result;
    await _ref.read(audioHandlerProvider).runLibraryRestore(() async {
      // Again once it's our turn: a party or scan may have just started.
      _ensureCanImport();
      result = await _service.restore(data, restoreSettings: restoreSettings);
      return {for (final state in result.states) state.bookId};
    });
    return result;
  }

  void _ensureCanImport() {
    if (_ref.read(groupListenControllerProvider).state.isInRoom) {
      throw const BackupException(
        'Leave the Listening Party first. Importing could move your place in '
        'the book.',
      );
    }
    if (_ref.read(scanStatusProvider).isScanning) {
      throw const BackupException(
        'Wait for the library scan to finish, then import.',
      );
    }
  }
}
