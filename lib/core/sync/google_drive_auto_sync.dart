import 'dart:async';

import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_sync_service.dart';

/// Keeps Drive in step in the background: at startup, shortly after each local
/// change, when the app is reopened, and regularly to fetch other devices'
/// changes. Never blocks or fails a sale.
class GoogleDriveAutoSync {
  GoogleDriveAutoSync({
    required this.engine,
    required this.service,
    required this.devicePlatform,
    this.changeDelay = const Duration(seconds: 5),
    this.pollInterval = const Duration(minutes: 2),
  });

  final LocalStorageEngine engine;
  final GoogleDriveSyncService service;
  final String devicePlatform;

  /// Groups quick successive changes into a single sync.
  final Duration changeDelay;

  /// Also serves as the retry interval after a failed (e.g. offline) sync.
  final Duration pollInterval;

  StreamSubscription<void>? _changes;
  Timer? _changeTimer;
  Timer? _pollTimer;

  void start() {
    _changes = engine.localChanges.listen((_) {
      _changeTimer?.cancel();
      _changeTimer = Timer(changeDelay, () => unawaited(syncIfConnected()));
    });
    _pollTimer =
        Timer.periodic(pollInterval, (_) => unawaited(syncIfConnected()));
    unawaited(syncIfConnected());
  }

  Future<void> syncIfConnected() async {
    try {
      if (await service.authService.restoreSession() == null) return;
      await service.syncNow(engine: engine, devicePlatform: devicePlatform);
    } on Object {
      // Shown through [GoogleDriveSyncService.status]; the next tick retries.
    }
  }

  void dispose() {
    unawaited(_changes?.cancel());
    _changeTimer?.cancel();
    _pollTimer?.cancel();
  }
}
