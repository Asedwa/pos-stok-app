import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/sync_package.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pos_stok_sync_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('LocalStorageEngine persists products and sales across restarts', () async {
    final file = File('${tempDir.path}/store.json');
    final now = DateTime(2026, 11, 28, 12, 0);
    final engine1 = LocalStorageEngine(storageFile: file, now: () => now);
    await engine1.load();

    final product = Product(
      barcode: '8690001',
      name: 'Çay 1kg',
      purchasePrice: 120,
      salePrice: 165.50,
      stockQuantity: 10,
      note: 'Rize',
      createdAt: now,
      updatedAt: now,
    );
    await engine1.upsertProduct(product);
    await engine1.recordSale(
      items: const [
        CartItem(
          barcode: '8690001',
          name: 'Çay 1kg',
          unitPrice: 165.50,
          quantity: 2,
        ),
      ],
      paidAmount: 400,
      devicePlatform: 'android',
    );
    await engine1.dispose();

    // Reload from disk in a fresh engine instance.
    final engine2 = LocalStorageEngine(storageFile: file, now: () => now);
    await engine2.load();
    expect(engine2.currentProducts().length, 1);
    expect(engine2.currentProducts().first.stockQuantity, 8);
    expect(engine2.currentSales().length, 1);
    expect(engine2.currentSales().first.changeAmount, 69.0);
    await engine2.dispose();
  });

  test(
    'mergeSyncPackageIntoLocal adds new products, deducts unseen sales on existing products, and is idempotent',
    () async {
      final pcFile = File('${tempDir.path}/pc_store.json');
      final phoneFile = File('${tempDir.path}/phone_store.json');
      final t1 = DateTime(2026, 11, 28, 10, 0);
      final t2 = DateTime(2026, 11, 28, 11, 0);

      // PC starts with 1 existing product (stock: 20).
      final pcEngine = LocalStorageEngine(storageFile: pcFile, now: () => t1);
      await pcEngine.upsertProduct(
        Product(
          barcode: '8690010',
          name: 'Su 0.5L',
          purchasePrice: 5,
          salePrice: 10,
          stockQuantity: 20,
          createdAt: t1,
          updatedAt: t1,
        ),
      );

      // Phone has that product (sells 3 of them) PLUS 2 brand-new products.
      final phoneEngine =
          LocalStorageEngine(storageFile: phoneFile, now: () => t2);
      await phoneEngine.upsertProduct(
        Product(
          barcode: '8690010',
          name: 'Su 0.5L',
          purchasePrice: 5,
          salePrice: 12, // updated price on phone
          stockQuantity: 20,
          createdAt: t1,
          updatedAt: t2,
        ),
      );
      await phoneEngine.upsertProduct(
        Product(
          barcode: '8690020',
          name: 'Bisküvi',
          purchasePrice: 10,
          salePrice: 15,
          stockQuantity: 40,
          createdAt: t2,
          updatedAt: t2,
        ),
      );
      await phoneEngine.upsertProduct(
        Product(
          barcode: '8690030',
          name: 'Süt 1L',
          purchasePrice: 25,
          salePrice: 35,
          stockQuantity: 15,
          createdAt: t2,
          updatedAt: t2,
        ),
      );
      await phoneEngine.recordSale(
        items: const [
          CartItem(
            barcode: '8690010',
            name: 'Su 0.5L',
            unitPrice: 12,
            quantity: 3,
          ),
        ],
        paidAmount: 50,
        devicePlatform: 'android',
      );

      // Export from phone as JSON and parse back.
      final exportedJson = SyncPackage(
        exportedAt: t2,
        devicePlatform: 'android',
        products: phoneEngine.currentProducts(),
        sales: phoneEngine.currentSales(),
      ).toJsonString();
      final parsedPackage = SyncPackage.fromJsonString(exportedJson);

      // Import into PC.
      final firstMerge = await mergeSyncPackageIntoLocal(
        engine: pcEngine,
        incoming: parsedPackage,
      );
      expect(firstMerge.addedProducts, 2);
      expect(firstMerge.updatedProducts, 1);
      expect(firstMerge.appliedSales, 1);
      expect(firstMerge.totalStockDeducted, 3);

      expect(pcEngine.getProduct('8690020')?.stockQuantity, 40);
      expect(pcEngine.getProduct('8690030')?.stockQuantity, 15);
      // Existing PC product stock deducted from 20 -> 17 and price updated 10 -> 12.
      expect(pcEngine.getProduct('8690010')?.stockQuantity, 17);
      expect(pcEngine.getProduct('8690010')?.salePrice, 12);

      // Re-importing the exact same file must be a no-op (no double stock deduction!).
      final secondMerge = await mergeSyncPackageIntoLocal(
        engine: pcEngine,
        incoming: parsedPackage,
      );
      expect(secondMerge.hasChanges, isFalse);
      expect(pcEngine.getProduct('8690010')?.stockQuantity, 17);

      await pcEngine.dispose();
      await phoneEngine.dispose();
    },
  );

  test('SyncPackage.fromJsonString rejects invalid JSON and wrong schema', () {
    expect(
      () => SyncPackage.fromJsonString('not-json'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => SyncPackage.fromJsonString('{"hello": "world"}'),
      throwsA(isA<FormatException>()),
    );
  });
}
