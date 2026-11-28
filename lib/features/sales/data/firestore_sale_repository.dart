import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';

/// [SaleRepository] implementation persisting sales and stock decrements atomically via [WriteBatch].
class FirestoreSaleRepository implements SaleRepository {
  FirestoreSaleRepository({
    this._firestore,
    this.offlineWriteTimeout = defaultOfflineWriteTimeout,
  });

  /// Maximum wait for server acknowledgment before treating a cached batch commit as queued offline.
  static const Duration defaultOfflineWriteTimeout = Duration(seconds: 2);

  final FirebaseFirestore? _firestore;
  final Duration offlineWriteTimeout;

  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;

  /// Waits up to [timeout] for a Firestore write so real online errors surface while offline writes do not block.
  static Future<void> awaitOfflineWrite(
    Future<void> writeFuture,
    Duration timeout,
  ) {
    return writeFuture.timeout(timeout, onTimeout: () {});
  }

  /// Aggregates sold quantities per distinct barcode so batch updates never collide on duplicate lines.
  static Map<String, int> aggregateQuantities(List<CartItem> items) {
    final totals = <String, int>{};
    for (final item in items) {
      totals.update(
        item.barcode,
        (existing) => existing + item.quantity,
        ifAbsent: () => item.quantity,
      );
    }
    return totals;
  }

  /// Builds a rounded [SaleRecord] from cart items and optional payment amount.
  static SaleRecord buildSaleRecord({
    required String id,
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
    required DateTime createdAt,
  }) {
    final totalAmount = roundMoney(
      items.fold<double>(0, (total, item) => total + item.lineTotal),
    );
    final changeAmount =
        paidAmount == null ? null : roundMoney(paidAmount - totalAmount);
    return SaleRecord(
      id: id,
      items: List.unmodifiable(items),
      totalAmount: totalAmount,
      paidAmount: paidAmount,
      changeAmount: changeAmount,
      devicePlatform: devicePlatform,
      createdAt: createdAt,
    );
  }

  /// Converts a [SaleRecord] into a Firestore sale document payload with a server timestamp.
  static Map<String, dynamic> toFirestoreMap(SaleRecord record) {
    return {
      ...record.toMap(),
      'createdAt': FieldValue.serverTimestamp(),
    };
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
    for (final item in items) {
      if (item.quantity <= 0) {
        throw ArgumentError.value(
          item.quantity,
          'items',
          'Ürün adedi sıfır veya negatif olamaz (${item.barcode}).',
        );
      }
    }

    final businessRef = _db.collection('businesses').doc(businessId);
    final saleRef = businessRef.collection('sales').doc();
    final record = buildSaleRecord(
      id: saleRef.id,
      items: items,
      paidAmount: paidAmount,
      devicePlatform: devicePlatform,
      createdAt: DateTime.now(),
    );

    final batch = _db.batch();
    batch.set(saleRef, toFirestoreMap(record));

    final quantitiesByBarcode = aggregateQuantities(items);
    for (final entry in quantitiesByBarcode.entries) {
      final productRef = businessRef.collection('products').doc(entry.key);
      batch.set(
        productRef,
        {
          'stockQuantity': FieldValue.increment(-entry.value),
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    }

    await awaitOfflineWrite(batch.commit(), offlineWriteTimeout);
    return record;
  }
}
