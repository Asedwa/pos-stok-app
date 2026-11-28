import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/sync/google_drive_sync_service.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

class _FakeGoogleDriveAuth extends GoogleDriveAuthService {
  _FakeGoogleDriveAuth(this._token);

  final String? _token;

  @override
  Future<String?> getValidAccessToken() async => _token;
}

class _InMemoryDriveTransport implements GoogleDriveTransport {
  String? fileId;
  String? content;
  int createCalls = 0;
  int updateCalls = 0;

  @override
  Future<String?> findSyncFileId(String accessToken) async => fileId;

  @override
  Future<String> downloadFileContent(String accessToken, String id) async {
    return content ?? '';
  }

  @override
  Future<String> createSyncFile(String accessToken, String jsonContent) async {
    createCalls += 1;
    fileId = 'drive_file_1';
    content = jsonContent;
    return fileId!;
  }

  @override
  Future<void> updateSyncFile(
    String accessToken,
    String id,
    String jsonContent,
  ) async {
    updateCalls += 1;
    content = jsonContent;
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pos_drive_sync_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('GoogleDriveSyncService syncs two devices cleanly via appDataFolder', () async {
    final t1 = DateTime(2026, 11, 28, 12, 0);
    final t2 = DateTime(2026, 11, 28, 12, 30);

    final transport = _InMemoryDriveTransport();
    final auth = _FakeGoogleDriveAuth('fake-access-token');
    final syncService = GoogleDriveSyncService(
      authService: auth,
      transport: transport,
      now: () => t2,
    );

    // Phone adds 2 products and syncs to empty Drive -> creates remote file.
    final phoneEngine = LocalStorageEngine(
      storageFile: File('${tempDir.path}/phone.json'),
      now: () => t1,
    );
    await phoneEngine.upsertProduct(
      Product(
        barcode: '8691001',
        name: 'Kola 1L',
        purchasePrice: 20,
        salePrice: 35,
        stockQuantity: 10,
        createdAt: t1,
        updatedAt: t1,
      ),
    );
    await phoneEngine.upsertProduct(
      Product(
        barcode: '8691002',
        name: 'Cips',
        purchasePrice: 15,
        salePrice: 25,
        stockQuantity: 8,
        createdAt: t1,
        updatedAt: t1,
      ),
    );

    final firstSync = await syncService.syncNow(
      engine: phoneEngine,
      devicePlatform: 'android',
    );
    expect(transport.createCalls, 1);
    expect(transport.updateCalls, 0);
    expect(firstSync.uploadedProductCount, 2);

    // PC starts empty, syncs with Drive -> pulls both products!
    final pcEngine = LocalStorageEngine(
      storageFile: File('${tempDir.path}/pc.json'),
      now: () => t2,
    );
    final pcSync = await syncService.syncNow(
      engine: pcEngine,
      devicePlatform: 'windows',
    );
    expect(pcSync.mergeResult.addedProducts, 2);
    expect(pcEngine.getProduct('8691001')?.stockQuantity, 10);

    // PC sells 3 Kola and syncs back to Drive.
    await pcEngine.recordSale(
      items: const [
        CartItem(
          barcode: '8691001',
          name: 'Kola 1L',
          unitPrice: 35,
          quantity: 3,
        ),
      ],
      paidAmount: 150,
      devicePlatform: 'windows',
    );
    await syncService.syncNow(engine: pcEngine, devicePlatform: 'windows');

    // Phone syncs with Drive -> unseen PC sale deducts 3 from phone stock (10 -> 7).
    final phoneSync2 = await syncService.syncNow(
      engine: phoneEngine,
      devicePlatform: 'android',
    );
    expect(phoneSync2.mergeResult.appliedSales, 1);
    expect(phoneSync2.mergeResult.totalStockDeducted, 3);
    expect(phoneEngine.getProduct('8691001')?.stockQuantity, 7);

    // Syncing phone again is idempotent (stock stays 7).
    final phoneSync3 = await syncService.syncNow(
      engine: phoneEngine,
      devicePlatform: 'android',
    );
    expect(phoneSync3.mergeResult.hasChanges, isFalse);
    expect(phoneEngine.getProduct('8691001')?.stockQuantity, 7);

    await phoneEngine.dispose();
    await pcEngine.dispose();
  });

  test('GoogleDriveSyncService throws clear StateError when not signed in', () async {
    final engine = LocalStorageEngine(
      storageFile: File('${tempDir.path}/local.json'),
    );
    final syncService = GoogleDriveSyncService(
      authService: _FakeGoogleDriveAuth(null),
      transport: _InMemoryDriveTransport(),
    );

    await expectLater(
      () => syncService.syncNow(engine: engine, devicePlatform: 'android'),
      throwsA(isA<StateError>()),
    );
    await engine.dispose();
  });
}
