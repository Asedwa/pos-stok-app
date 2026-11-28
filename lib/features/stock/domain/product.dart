/// Immutable domain model representing a stocked product identified by barcode.
class Product {
  const Product({
    required this.barcode,
    required this.name,
    required this.purchasePrice,
    required this.salePrice,
    required this.stockQuantity,
    this.lowStockThreshold = 5,
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
  });

  final String barcode;
  final String name;
  final double purchasePrice;
  final double salePrice;
  final int stockQuantity;
  final int lowStockThreshold;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Whether current stock is at or below [lowStockThreshold].
  bool get isLowStock => stockQuantity <= lowStockThreshold;

  /// Whether current stock is depleted (zero or negative).
  bool get isOutOfStock => stockQuantity <= 0;

  /// Returns a validation error message, or `null` if the product is valid.
  String? validate() {
    if (barcode.trim().isEmpty) {
      return 'Barkod boş olamaz.';
    }
    if (name.trim().isEmpty) {
      return 'Ürün adı boş olamaz.';
    }
    if (!purchasePrice.isFinite || purchasePrice < 0) {
      return 'Alış fiyatı negatif olamaz.';
    }
    if (!salePrice.isFinite || salePrice < 0) {
      return 'Satış fiyatı negatif olamaz.';
    }
    if (lowStockThreshold < 0) {
      return 'Düşük stok eşiği negatif olamaz.';
    }
    return null;
  }

  /// Returns a copy of this product with the given fields replaced.
  Product copyWith({
    String? barcode,
    String? name,
    double? purchasePrice,
    double? salePrice,
    int? stockQuantity,
    int? lowStockThreshold,
    String? note,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Product(
      barcode: barcode ?? this.barcode,
      name: name ?? this.name,
      purchasePrice: purchasePrice ?? this.purchasePrice,
      salePrice: salePrice ?? this.salePrice,
      stockQuantity: stockQuantity ?? this.stockQuantity,
      lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Serializes this product to a plain map with ISO-8601 timestamps.
  Map<String, dynamic> toMap() {
    return {
      'barcode': barcode,
      'name': name,
      'purchasePrice': purchasePrice,
      'salePrice': salePrice,
      'stockQuantity': stockQuantity,
      'lowStockThreshold': lowStockThreshold,
      'note': note,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  /// Deserializes a product from a map, accepting ISO-8601 strings or [DateTime] values.
  factory Product.fromMap(Map<String, dynamic> map) {
    return Product(
      barcode: map['barcode'] as String,
      name: map['name'] as String,
      purchasePrice: (map['purchasePrice'] as num).toDouble(),
      salePrice: (map['salePrice'] as num).toDouble(),
      stockQuantity: (map['stockQuantity'] as num).toInt(),
      lowStockThreshold: (map['lowStockThreshold'] as num?)?.toInt() ?? 5,
      note: map['note'] as String? ?? '',
      createdAt: _parseDateTime(map['createdAt'], 'createdAt'),
      updatedAt: _parseDateTime(map['updatedAt'], 'updatedAt'),
    );
  }

  static DateTime _parseDateTime(dynamic value, String fieldName) {
    if (value is DateTime) {
      return value;
    }
    if (value is String) {
      return DateTime.parse(value);
    }
    throw ArgumentError('Invalid $fieldName value: $value');
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Product &&
        other.barcode == barcode &&
        other.name == name &&
        other.purchasePrice == purchasePrice &&
        other.salePrice == salePrice &&
        other.stockQuantity == stockQuantity &&
        other.lowStockThreshold == lowStockThreshold &&
        other.note == note &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
        barcode,
        name,
        purchasePrice,
        salePrice,
        stockQuantity,
        lowStockThreshold,
        note,
        createdAt,
        updatedAt,
      );
}
