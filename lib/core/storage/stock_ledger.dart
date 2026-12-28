import 'package:pos_stok_app/features/sales/domain/sale.dart';

/// Stock a product started with, before any [StockMovement] or sale.
class StockOpening {
  const StockOpening({
    required this.barcode,
    required this.quantity,
    required this.asOf,
  });

  final String barcode;
  final int quantity;
  final DateTime asOf;

  /// Total order used when two devices registered the same barcode separately.
  bool winsOver(StockOpening other) {
    final byDate = asOf.compareTo(other.asOf);
    return byDate != 0 ? byDate > 0 : quantity > other.quantity;
  }

  Map<String, dynamic> toMap() => {
        'barcode': barcode,
        'quantity': quantity,
        'asOf': asOf.toIso8601String(),
      };

  factory StockOpening.fromMap(Map<String, dynamic> map) => StockOpening(
        barcode: map['barcode'] as String,
        quantity: (map['quantity'] as num).toInt(),
        asOf: DateTime.parse(map['asOf'] as String),
      );
}

/// One manual stock change (restock or count correction). Sales are not
/// movements; they already carry their own quantities.
class StockMovement {
  const StockMovement({
    required this.id,
    required this.barcode,
    required this.delta,
    required this.createdAt,
  });

  final String id;
  final String barcode;
  final int delta;
  final DateTime createdAt;

  Map<String, dynamic> toMap() => {
        'id': id,
        'barcode': barcode,
        'delta': delta,
        'createdAt': createdAt.toIso8601String(),
      };

  factory StockMovement.fromMap(Map<String, dynamic> map) => StockMovement(
        id: map['id'] as String,
        barcode: map['barcode'] as String,
        delta: (map['delta'] as num).toInt(),
        createdAt: DateTime.parse(map['createdAt'] as String),
      );
}

/// Stock kept as a set of records instead of one mutable number:
/// `stock = opening + movements - sales`.
///
/// Every record is identified, so merging two ledgers is a plain union and
/// gives the same stock on every device regardless of merge order or repeats.
class StockLedger {
  StockLedger();

  final Map<String, StockOpening> _openings = {};
  final Map<String, StockMovement> _movements = {};
  final Map<String, DateTime> _deletedAt = {};
  final Map<String, int> _movedTotals = {};
  final Map<String, int> _soldTotals = {};

  Iterable<StockOpening> get openings => _openings.values;
  Iterable<StockMovement> get movements => _movements.values;
  Map<String, DateTime> get deletedAt => Map.unmodifiable(_deletedAt);

  bool hasOpening(String barcode) => _openings.containsKey(barcode);

  int stockOf(String barcode) =>
      (_openings[barcode]?.quantity ?? 0) +
      (_movedTotals[barcode] ?? 0) -
      (_soldTotals[barcode] ?? 0);

  void addSale(SaleRecord sale) {
    for (final item in sale.items) {
      _soldTotals[item.barcode] =
          (_soldTotals[item.barcode] ?? 0) + item.quantity;
    }
  }

  void addMovement(StockMovement movement) {
    final existing = _movements[movement.id];
    // Same id with another delta only happens when one old transfer file was
    // imported on two devices; pick the same winner everywhere.
    if (existing != null && existing.delta >= movement.delta) return;
    _movements[movement.id] = movement;
    _movedTotals[movement.barcode] = (_movedTotals[movement.barcode] ?? 0) +
        movement.delta -
        (existing?.delta ?? 0);
  }

  void addOpening(StockOpening opening) {
    final existing = _openings[opening.barcode];
    if (existing == null || opening.winsOver(existing)) {
      _openings[opening.barcode] = opening;
    }
  }

  /// Records whatever is needed for [stockOf] to become [target].
  void setStock(
    String barcode,
    int target, {
    required DateTime at,
    required String Function() movementId,
  }) {
    final difference = target - stockOf(barcode);
    if (!hasOpening(barcode)) {
      _openings[barcode] =
          StockOpening(barcode: barcode, quantity: difference, asOf: at);
    } else if (difference != 0) {
      addMovement(
        StockMovement(
          id: movementId(),
          barcode: barcode,
          delta: difference,
          createdAt: at,
        ),
      );
    }
  }

  void markDeleted(String barcode, DateTime at) {
    final existing = _deletedAt[barcode];
    if (existing == null || at.isAfter(existing)) {
      _deletedAt[barcode] = at;
    }
  }

  /// Whether a product last edited at [updatedAt] has since been deleted.
  bool isDeleted(String barcode, DateTime updatedAt) {
    final at = _deletedAt[barcode];
    return at != null && !updatedAt.isAfter(at);
  }

  /// Merges everything except sales, which the caller de-duplicates by id.
  void mergeRecords(StockLedger other) {
    other._openings.values.forEach(addOpening);
    other._movements.values.forEach(addMovement);
    other._deletedAt.forEach(markDeleted);
  }

  Map<String, dynamic> toMap() {
    final barcodes = _openings.keys.toList()..sort();
    final ids = _movements.keys.toList()..sort();
    final deleted = _deletedAt.keys.toList()..sort();
    return {
      'openings': [for (final b in barcodes) _openings[b]!.toMap()],
      'movements': [for (final id in ids) _movements[id]!.toMap()],
      'deleted': {
        for (final b in deleted) b: _deletedAt[b]!.toIso8601String(),
      },
    };
  }

  factory StockLedger.fromMap(Map<String, dynamic> map) {
    final ledger = StockLedger();
    for (final raw in map['openings'] as List<dynamic>) {
      ledger.addOpening(
        StockOpening.fromMap(Map<String, dynamic>.from(raw as Map)),
      );
    }
    for (final raw in map['movements'] as List<dynamic>) {
      ledger.addMovement(
        StockMovement.fromMap(Map<String, dynamic>.from(raw as Map)),
      );
    }
    (map['deleted'] as Map<dynamic, dynamic>).forEach((barcode, at) {
      ledger.markDeleted(barcode as String, DateTime.parse(at as String));
    });
    return ledger;
  }
}
