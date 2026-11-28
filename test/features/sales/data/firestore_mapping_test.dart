import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/sales/data/firestore_sale_repository.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/data/firestore_product_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

import '../../../fakes/fake_repositories.dart';

void main() {
  group('Product Firestore mapping', () {
    test('Product.toMap and Product.fromMap round-trip includes note and lowStockThreshold', () {
      final createdAt = DateTime(2026, 11, 28, 9, 15);
      final updatedAt = DateTime(2026, 11, 28, 14, 45);
      final product = Product(
        barcode: '8690504012345',
        name: 'Çaykur Rize Turist Çayı 1kg',
        purchasePrice: 145.5,
        salePrice: 189.9,
        stockQuantity: 24,
        lowStockThreshold: 6,
        note: 'Üst raf, kampanya etiketi',
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

      final map = product.toMap();
      final decoded = Product.fromMap(map);

      expect(decoded, product);
      expect(decoded.note, 'Üst raf, kampanya etiketi');
      expect(decoded.lowStockThreshold, 6);
    });

    test('fromFirestoreMap converts Timestamp fields and falls back on null updatedAt', () {
      final createdAt = DateTime(2026, 11, 28, 10, 0);
      final fallbackNow = DateTime(2026, 11, 28, 11, 30);

      final product = FirestoreProductRepository.fromFirestoreMap(
        {
          'name': 'Erikli Su 1.5L',
          'purchasePrice': 6,
          'salePrice': 12.5,
          'stockQuantity': 40,
          'lowStockThreshold': 10,
          'note': 'Kasa önü',
          'createdAt': Timestamp.fromDate(createdAt),
          'updatedAt': null,
        },
        fallbackBarcode: '8690001112223',
        fallbackNow: fallbackNow,
      );

      expect(product.barcode, '8690001112223');
      expect(product.name, 'Erikli Su 1.5L');
      expect(product.purchasePrice, 6.0);
      expect(product.salePrice, 12.5);
      expect(product.stockQuantity, 40);
      expect(product.lowStockThreshold, 10);
      expect(product.note, 'Kasa önü');
      expect(product.createdAt, createdAt);
      expect(product.updatedAt, fallbackNow);
    });

    test('tryFromFirestoreMap returns null for partial stock-only documents and maps complete docs', () {
      final partialStockOnly = FirestoreProductRepository.tryFromFirestoreMap(
        {
          'barcode': '8690999',
          'stockQuantity': -1,
          'updatedAt': Timestamp.fromDate(DateTime(2026, 11, 28, 12, 0)),
        },
        fallbackBarcode: '8690999',
      );
      expect(partialStockOnly, isNull);

      final missingPrices = FirestoreProductRepository.tryFromFirestoreMap(
        {
          'name': 'Eksik Ürün',
          'stockQuantity': 5,
        },
        fallbackBarcode: '8690888',
      );
      expect(missingPrices, isNull);

      final complete = FirestoreProductRepository.tryFromFirestoreMap(
        {
          'name': 'Tam Ürün',
          'purchasePrice': 10,
          'salePrice': 15,
          'stockQuantity': 5,
          'createdAt': Timestamp.fromDate(DateTime(2026, 11, 28, 12, 0)),
          'updatedAt': null,
        },
        fallbackBarcode: '8690777',
      );
      expect(complete, isNotNull);
      expect(complete!.barcode, '8690777');
      expect(complete.name, 'Tam Ürün');
    });

    test('offlineWriteTimeout completes promptly on hanging write and propagates server errors', () async {
      final productRepo = FirestoreProductRepository(
        offlineWriteTimeout: const Duration(milliseconds: 20),
      );
      expect(
        FirestoreProductRepository.defaultOfflineWriteTimeout,
        const Duration(seconds: 2),
      );

      final neverCompletes = Completer<void>().future;
      await expectLater(
        FirestoreProductRepository.awaitOfflineWrite(
          neverCompletes,
          productRepo.offlineWriteTimeout,
        ),
        completes,
      );

      await expectLater(
        FirestoreProductRepository.awaitOfflineWrite(
          Future<void>.error(StateError('permission-denied')),
          const Duration(seconds: 2),
        ),
        throwsStateError,
      );
    });

    test('toFirestoreMap converts createdAt to Timestamp and sets updatedAt server timestamp', () {
      final createdAt = DateTime(2026, 11, 28, 10, 0);
      final updatedAt = DateTime(2026, 11, 28, 10, 5);
      final product = Product(
        barcode: '869001',
        name: 'Süt',
        purchasePrice: 22.0,
        salePrice: 30.0,
        stockQuantity: 15,
        lowStockThreshold: 3,
        note: 'Soğuk dolap',
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

      final payload = FirestoreProductRepository.toFirestoreMap(product);
      expect(payload['barcode'], '869001');
      expect(payload['name'], 'Süt');
      expect(payload['purchasePrice'], 22.0);
      expect(payload['salePrice'], 30.0);
      expect(payload['stockQuantity'], 15);
      expect(payload['lowStockThreshold'], 3);
      expect(payload['note'], 'Soğuk dolap');
      expect(payload['createdAt'], isA<Timestamp>());
      expect((payload['createdAt'] as Timestamp).toDate(), createdAt);
      expect(payload['updatedAt'], isA<FieldValue>());
    });

    test('resolveOfflineFirstLookup returns cache hit without server call and falls back cleanly on unavailable or timeout', () async {
      var serverCalled = false;
      final cachedProduct = Product(
        barcode: '869001',
        name: 'Önbellek Süt',
        purchasePrice: 20,
        salePrice: 30,
        stockQuantity: 10,
        createdAt: DateTime(2026, 11, 28, 10, 0),
        updatedAt: DateTime(2026, 11, 28, 10, 0),
      );

      final hit = await FirestoreProductRepository.resolveOfflineFirstLookup<Product>(
        readCache: () async => cachedProduct,
        readServer: () async {
          serverCalled = true;
          return null;
        },
        timeout: const Duration(milliseconds: 20),
      );
      expect(hit, cachedProduct);
      expect(serverCalled, isFalse);

      // Cache throws unavailable -> server throws unavailable -> returns null cleanly.
      final offlineFallback =
          await FirestoreProductRepository.resolveOfflineFirstLookup<Product>(
        readCache: () => Future<Product?>.error(
          FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
        ),
        readServer: () => Future<Product?>.error(
          FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
        ),
        timeout: const Duration(milliseconds: 20),
      );
      expect(offlineFallback, isNull);

      // Cache misses -> server hangs past timeout -> returns null promptly.
      final timedOut =
          await FirestoreProductRepository.resolveOfflineFirstLookup<Product>(
        readCache: () async => null,
        readServer: () => Completer<Product?>().future,
        timeout: const Duration(milliseconds: 20),
      );
      expect(timedOut, isNull);

      // Cache misses -> server throws non-transient error -> rethrows.
      await expectLater(
        FirestoreProductRepository.resolveOfflineFirstLookup<Product>(
          readCache: () async => null,
          readServer: () => Future<Product?>.error(
            FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            ),
          ),
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(
          isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
    });
  });

  group('SaleRecord & FirestoreSaleRepository mapping', () {
    test('SaleRecord.toMap produces expected structure and item payloads', () {
      final createdAt = DateTime(2026, 11, 28, 16, 20);
      final record = SaleRecord(
        id: 'sale-abc',
        items: const [
          CartItem(
            barcode: '869001',
            name: 'Su',
            unitPrice: 12.5,
            quantity: 2,
          ),
          CartItem(
            barcode: '869002',
            name: 'Kahve',
            unitPrice: 19.99,
            quantity: 3,
          ),
        ],
        totalAmount: 84.97,
        paidAmount: 100.0,
        changeAmount: 15.03,
        devicePlatform: 'windows',
        createdAt: createdAt,
      );

      final map = record.toMap();
      expect(map.keys, containsAll(<String>[
        'id',
        'items',
        'totalAmount',
        'paidAmount',
        'changeAmount',
        'devicePlatform',
        'createdAt',
      ]));
      expect(map['id'], 'sale-abc');
      expect(map['totalAmount'], 84.97);
      expect(map['paidAmount'], 100.0);
      expect(map['changeAmount'], 15.03);
      expect(map['devicePlatform'], 'windows');
      expect(map['createdAt'], createdAt.toIso8601String());
      expect(map['items'], [
        {
          'barcode': '869001',
          'name': 'Su',
          'unitPrice': 12.5,
          'quantity': 2,
          'lineTotal': 25.0,
        },
        {
          'barcode': '869002',
          'name': 'Kahve',
          'unitPrice': 19.99,
          'quantity': 3,
          'lineTotal': 59.97,
        },
      ]);
    });

    test('aggregateQuantities sums duplicate barcodes and buildSaleRecord rounds money', () {
      const items = [
        CartItem(barcode: '869001', name: 'Kahve', unitPrice: 19.99, quantity: 2),
        CartItem(barcode: '869002', name: 'Su', unitPrice: 5.0, quantity: 1),
        CartItem(barcode: '869001', name: 'Kahve', unitPrice: 19.99, quantity: 1),
      ];

      final aggregated = FirestoreSaleRepository.aggregateQuantities(items);
      expect(aggregated, {'869001': 3, '869002': 1});

      final record = FirestoreSaleRepository.buildSaleRecord(
        id: 'sale-1',
        items: items,
        paidAmount: 100.0,
        devicePlatform: 'android',
        createdAt: DateTime(2026, 11, 28, 17, 0),
      );
      expect(record.totalAmount, 64.97);
      expect(record.changeAmount, 35.03);

      final firestoreMap = FirestoreSaleRepository.toFirestoreMap(record);
      expect(firestoreMap['id'], 'sale-1');
      expect(firestoreMap['totalAmount'], 64.97);
      expect(firestoreMap['createdAt'], isA<FieldValue>());
    });

    test('completeSale rejects empty items with ArgumentError before touching Firestore', () async {
      final repo = FirestoreSaleRepository();
      await expectLater(
        repo.completeSale(
          businessId: 'biz-1',
          items: const [],
          paidAmount: 10,
          devicePlatform: 'android',
        ),
        throwsArgumentError,
      );
    });

    test('completeSale rejects items with non-positive quantity before touching Firestore', () async {
      final repo = FirestoreSaleRepository();
      for (final qty in [0, -2]) {
        await expectLater(
          repo.completeSale(
            businessId: 'biz-1',
            items: [
              CartItem(
                barcode: '869001',
                name: 'Su',
                unitPrice: 10.0,
                quantity: qty,
              ),
            ],
            paidAmount: 10,
            devicePlatform: 'android',
          ),
          throwsArgumentError,
        );
      }
    });

    test('FirestoreSaleRepository offlineWriteTimeout completes promptly on hanging batch commit', () async {
      final repo = FirestoreSaleRepository(
        offlineWriteTimeout: const Duration(milliseconds: 20),
      );
      expect(
        FirestoreSaleRepository.defaultOfflineWriteTimeout,
        const Duration(seconds: 2),
      );

      await expectLater(
        FirestoreSaleRepository.awaitOfflineWrite(
          Completer<void>().future,
          repo.offlineWriteTimeout,
        ),
        completes,
      );

      await expectLater(
        FirestoreSaleRepository.awaitOfflineWrite(
          Future<void>.error(StateError('aborted')),
          const Duration(seconds: 2),
        ),
        throwsStateError,
      );
    });
  });

  group('FakeAuthRepository', () {
    test('supports signIn, register, signOut, and authStateChanges stream', () async {
      final authRepo = FakeAuthRepository();
      final emitted = <AuthUser?>[];
      final sub = authRepo.authStateChanges().listen(emitted.add);
      await Future<void>.delayed(Duration.zero);

      expect(emitted, [null]);

      final signedIn = await authRepo.signIn('kasa@dukkan.com', 'secret123');
      await Future<void>.delayed(Duration.zero);
      expect(signedIn.email, 'kasa@dukkan.com');
      expect(emitted.last, signedIn);

      await authRepo.signOut();
      await Future<void>.delayed(Duration.zero);
      expect(emitted.last, isNull);

      final registered = await authRepo.register('yeni@dukkan.com', 'secret123');
      await Future<void>.delayed(Duration.zero);
      expect(registered.email, 'yeni@dukkan.com');
      expect(emitted.last, registered);

      await sub.cancel();
      authRepo.dispose();
    });
  });
}
