import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

import '../../../fakes/fake_repositories.dart';

void main() {
  Product makeProduct({
    required String barcode,
    required String name,
    required double salePrice,
    int stockQuantity = 10,
  }) {
    final now = DateTime(2026, 11, 28, 12, 0);
    return Product(
      barcode: barcode,
      name: name,
      purchasePrice: salePrice * 0.7,
      salePrice: salePrice,
      stockQuantity: stockQuantity,
      createdAt: now,
      updatedAt: now,
    );
  }

  group('CartState', () {
    test('scanning same product twice increments quantity to 2 and updates lastScannedProduct', () {
      final productA = makeProduct(barcode: '869001', name: 'Su', salePrice: 10.0);
      final productB = makeProduct(barcode: '869002', name: 'Çay', salePrice: 15.0);

      final cart = const CartState()
          .addProduct(productA)
          .addProduct(productB)
          .addProduct(productA);

      expect(cart.items, hasLength(2));
      expect(cart.items[0].barcode, '869001');
      expect(cart.items[0].quantity, 2);
      expect(cart.items[1].barcode, '869002');
      expect(cart.items[1].quantity, 1);
      expect(cart.lastScannedProduct, productA);
    });

    test('computes rounded totalAmount and positive/negative changeAmount', () {
      final product = makeProduct(barcode: '869003', name: 'Kahve', salePrice: 19.99);

      final cart = const CartState()
          .addProduct(product)
          .addProduct(product)
          .addProduct(product);

      expect(cart.totalAmount, 59.97);
      expect(cart.changeAmount, isNull);

      final paidFull = cart.setPaidAmount(100.00);
      expect(paidFull.changeAmount, 40.03);

      final paidShort = paidFull.setPaidAmount(50.00);
      expect(paidShort.changeAmount, -9.97);

      final clearedPaid = paidShort.setPaidAmount(null);
      expect(clearedPaid.paidAmount, isNull);
      expect(clearedPaid.changeAmount, isNull);
    });

    test('updating quantity to 0 removes item from cart and clear resets state', () {
      final product = makeProduct(barcode: '869001', name: 'Su', salePrice: 10.0);

      final cart = const CartState()
          .addProduct(product)
          .updateQuantity('869001', 3);
      expect(cart.items.single.quantity, 3);
      expect(cart.totalAmount, 30.0);

      final removed = cart.updateQuantity('869001', 0);
      expect(removed.items, isEmpty);
      expect(removed.totalAmount, 0.0);

      final cleared = cart.setPaidAmount(50.0).clear();
      expect(cleared.items, isEmpty);
      expect(cleared.lastScannedProduct, isNull);
      expect(cleared.paidAmount, isNull);
    });
  });

  group('SaleRecord', () {
    test('toMap serializes createdAt as ISO-8601 and items with expected keys', () {
      final createdAt = DateTime(2026, 11, 28, 14, 30);
      final record = SaleRecord(
        id: 'sale-1',
        items: const [
          CartItem(
            barcode: '869003',
            name: 'Kahve',
            unitPrice: 19.99,
            quantity: 3,
          ),
        ],
        totalAmount: 59.97,
        paidAmount: 100.00,
        changeAmount: 40.03,
        devicePlatform: 'android',
        createdAt: createdAt,
      );

      final map = record.toMap();
      expect(map['id'], 'sale-1');
      expect(map['totalAmount'], 59.97);
      expect(map['paidAmount'], 100.00);
      expect(map['changeAmount'], 40.03);
      expect(map['devicePlatform'], 'android');
      expect(map['createdAt'], createdAt.toIso8601String());
      expect(map['items'], [
        {
          'barcode': '869003',
          'name': 'Kahve',
          'unitPrice': 19.99,
          'quantity': 3,
          'lineTotal': 59.97,
        },
      ]);
    });
  });

  group('FakeSaleRepository & FakeProductRepository', () {
    test('completeSale with empty items throws ArgumentError', () async {
      final productRepo = FakeProductRepository();
      final saleRepo = FakeSaleRepository(productRepo);

      await expectLater(
        saleRepo.completeSale(
          businessId: 'biz-1',
          items: const [],
          paidAmount: 50.0,
          devicePlatform: 'android',
        ),
        throwsArgumentError,
      );
    });

    test('completeSale decrements stock quantities accurately, including below 0', () async {
      final productRepo = FakeProductRepository();
      final saleRepo = FakeSaleRepository(productRepo);

      await productRepo.upsertProduct(
        'biz-1',
        makeProduct(barcode: '869001', name: 'Su', salePrice: 10.0, stockQuantity: 5),
      );
      await productRepo.upsertProduct(
        'biz-1',
        makeProduct(barcode: '869002', name: 'Çay', salePrice: 15.0, stockQuantity: 1),
      );

      final record = await saleRepo.completeSale(
        businessId: 'biz-1',
        items: const [
          CartItem(barcode: '869001', name: 'Su', unitPrice: 10.0, quantity: 2),
          CartItem(barcode: '869002', name: 'Çay', unitPrice: 15.0, quantity: 3),
        ],
        paidAmount: 100.0,
        devicePlatform: 'windows',
      );

      expect(record.totalAmount, 65.0);
      expect(record.paidAmount, 100.0);
      expect(record.changeAmount, 35.0);
      expect(record.devicePlatform, 'windows');

      final su = await productRepo.getByBarcode('biz-1', '869001');
      final cay = await productRepo.getByBarcode('biz-1', '869002');
      expect(su?.stockQuantity, 3);
      expect(cay?.stockQuantity, -2);
    });

    test('FakeProductRepository watchProducts emits initial snapshot and live updates', () async {
      final productRepo = FakeProductRepository();
      final su = makeProduct(barcode: '869001', name: 'Su', salePrice: 10.0, stockQuantity: 5);
      await productRepo.upsertProduct('biz-1', su);

      final emissions = <List<Product>>[];
      final sub = productRepo.watchProducts('biz-1').listen(emissions.add);
      await Future<void>.delayed(Duration.zero);

      expect(emissions, hasLength(1));
      expect(emissions.first.single.barcode, '869001');

      await productRepo.adjustStock('biz-1', '869001', -2);
      await Future<void>.delayed(Duration.zero);

      expect(emissions, hasLength(2));
      expect(emissions[1].single.stockQuantity, 3);

      await productRepo.deleteProduct('biz-1', '869001');
      await Future<void>.delayed(Duration.zero);

      expect(emissions, hasLength(3));
      expect(emissions[2], isEmpty);

      await sub.cancel();
    });
  });
}
