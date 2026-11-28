import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

void main() {
  test('roundMoney and formatTry handle floating point precision cleanly', () {
    expect(roundMoney(19.99 * 3), 59.97);
    expect(roundMoney(100.00 - 99.90), 0.10);
    expect(formatTry(125.5), '125,50 ₺');
  });

  test('Product.validate rejects empty barcode, empty name, or negative prices', () {
    final now = DateTime(2026, 11, 28);
    expect(
      Product(barcode: ' ', name: 'Su', purchasePrice: 5, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: '', purchasePrice: 5, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: 'Su', purchasePrice: -1, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: 'Su', purchasePrice: 5, salePrice: -0.5, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: 'Su', purchasePrice: 5, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNull,
    );
  });

  test('filterAndSortLowStock includes <= threshold and sorts ascending with negative first', () {
    final now = DateTime(2026, 11, 28);
    final items = [
      Product(barcode: '1', name: 'Çay', purchasePrice: 10, salePrice: 15, stockQuantity: 6, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '2', name: 'Ekmek', purchasePrice: 5, salePrice: 10, stockQuantity: 5, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '3', name: 'Süt', purchasePrice: 20, salePrice: 30, stockQuantity: -2, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '4', name: 'Ayran', purchasePrice: 8, salePrice: 12, stockQuantity: 0, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '5', name: 'Bisküvi', purchasePrice: 10, salePrice: 15, stockQuantity: 0, lowStockThreshold: 5, createdAt: now, updatedAt: now),
    ];
    final low = filterAndSortLowStock(items);
    expect(low.map((p) => p.barcode).toList(), ['3', '4', '5', '2']);
    expect(low.first.isOutOfStock, isTrue);
    expect(low.last.isLowStock, isTrue);
    expect(low.last.isOutOfStock, isFalse);
  });

  test('Product.toMap serializes ISO-8601 dates and fromMap accepts String and DateTime', () {
    final created = DateTime(2026, 11, 28, 10, 30);
    final updated = DateTime(2026, 11, 28, 12, 45);
    final product = Product(
      barcode: '869001',
      name: 'Su',
      purchasePrice: 5.0,
      salePrice: 10.0,
      stockQuantity: 12,
      lowStockThreshold: 4,
      note: '1.5L',
      createdAt: created,
      updatedAt: updated,
    );

    final map = product.toMap();
    expect(map['createdAt'], created.toIso8601String());
    expect(map['updatedAt'], updated.toIso8601String());

    final fromIso = Product.fromMap(map);
    expect(fromIso, product);

    final fromDateTime = Product.fromMap({
      ...map,
      'createdAt': created,
      'updatedAt': updated,
    });
    expect(fromDateTime, product);

    final copied = product.copyWith(stockQuantity: 8, note: 'Kampanya');
    expect(copied.stockQuantity, 8);
    expect(copied.note, 'Kampanya');
    expect(copied.barcode, product.barcode);
  });
}
