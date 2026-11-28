import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// [ProductRepository] implementation backed by Cloud Firestore with offline persistence.
class FirestoreProductRepository implements ProductRepository {
  FirestoreProductRepository({
    this._firestore,
    this.offlineWriteTimeout = defaultOfflineWriteTimeout,
  });

  /// Maximum wait for server acknowledgment before treating a cached local write as queued offline.
  static const Duration defaultOfflineWriteTimeout = Duration(seconds: 2);

  final FirebaseFirestore? _firestore;
  final Duration offlineWriteTimeout;

  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _productsRef(String businessId) {
    return _db.collection('businesses').doc(businessId).collection('products');
  }

  /// Waits up to [timeout] for a Firestore write so real online errors surface while offline writes do not block.
  static Future<void> awaitOfflineWrite(
    Future<void> writeFuture,
    Duration timeout,
  ) {
    return writeFuture.timeout(timeout, onTimeout: () {});
  }

  /// Resolves a cache-first lookup with a bounded server fallback.
  ///
  /// Returns the cached value immediately when non-null; otherwise awaits
  /// [readServer] up to [timeout] and falls back to `null` on timeout or
  /// transient `unavailable` errors while rethrowing non-transient errors.
  static Future<T?> resolveOfflineFirstLookup<T>({
    required Future<T?> Function() readCache,
    required Future<T?> Function() readServer,
    required Duration timeout,
  }) async {
    try {
      final cached = await readCache();
      if (cached != null) {
        return cached;
      }
    } on FirebaseException {
      // Cache miss or unpopulated cache falls through to bounded server fetch.
    }

    try {
      return await readServer().timeout(timeout);
    } on TimeoutException {
      return null;
    } on FirebaseException catch (error) {
      if (error.code == 'unavailable') {
        return null;
      }
      rethrow;
    }
  }

  /// Normalizes Firestore [Timestamp] values (and pending `null` server timestamps) to [DateTime].
  static DateTime _convertTimestamp(
    dynamic value, {
    required DateTime fallback,
  }) {
    if (value is Timestamp) {
      return value.toDate();
    }
    if (value is DateTime) {
      return value;
    }
    if (value is String) {
      return DateTime.parse(value);
    }
    if (value == null) {
      return fallback;
    }
    throw ArgumentError('Unsupported Firestore timestamp value: $value');
  }

  /// Converts a Firestore product document map into a domain [Product], throwing if required fields are missing.
  static Product fromFirestoreMap(
    Map<String, dynamic> map, {
    String? fallbackBarcode,
    DateTime? fallbackNow,
  }) {
    final now = fallbackNow ?? DateTime.now();
    final normalized = <String, dynamic>{
      ...map,
      'barcode': map['barcode'] ?? fallbackBarcode,
      'createdAt': _convertTimestamp(map['createdAt'], fallback: now),
      'updatedAt': _convertTimestamp(map['updatedAt'], fallback: now),
    };
    return Product.fromMap(normalized);
  }

  /// Safely converts a Firestore document map into a [Product], returning `null` for partial or malformed docs.
  static Product? tryFromFirestoreMap(
    Map<String, dynamic> map, {
    String? fallbackBarcode,
    DateTime? fallbackNow,
  }) {
    final barcode = map['barcode'] ?? fallbackBarcode;
    if (barcode is! String || barcode.trim().isEmpty) {
      return null;
    }
    if (map['name'] is! String ||
        map['purchasePrice'] is! num ||
        map['salePrice'] is! num ||
        map['stockQuantity'] is! num) {
      return null;
    }
    try {
      return fromFirestoreMap(
        map,
        fallbackBarcode: fallbackBarcode,
        fallbackNow: fallbackNow,
      );
    } on Object {
      return null;
    }
  }

  /// Converts a domain [Product] into a Firestore write payload using server timestamps for updates.
  static Map<String, dynamic> toFirestoreMap(Product product) {
    return {
      'barcode': product.barcode,
      'name': product.name,
      'purchasePrice': product.purchasePrice,
      'salePrice': product.salePrice,
      'stockQuantity': product.stockQuantity,
      'lowStockThreshold': product.lowStockThreshold,
      'note': product.note,
      'createdAt': Timestamp.fromDate(product.createdAt),
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  @override
  Stream<List<Product>> watchProducts(String businessId) {
    return _productsRef(businessId).snapshots().map((snapshot) {
      final products = snapshot.docs
          .map(
            (doc) => tryFromFirestoreMap(
              doc.data(),
              fallbackBarcode: doc.id,
            ),
          )
          .whereType<Product>()
          .toList();
      products.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      return List.unmodifiable(products);
    });
  }

  @override
  Future<Product?> getByBarcode(String businessId, String barcode) {
    final docRef = _productsRef(businessId).doc(barcode);

    Future<Product?> readFrom([GetOptions? options]) async {
      final doc = await docRef.get(options);
      final data = doc.data();
      if (!doc.exists || data == null) {
        return null;
      }
      return tryFromFirestoreMap(data, fallbackBarcode: doc.id);
    }

    return resolveOfflineFirstLookup<Product>(
      readCache: () => readFrom(const GetOptions(source: Source.cache)),
      readServer: () => readFrom(),
      timeout: offlineWriteTimeout,
    );
  }

  @override
  Future<void> upsertProduct(String businessId, Product product) {
    return awaitOfflineWrite(
      _productsRef(businessId)
          .doc(product.barcode)
          .set(toFirestoreMap(product), SetOptions(merge: true)),
      offlineWriteTimeout,
    );
  }

  @override
  Future<void> adjustStock(String businessId, String barcode, int delta) {
    return awaitOfflineWrite(
      _productsRef(businessId).doc(barcode).set(
        {
          'barcode': barcode,
          'stockQuantity': FieldValue.increment(delta),
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      ),
      offlineWriteTimeout,
    );
  }

  @override
  Future<void> deleteProduct(String businessId, String barcode) {
    return awaitOfflineWrite(
      _productsRef(businessId).doc(barcode).delete(),
      offlineWriteTimeout,
    );
  }
}
