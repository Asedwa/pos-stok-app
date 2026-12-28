import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/core/storage/stock_ledger.dart';
import 'package:pos_stok_app/core/sync/sync_package.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// What [LocalStorageEngine.load] found on disk.
enum LocalLoadOutcome {
  ok,

  /// The data file was damaged; the previous save was loaded instead.
  recoveredFromBackup,

  /// Neither the data file nor its backup could be read.
  dataUnreadable,
}

/// Fully parsed content of a data file, so a damaged one is never half-applied.
class _StoredState {
  _StoredState(this.products, this.sales, this.ledger);

  final Map<String, Product> products;
  final List<SaleRecord> sales;
  final StockLedger ledger;
}

/// Persistent JSON-backed local storage engine for offline/local-first usage
/// without requiring Firebase configuration.
class LocalStorageEngine {
  LocalStorageEngine({
    required this.storageFile,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final File storageFile;
  final DateTime Function() _now;

  Map<String, Product> _products = <String, Product>{};
  List<SaleRecord> _sales = <SaleRecord>[];
  StockLedger _ledger = StockLedger();
  final StreamController<List<Product>> _productsController =
      StreamController<List<Product>>.broadcast();
  final StreamController<void> _localChangesController =
      StreamController<void>.broadcast();

  /// Keeps ids unique even when two devices record at the same microsecond.
  final String _instanceTag =
      Random().nextInt(0x7fffffff).toRadixString(36).padLeft(6, '0');
  int _idCounter = 0;

  LocalLoadOutcome _loadOutcome = LocalLoadOutcome.ok;
  Future<void> _lastWrite = Future<void>.value();

  /// Whether [storageFile] is known to hold good data and may become the backup.
  bool _mainFileIsGood = false;

  File get _backupFile => File('${storageFile.path}.bak');
  File get _tempFile => File('${storageFile.path}.tmp');

  /// Result of the last [load].
  LocalLoadOutcome get loadOutcome => _loadOutcome;

  /// Fires after each change made on this device (not after merges).
  Stream<void> get localChanges => _localChangesController.stream;

  /// Loads products and sales from disk, falling back to the backup when the
  /// data file is damaged. Damaged files are kept aside, never overwritten.
  Future<void> load() async {
    _loadOutcome = LocalLoadOutcome.ok;
    _mainFileIsGood = false;

    if (await storageFile.exists()) {
      final state = await _read(storageFile);
      if (state != null) {
        _mainFileIsGood = true;
        _apply(state);
        return;
      }
      _loadOutcome = LocalLoadOutcome.dataUnreadable;
      await _tryQuarantine(storageFile);
    } else if (await _tempFile.exists()) {
      // Saving stopped between the two renames: the temp file is complete.
      final state = await _read(_tempFile);
      if (state != null) {
        _apply(state);
        return;
      }
    }

    if (await _backupFile.exists()) {
      final state = await _read(_backupFile);
      if (state != null) {
        _loadOutcome = LocalLoadOutcome.recoveredFromBackup;
        _apply(state);
        return;
      }
      _loadOutcome = LocalLoadOutcome.dataUnreadable;
      await _tryQuarantine(_backupFile);
    }
  }

  void _apply(_StoredState state) {
    _products = state.products;
    _sales = state.sales;
    _ledger = state.ledger;
    _emitProducts();
  }

  static Future<_StoredState?> _read(File file) async {
    try {
      final decoded = jsonDecode(utf8.decode(await file.readAsBytes()))
          as Map<String, dynamic>;
      final products = <String, Product>{};
      for (final item in decoded['products'] as List<dynamic>) {
        final product = Product.fromMap(Map<String, dynamic>.from(item as Map));
        products[product.barcode] = product;
      }
      final sales = [
        for (final item in decoded['sales'] as List<dynamic>)
          SaleRecord.fromMap(Map<String, dynamic>.from(item as Map)),
      ];
      final rawLedger = decoded['stockLedger'];
      final ledger = rawLedger is Map
          ? StockLedger.fromMap(Map<String, dynamic>.from(rawLedger))
          : _ledgerFromVersion1(products.values, sales);
      if (rawLedger is Map) sales.forEach(ledger.addSale);
      return _StoredState(products, sales, ledger);
    } on Object {
      return null;
    }
  }

  /// Version 1 stored only the current stock, already reduced by [sales].
  static StockLedger _ledgerFromVersion1(
    Iterable<Product> products,
    List<SaleRecord> sales,
  ) {
    final ledger = StockLedger();
    sales.forEach(ledger.addSale);
    for (final product in products) {
      // Version 1 sales also bumped `updatedAt`. In that case the date says
      // nothing about when the stock was entered, so it must not outrank a
      // real stock entry from another device.
      final touchedBySale = sales.any(
        (sale) =>
            sale.createdAt.isAtSameMomentAs(product.updatedAt) &&
            sale.items.any((item) => item.barcode == product.barcode),
      );
      ledger.setStock(
        product.barcode,
        product.stockQuantity,
        at: touchedBySale ? product.createdAt : product.updatedAt,
        movementId: () => 'v1',
      );
    }
    return ledger;
  }

  Future<void> _quarantine(File file) async {
    final stamp =
        _now().toIso8601String().replaceAll(RegExp('[^0-9]'), '').substring(0, 14);
    var target = File('${file.path}.bozuk-$stamp');
    for (var i = 2; await target.exists(); i++) {
      target = File('${file.path}.bozuk-$stamp-$i');
    }
    await file.rename(target.path);
  }

  Future<void> _tryQuarantine(File file) async {
    try {
      await _quarantine(file);
    } on FileSystemException {
      // Possibly locked right now; [_write] retries before replacing it.
    }
  }

  /// Returns an unmodifiable snapshot of all stored products sorted by name.
  List<Product> currentProducts() {
    final list = _products.values.toList()
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.barcode.compareTo(b.barcode);
      });
    return List.unmodifiable(list);
  }

  /// Returns an unmodifiable snapshot of all recorded sales.
  List<SaleRecord> currentSales() => List.unmodifiable(_sales);

  /// Serialized stock ledger for transfer to another device.
  Map<String, dynamic> exportLedger() => _ledger.toMap();

  /// Emits the current snapshot immediately, followed by live updates.
  Stream<List<Product>> watchProducts() async* {
    yield currentProducts();
    yield* _productsController.stream;
  }

  Product? getProduct(String barcode) => _products[barcode.trim()];

  String _nextId(DateTime at) =>
      '${at.microsecondsSinceEpoch}_${_instanceTag}_${++_idCounter}';

  Future<void> upsertProduct(Product product) async {
    final barcode = product.barcode;
    var stored = product;
    if (_ledger.isDeleted(barcode, product.updatedAt)) {
      // Re-created after a deletion dated later than this device's clock.
      stored = product.copyWith(
        updatedAt: _ledger.deletedAt[barcode]!
            .add(const Duration(milliseconds: 1)),
      );
    }
    _ledger.setStock(
      barcode,
      product.stockQuantity,
      at: stored.updatedAt,
      movementId: () => 'move_${_nextId(_now())}',
    );
    _products[barcode] = stored;
    await _saveLocalChange();
  }

  Future<void> adjustStock(String barcode, int delta) async {
    final trimmed = barcode.trim();
    if (!_products.containsKey(trimmed) || delta == 0) return;
    final now = _now();
    _ledger.addMovement(
      StockMovement(
        id: 'move_${_nextId(now)}',
        barcode: trimmed,
        delta: delta,
        createdAt: now,
      ),
    );
    _refreshStock(trimmed);
    await _saveLocalChange();
  }

  Future<void> deleteProduct(String barcode) async {
    final removed = _products.remove(barcode.trim());
    if (removed == null) return;
    final now = _now();
    _ledger.markDeleted(
      removed.barcode,
      now.isAfter(removed.updatedAt) ? now : removed.updatedAt,
    );
    await _saveLocalChange();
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
    final totalAmount = roundMoney(
      items.fold<double>(0, (sum, item) => sum + item.lineTotal),
    );
    final record = SaleRecord(
      id: 'local_${_nextId(now)}',
      items: List.unmodifiable(items),
      totalAmount: totalAmount,
      paidAmount: paidAmount,
      changeAmount:
          paidAmount == null ? null : roundMoney(paidAmount - totalAmount),
      devicePlatform: devicePlatform,
      createdAt: now,
    );
    _addSale(record);
    await _saveLocalChange();
    return record;
  }

  void _addSale(SaleRecord sale) {
    _sales.add(sale);
    _ledger.addSale(sale);
    for (final item in sale.items) {
      _refreshStock(item.barcode);
    }
  }

  void _refreshStock(String barcode) {
    final product = _products[barcode];
    if (product != null) {
      _products[barcode] =
          product.copyWith(stockQuantity: _ledger.stockOf(barcode));
    }
  }

  /// Merges data from another device. Safe to repeat with the same data.
  Future<SyncMergeResult> merge(SyncPackage incoming) async {
    final before = Map<String, Product>.of(_products);
    final knownSales = {for (final sale in _sales) sale.id};
    final newSales = [
      for (final sale in incoming.sales)
        if (knownSales.add(sale.id)) sale,
    ];
    final newlySold = <String, int>{};
    for (final sale in newSales) {
      _addSale(sale);
      for (final item in sale.items) {
        newlySold[item.barcode] =
            (newlySold[item.barcode] ?? 0) + item.quantity;
      }
    }

    final rawLedger = incoming.ledger;
    if (rawLedger == null) {
      _mergeVersion1Products(incoming.products, newlySold);
    } else {
      _ledger.mergeRecords(rawLedger);
      for (final product in incoming.products) {
        final existing = _products[product.barcode];
        if (existing == null || _isNewerDetails(product, existing)) {
          _products[product.barcode] = product;
        }
      }
      _products.removeWhere((b, p) => _ledger.isDeleted(b, p.updatedAt));
      _products.keys.toList().forEach(_refreshStock);
    }

    var added = 0;
    var updated = 0;
    var deducted = 0;
    _products.forEach((barcode, product) {
      final old = before[barcode];
      if (old == null) {
        added += 1;
        return;
      }
      final sold = newlySold[barcode] ?? 0;
      deducted += sold;
      final withoutSales = product.copyWith(
        stockQuantity: product.stockQuantity + sold,
      );
      if (withoutSales != old) updated += 1;
    });
    final result = SyncMergeResult(
      addedProducts: added,
      updatedProducts: updated,
      removedProducts:
          before.keys.where((b) => !_products.containsKey(b)).length,
      appliedSales: newSales.length,
      totalStockDeducted: deducted,
    );
    _emitProducts();
    await persist();
    return result;
  }

  /// Files from v1.2.1 and older carry only final stock numbers.
  void _mergeVersion1Products(
    List<Product> incoming,
    Map<String, int> newlySold,
  ) {
    for (final product in incoming) {
      final barcode = product.barcode;
      final existing = _products[barcode];
      if (existing == null
          ? _ledger.isDeleted(barcode, product.updatedAt)
          : !product.updatedAt.isAfter(existing.updatedAt)) {
        continue;
      }
      // With unseen sales the file's stock may simply reflect those sales, so
      // only an unexplained difference is taken as a stock entry.
      if (existing == null || !newlySold.containsKey(barcode)) {
        _ledger.setStock(
          barcode,
          product.stockQuantity,
          at: product.updatedAt,
          movementId: () =>
              'v1_${barcode}_${product.updatedAt.microsecondsSinceEpoch}',
        );
      }
      _products[barcode] = product;
      _refreshStock(barcode);
    }
  }

  /// Last edit wins; equal dates are decided the same way on every device.
  static bool _isNewerDetails(Product a, Product b) {
    final byDate = a.updatedAt.compareTo(b.updatedAt);
    if (byDate != 0) return byDate > 0;
    String key(Product p) => jsonEncode(p.copyWith(stockQuantity: 0).toMap());
    return key(a).compareTo(key(b)) > 0;
  }

  Future<void> _saveLocalChange() async {
    _emitProducts();
    await persist();
    if (!_localChangesController.isClosed) {
      _localChangesController.add(null);
    }
  }

  /// Writes the current state to disk. Calls are queued so that two saves can
  /// never write the same file at once.
  Future<void> persist() {
    final write = _lastWrite.then((_) => _write());
    _lastWrite = write.then((_) {}, onError: (_) {});
    return write;
  }

  Future<void> _write() async {
    final parent = storageFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final payload = jsonEncode({
      'schemaVersion': 2,
      'products': currentProducts().map((p) => p.toMap()).toList(),
      'sales': _sales.map((s) => s.toMap()).toList(),
      'stockLedger': _ledger.toMap(),
    });
    await _tempFile.writeAsString(payload, flush: true);
    if (await storageFile.exists()) {
      if (_mainFileIsGood) {
        await storageFile.rename(_backupFile.path);
      } else {
        await _quarantine(storageFile);
      }
    }
    await _tempFile.rename(storageFile.path);
    _mainFileIsGood = true;
  }

  void _emitProducts() {
    if (!_productsController.isClosed) {
      _productsController.add(currentProducts());
    }
  }

  Future<void> dispose() async {
    await _productsController.close();
    await _localChangesController.close();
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
