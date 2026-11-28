import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// [ProductRepository] implementation backed by Cloud Firestore with offline persistence.
class FirestoreProductRepository implements ProductRepository {
  FirestoreProductRepository({this._firestore});

  final FirebaseFirestore? _firestore;

  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _productsRef(String businessId) {
    return _db.collection('businesses').doc(businessId).collection('products');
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

  /// Converts a Firestore product document map into a domain [Product].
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
            (doc) => fromFirestoreMap(
              doc.data(),
              fallbackBarcode: doc.id,
            ),
          )
          .toList();
      products.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      return List.unmodifiable(products);
    });
  }

  @override
  Future<Product?> getByBarcode(String businessId, String barcode) async {
    final doc = await _productsRef(businessId).doc(barcode).get();
    final data = doc.data();
    if (!doc.exists || data == null) {
      return null;
    }
    return fromFirestoreMap(data, fallbackBarcode: doc.id);
  }

  @override
  Future<void> upsertProduct(String businessId, Product product) {
    return _productsRef(businessId)
        .doc(product.barcode)
        .set(toFirestoreMap(product), SetOptions(merge: true));
  }

  @override
  Future<void> adjustStock(String businessId, String barcode, int delta) {
    return _productsRef(businessId).doc(barcode).set(
      {
        'barcode': barcode,
        'stockQuantity': FieldValue.increment(delta),
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  @override
  Future<void> deleteProduct(String businessId, String barcode) {
    return _productsRef(businessId).doc(barcode).delete();
  }
}
