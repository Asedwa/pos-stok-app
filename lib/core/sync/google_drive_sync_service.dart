import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/sync/google_drive_exception.dart';
import 'package:pos_stok_app/core/sync/sync_package.dart';

/// File name stored in Google Drive's hidden `appDataFolder`.
///
/// v1.2.1 and older use `pos_stok_sync_v1.json` and would drop the stock ledger
/// when saving, so they must not share a file with newer versions.
const String kGoogleDriveSyncFileName = 'pos_stok_sync_v2.json';

/// Turns a failed Drive response into a message that says what to do.
GoogleDriveException driveErrorFrom(int statusCode, String body) {
  var reason = '';
  try {
    final error = (jsonDecode(body) as Map)['error'] as Map;
    final details = error['errors'];
    if (details is List && details.isNotEmpty) {
      reason = '${(details.first as Map)['reason']}';
    }
  } on Object {
    // Not a Google error document; the status code is all there is.
  }
  return GoogleDriveException(
    switch (reason) {
      'accessNotConfigured' || 'SERVICE_DISABLED' =>
        'Google Cloud projesinde Google Drive API açık değil.',
      'insufficientPermissions' || 'ACCESS_TOKEN_SCOPE_INSUFFICIENT' =>
        'Drive izni eksik. Bağlantıyı kesip yeniden bağlanın ve Google Drive kutusunu işaretleyin.',
      'storageQuotaExceeded' => 'Google Drive depolama alanınız dolu.',
      _ => 'Google Drive isteği başarısız (HTTP $statusCode'
          '${reason.isEmpty ? '' : ', $reason'}).',
    },
  );
}

/// Outcome of the latest sync, for display in Settings.
class GoogleDriveSyncStatus {
  const GoogleDriveSyncStatus({this.lastSyncedAt, this.error});

  final DateTime? lastSyncedAt;
  final String? error;
}

/// Result of a completed pull-merge-push cycle with Google Drive.
class GoogleDriveSyncResult {
  const GoogleDriveSyncResult({
    required this.mergeResult,
    required this.syncedAt,
    required this.uploadedProductCount,
    required this.uploadedSaleCount,
  });

  final SyncMergeResult mergeResult;
  final DateTime syncedAt;
  final int uploadedProductCount;
  final int uploadedSaleCount;

  String get summaryMessage {
    if (mergeResult.hasChanges) {
      return 'Google Drive eşitlendi: ${mergeResult.summaryMessage}';
    }
    return 'Google Drive ile eşitlendi ($uploadedProductCount ürün, $uploadedSaleCount satış güncel).';
  }
}

/// Low-level Google Drive v3 transport abstraction for unit testing.
abstract class GoogleDriveTransport {
  Future<String?> findSyncFileId(String accessToken);
  Future<String> downloadFileContent(String accessToken, String fileId);
  Future<String> createSyncFile(String accessToken, String jsonContent);
  Future<void> updateSyncFile(
    String accessToken,
    String fileId,
    String jsonContent,
  );
}

/// Default `dart:io` [HttpClient] implementation targeting Google Drive REST API v3.
class HttpGoogleDriveTransport implements GoogleDriveTransport {
  const HttpGoogleDriveTransport({
    this.timeout = const Duration(seconds: 20),
  });

  final Duration timeout;

  @override
  Future<String?> findSyncFileId(String accessToken) async {
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'spaces': 'appDataFolder',
      'q': "name = '$kGoogleDriveSyncFileName' and trashed = false",
      'fields': 'files(id, modifiedTime)',
      'orderBy': 'modifiedTime desc',
      'pageSize': '1',
    });

    final client = HttpClient();
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw driveErrorFrom(res.statusCode, body);
      }
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final files = decoded['files'] as List<dynamic>? ?? const [];
      if (files.isEmpty) return null;
      return (files.first as Map)['id'] as String?;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> downloadFileContent(String accessToken, String fileId) async {
    final uri = Uri.https(
      'www.googleapis.com',
      '/drive/v3/files/$fileId',
      {'alt': 'media'},
    );
    final client = HttpClient();
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw driveErrorFrom(res.statusCode, body);
      }
      return body;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> createSyncFile(String accessToken, String jsonContent) async {
    const boundary = 'pos_stok_drive_boundary_7f9a2';
    final metadata = jsonEncode({
      'name': kGoogleDriveSyncFileName,
      'parents': ['appDataFolder'],
    });
    final multipartBody = '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$jsonContent\r\n'
        '--$boundary--';
    final bodyBytes = utf8.encode(multipartBody);

    final uri = Uri.https(
      'www.googleapis.com',
      '/upload/drive/v3/files',
      {'uploadType': 'multipart', 'fields': 'id'},
    );
    final client = HttpClient();
    try {
      final req = await client.postUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/related; boundary=$boundary',
      );
      req.contentLength = bodyBytes.length;
      req.add(bodyBytes);
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw driveErrorFrom(res.statusCode, body);
      }
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      return (decoded['id'] as String?) ?? '';
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> updateSyncFile(
    String accessToken,
    String fileId,
    String jsonContent,
  ) async {
    final bodyBytes = utf8.encode(jsonContent);
    final uri = Uri.https(
      'www.googleapis.com',
      '/upload/drive/v3/files/$fileId',
      {'uploadType': 'media'},
    );
    final client = HttpClient();
    try {
      final req = await client.patchUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      req.headers.contentType = ContentType.json;
      req.contentLength = bodyBytes.length;
      req.add(bodyBytes);
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw driveErrorFrom(res.statusCode, body);
      }
    } finally {
      client.close(force: true);
    }
  }
}

/// Two-way idempotent Google Drive sync service built on [SyncPackage] and
/// [mergeSyncPackageIntoLocal].
class GoogleDriveSyncService {
  GoogleDriveSyncService({
    required this.authService,
    GoogleDriveTransport? transport,
    DateTime Function()? now,
  })  : _transport = transport ?? const HttpGoogleDriveTransport(),
        _now = now ?? DateTime.now;

  final GoogleDriveAuthService authService;
  final GoogleDriveTransport _transport;
  final DateTime Function() _now;

  /// Latest sync outcome, including syncs started in the background.
  final ValueNotifier<GoogleDriveSyncStatus> status =
      ValueNotifier(const GoogleDriveSyncStatus());

  Future<GoogleDriveSyncResult>? _running;

  /// Pulls the shared file from Drive, merges it into [engine], then uploads
  /// the result if Drive is missing anything. Overlapping calls share one run.
  Future<GoogleDriveSyncResult> syncNow({
    required LocalStorageEngine engine,
    required String devicePlatform,
  }) {
    return _running ??= _syncAndReport(engine, devicePlatform)
        .whenComplete(() => _running = null);
  }

  Future<GoogleDriveSyncResult> _syncAndReport(
    LocalStorageEngine engine,
    String devicePlatform,
  ) async {
    try {
      final result = await _sync(engine, devicePlatform);
      status.value = GoogleDriveSyncStatus(lastSyncedAt: result.syncedAt);
      return result;
    } on Object catch (error) {
      status.value = GoogleDriveSyncStatus(
        lastSyncedAt: status.value.lastSyncedAt,
        error: error is SocketException || error is TimeoutException
            ? 'İnternet bağlantısı yok; bağlantı gelince eşitlenecek.'
            : '$error',
      );
      rethrow;
    }
  }

  Future<GoogleDriveSyncResult> _sync(
    LocalStorageEngine engine,
    String devicePlatform,
  ) async {
    final accessToken = await authService.getValidAccessToken();
    if (accessToken == null || accessToken.isEmpty) {
      throw GoogleDriveException('Önce Google Drive hesabınızı bağlayın.');
    }

    final fileId = await _transport.findSyncFileId(accessToken) ?? '';
    SyncPackage? remote;
    var mergeResult = const SyncMergeResult(
      addedProducts: 0,
      updatedProducts: 0,
      appliedSales: 0,
      totalStockDeducted: 0,
    );
    if (fileId.isNotEmpty) {
      final raw = await _transport.downloadFileContent(accessToken, fileId);
      if (raw.trim().isNotEmpty) {
        remote = SyncPackage.fromJsonString(raw);
        mergeResult = await engine.merge(remote);
      }
    }

    final syncedAt = _now();
    final package = SyncPackage.fromEngine(
      engine,
      exportedAt: syncedAt,
      devicePlatform: devicePlatform,
    );
    if (fileId.isEmpty) {
      await _transport.createSyncFile(accessToken, package.toJsonString());
    } else if (remote == null || !package.hasSameContentAs(remote)) {
      await _transport.updateSyncFile(
        accessToken,
        fileId,
        package.toJsonString(),
      );
    }

    return GoogleDriveSyncResult(
      mergeResult: mergeResult,
      syncedAt: syncedAt,
      uploadedProductCount: package.products.length,
      uploadedSaleCount: package.sales.length,
    );
  }
}
