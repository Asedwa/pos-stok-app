import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// Persistent JSON-backed local storage engine for offline/local-first usage
/// without requiring Firebase configuration.
class LocalStorageEngine {
  LocalStorageEngine({
    required this.storageFile,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final File storageFile;
  final DateTime Function() _now;

  final Map<String, Product> _products = <String, Product>{};
  final List<SaleRecord> _sales = <SaleRecord>[];
  final StreamController<List<Product>> _productsController =
      StreamController<List<Product>>.broadcast();
  int _saleCounter = 0;

  /// Loads existing local products and sales from disk if the file exists.
  Future<void> load() async {
    if (!await storageFile.exists()) {
      return;
    }
    try {
      final raw = await storageFile.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final rawProducts = decoded['products'] as List<dynamic>? ?? const [];
      final rawSales = decoded['sales'] as List<dynamic>? ?? const [];

      _products.clear();
      for (final item in rawProducts) {
        final product =
            Product.fromMap(Map<String, dynamic>.from(item as Map));
        _products[product.barcode] = product;
      }

      _sales
        ..clear()
        ..addAll(
          rawSales.map(
            (item) => SaleRecord.fromMap(
              Map<String, dynamic>.from(item as Map),
            ),
          ),
        );
      _emitProducts();
    } on Object {
      // If local file is corrupted, keep empty in-memory state instead of crashing startup.
    }
  }

  /// Returns an unmodifiable snapshot of all stored products sorted by name.
  List<Product> currentProducts() {
    final list = _products.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return List.unmodifiable(list);
  }

  /// Returns an unmodifiable snapshot of all recorded sales.
  List<SaleRecord> currentSales() => List.unmodifiable(_sales);

  /// Emits the current snapshot immediately, followed by live updates.
  Stream<List<Product>> watchProducts() async* {
    yield currentProducts();
    yield* _productsController.stream;
  }

  Product? getProduct(String barcode) => _products[barcode.trim()];

  Future<void> upsertProduct(Product product) async {
    _products[product.barcode] = product;
    await persist();
    _emitProducts();
  }

  Future<void> adjustStock(String barcode, int delta) async {
    final trimmed = barcode.trim();
    final existing = _products[trimmed];
    if (existing == null) return;
    _products[trimmed] = existing.copyWith(
      stockQuantity: existing.stockQuantity + delta,
      updatedAt: _now(),
    );
    await persist();
    _emitProducts();
  }

  Future<void> deleteProduct(String barcode) async {
    _products.remove(barcode.trim());
    await persist();
    _emitProducts();
  }

  Future<SaleRecord> recordSale({
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('Satış kalemleri boş olamaz.');
    }
    for (final item in items) {
      if (item.quantity <= 0) {
        throw ArgumentError('Satış kalemi adedi 0\'dan büyük olmalıdır.');
      }
    }

    final now = _now();
    _saleCounter += 1;
    final id = 'local_${now.microsecondsSinceEpoch}_$_saleCounter';
    final totalAmount = roundMoney(
      items.fold<double>(0, (sum, item) => sum + item.lineTotal),
    );
    final changeAmount =
        paidAmount == null ? null : roundMoney(paidAmount - totalAmount);

    final record = SaleRecord(
      id: id,
      items: List.unmodifiable(items),
      totalAmount: totalAmount,
      paidAmount: paidAmount,
      changeAmount: changeAmount,
      devicePlatform: devicePlatform,
      createdAt: now,
    );

    // Aggregate quantities per barcode and deduct stock.
    final deltas = <String, int>{};
    for (final item in items) {
      deltas[item.barcode] = (deltas[item.barcode] ?? 0) + item.quantity;
    }
    for (final entry in deltas.entries) {
      final existing = _products[entry.key];
      if (existing != null) {
        _products[entry.key] = existing.copyWith(
          stockQuantity: existing.stockQuantity - entry.value,
          updatedAt: now,
        );
      }
    }

    _sales.add(record);
    await persist();
    _emitProducts();
    return record;
  }

  /// Replaces/applies merged products and new sales atomically and persists once.
  Future<void> applyMergedState({
    required Map<String, Product> updatedProducts,
    required List<SaleRecord> addedSales,
  }) async {
    _products
      ..clear()
      ..addAll(updatedProducts);
    _sales.addAll(addedSales);
    await persist();
    _emitProducts();
  }

  /// Writes current products and sales to disk atomically via temp file rename.
  Future<void> persist() async {
    final parent = storageFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final payload = jsonEncode({
      'schemaVersion': 1,
      'products': currentProducts().map((p) => p.toMap()).toList(),
      'sales': _sales.map((s) => s.toMap()).toList(),
    });
    final tmpFile = File('${storageFile.path}.tmp');
    await tmpFile.writeAsString(payload, flush: true);
    await tmpFile.rename(storageFile.path);
  }

  void _emitProducts() {
    if (!_productsController.isClosed) {
      _productsController.add(currentProducts());
    }
  }

  Future<void> dispose() async {
    await _productsController.close();
  }
}

/// [ProductRepository] backed by [LocalStorageEngine].
class LocalProductRepository implements ProductRepository {
  LocalProductRepository(this._engine);

  final LocalStorageEngine _engine;

  @override
  Stream<List<Product>> watchProducts(String businessId) =>
      _engine.watchProducts();

  @override
  Future<Product?> getByBarcode(String businessId, String barcode) async =>
      _engine.getProduct(barcode);

  @override
  Future<void> upsertProduct(String businessId, Product product) =>
      _engine.upsertProduct(product);

  @override
  Future<void> adjustStock(String businessId, String barcode, int delta) =>
      _engine.adjustStock(barcode, delta);

  @override
  Future<void> deleteProduct(String businessId, String barcode) =>
      _engine.deleteProduct(barcode);
}

/// [SaleRepository] backed by [LocalStorageEngine].
class LocalSaleRepository implements SaleRepository {
  LocalSaleRepository(this._engine);

  final LocalStorageEngine _engine;

  @override
  Future<SaleRecord> completeSale({
    required String businessId,
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
  }) {
    return _engine.recordSale(
      items: items,
      paidAmount: paidAmount,
      devicePlatform: devicePlatform,
    );
  }
}

/// [AuthRepository] for local-only mode without requiring Firebase login.
class LocalAuthRepository implements AuthRepository {
  static const AuthUser localUser = AuthUser(
    uid: 'local-business',
    email: 'Yerel Cihaz Modu',
  );

  @override
  Stream<AuthUser?> authStateChanges() async* {
    yield localUser;
  }

  @override
  Future<AuthUser> signIn(String email, String password) async => localUser;

  @override
  Future<AuthUser> register(String email, String password) async => localUser;

  @override
  Future<void> signOut() async {}
}
