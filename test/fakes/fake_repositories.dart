import 'dart:async';

import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// In-memory [ProductRepository] fake supporting live broadcast stream updates per business.
class FakeProductRepository implements ProductRepository {
  final Map<String, Map<String, Product>> _productsByBusiness = {};
  final Map<String, StreamController<List<Product>>> _controllers = {};

  StreamController<List<Product>> _controllerFor(String businessId) {
    return _controllers.putIfAbsent(
      businessId,
      () => StreamController<List<Product>>.broadcast(),
    );
  }

  List<Product> _snapshot(String businessId) {
    final products =
        _productsByBusiness[businessId]?.values.toList() ?? <Product>[];
    products.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return List.unmodifiable(products);
  }

  void _emit(String businessId) {
    final controller = _controllers[businessId];
    if (controller != null && !controller.isClosed) {
      controller.add(_snapshot(businessId));
    }
  }

  @override
  Stream<List<Product>> watchProducts(String businessId) async* {
    yield _snapshot(businessId);
    yield* _controllerFor(businessId).stream;
  }

  @override
  Future<Product?> getByBarcode(String businessId, String barcode) async {
    return _productsByBusiness[businessId]?[barcode];
  }

  @override
  Future<void> upsertProduct(String businessId, Product product) async {
    final store = _productsByBusiness.putIfAbsent(businessId, () => {});
    store[product.barcode] = product;
    _emit(businessId);
  }

  @override
  Future<void> adjustStock(String businessId, String barcode, int delta) async {
    final existing = _productsByBusiness[businessId]?[barcode];
    if (existing == null) {
      return;
    }
    _productsByBusiness[businessId]![barcode] = existing.copyWith(
      stockQuantity: existing.stockQuantity + delta,
      updatedAt: DateTime.now(),
    );
    _emit(businessId);
  }

  @override
  Future<void> deleteProduct(String businessId, String barcode) async {
    _productsByBusiness[businessId]?.remove(barcode);
    _emit(businessId);
  }

  /// Closes internal broadcast controllers when the fake is no longer needed.
  void dispose() {
    for (final controller in _controllers.values) {
      controller.close();
    }
    _controllers.clear();
  }
}

/// In-memory [SaleRepository] fake that records sales and decrements stock via [ProductRepository].
class FakeSaleRepository implements SaleRepository {
  FakeSaleRepository(this._productRepository);

  final ProductRepository _productRepository;
  final Map<String, List<SaleRecord>> _salesByBusiness = {};
  int _nextId = 0;

  /// Returns an unmodifiable list of completed sales recorded for [businessId].
  List<SaleRecord> salesFor(String businessId) {
    return List.unmodifiable(_salesByBusiness[businessId] ?? const []);
  }

  @override
  Future<SaleRecord> completeSale({
    required String businessId,
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError.value(items, 'items', 'Sepet boş olamaz.');
    }

    final totalAmount = roundMoney(
      items.fold<double>(0, (sum, item) => sum + item.lineTotal),
    );
    final changeAmount =
        paidAmount == null ? null : roundMoney(paidAmount - totalAmount);

    for (final item in items) {
      await _productRepository.adjustStock(
        businessId,
        item.barcode,
        -item.quantity,
      );
    }

    final record = SaleRecord(
      id: 'sale-${++_nextId}',
      items: List.unmodifiable(items),
      totalAmount: totalAmount,
      paidAmount: paidAmount,
      changeAmount: changeAmount,
      devicePlatform: devicePlatform,
      createdAt: DateTime.now(),
    );

    _salesByBusiness.putIfAbsent(businessId, () => []).add(record);
    return record;
  }
}
