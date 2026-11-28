import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/sync/sync_package.dart';

/// File name stored in Google Drive's hidden `appDataFolder`.
const String kGoogleDriveSyncFileName = 'pos_stok_sync_v1.json';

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
        throw HttpException(
          'Google Drive dosya listesi alınamadı (HTTP ${res.statusCode}).',
        );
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
        throw HttpException(
          'Google Drive dosyası indirilemedi (HTTP ${res.statusCode}).',
        );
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
        throw HttpException(
          'Google Drive dosyası oluşturulamadı (HTTP ${res.statusCode}).',
        );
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
      await res.drain<void>().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException(
          'Google Drive dosyası güncellenemedi (HTTP ${res.statusCode}).',
        );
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

  /// Pulls remote `pos_stok_sync_v1.json` from Google Drive `appDataFolder`,
  /// merges new products & unseen sales into [engine], then pushes the merged
  /// snapshot back to Drive.
  Future<GoogleDriveSyncResult> syncNow({
    required LocalStorageEngine engine,
    required String devicePlatform,
  }) async {
    final accessToken = await authService.getValidAccessToken();
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('Önce Google Drive hesabınızı bağlayın.');
    }

    final existingFileId = await _transport.findSyncFileId(accessToken);
    var mergeResult = const SyncMergeResult(
      addedProducts: 0,
      updatedProducts: 0,
      appliedSales: 0,
      totalStockDeducted: 0,
    );

    if (existingFileId != null && existingFileId.isNotEmpty) {
      final rawRemote =
          await _transport.downloadFileContent(accessToken, existingFileId);
      if (rawRemote.trim().isNotEmpty) {
        final remotePackage = SyncPackage.fromJsonString(rawRemote);
        mergeResult = await mergeSyncPackageIntoLocal(
          engine: engine,
          incoming: remotePackage,
        );
      }
    }

    final syncedAt = _now();
    final mergedProducts = engine.currentProducts();
    final mergedSales = engine.currentSales();
    final uploadPackage = SyncPackage(
      exportedAt: syncedAt,
      devicePlatform: devicePlatform,
      products: mergedProducts,
      sales: mergedSales,
    );
    final uploadJson = uploadPackage.toJsonString();

    if (existingFileId != null && existingFileId.isNotEmpty) {
      await _transport.updateSyncFile(accessToken, existingFileId, uploadJson);
    } else {
      await _transport.createSyncFile(accessToken, uploadJson);
    }

    return GoogleDriveSyncResult(
      mergeResult: mergeResult,
      syncedAt: syncedAt,
      uploadedProductCount: mergedProducts.length,
      uploadedSaleCount: mergedSales.length,
    );
  }
}
