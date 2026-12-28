import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

/// Immutable line item in an active cart or completed sale.
class CartItem {
  const CartItem({
    required this.barcode,
    required this.name,
    required this.unitPrice,
    required this.quantity,
  });

  final String barcode;
  final String name;
  final double unitPrice;
  final int quantity;

  /// Rounded line total (`unitPrice * quantity`) to 2 decimal places.
  double get lineTotal => roundMoney(unitPrice * quantity);

  /// Returns a copy of this item with the given fields replaced.
  CartItem copyWith({
    String? barcode,
    String? name,
    double? unitPrice,
    int? quantity,
  }) {
    return CartItem(
      barcode: barcode ?? this.barcode,
      name: name ?? this.name,
      unitPrice: unitPrice ?? this.unitPrice,
      quantity: quantity ?? this.quantity,
    );
  }

  /// Serializes this line item to a plain map including computed [lineTotal].
  Map<String, dynamic> toMap() {
    return {
      'barcode': barcode,
      'name': name,
      'unitPrice': unitPrice,
      'quantity': quantity,
      'lineTotal': lineTotal,
    };
  }

  /// Deserializes a [CartItem] from a plain map.
  factory CartItem.fromMap(Map<String, dynamic> map) {
    return CartItem(
      barcode: map['barcode'] as String,
      name: map['name'] as String,
      unitPrice: (map['unitPrice'] as num).toDouble(),
      quantity: (map['quantity'] as num).toInt(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CartItem &&
        other.barcode == barcode &&
        other.name == name &&
        other.unitPrice == unitPrice &&
        other.quantity == quantity;
  }

  @override
  int get hashCode => Object.hash(barcode, name, unitPrice, quantity);
}

/// Immutable record of a completed sale transaction.
class SaleRecord {
  const SaleRecord({
    required this.id,
    required this.items,
    required this.totalAmount,
    this.paidAmount,
    this.changeAmount,
    required this.devicePlatform,
    required this.createdAt,
  });

  final String id;
  final List<CartItem> items;
  final double totalAmount;
  final double? paidAmount;
  final double? changeAmount;
  final String devicePlatform;
  final DateTime createdAt;

  /// Serializes this sale record to a plain map with ISO-8601 `createdAt`.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'items': items.map((item) => item.toMap()).toList(),
      'totalAmount': totalAmount,
      'paidAmount': paidAmount,
      'changeAmount': changeAmount,
      'devicePlatform': devicePlatform,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  /// Deserializes a [SaleRecord] from a plain map.
  factory SaleRecord.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'] as List<dynamic>;
    final rawCreatedAt = map['createdAt'];
    final createdAt = rawCreatedAt is DateTime
        ? rawCreatedAt
        : DateTime.parse(rawCreatedAt as String);
    return SaleRecord(
      id: map['id'] as String,
      items: List.unmodifiable(
        rawItems
            .map((e) => CartItem.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
      ),
      totalAmount: (map['totalAmount'] as num).toDouble(),
      paidAmount: (map['paidAmount'] as num?)?.toDouble(),
      changeAmount: (map['changeAmount'] as num?)?.toDouble(),
      devicePlatform: (map['devicePlatform'] as String?) ?? 'other',
      createdAt: createdAt,
    );
  }
}

/// Immutable state for the active POS checkout cart.
class CartState {
  const CartState({
    this.items = const [],
    this.lastScannedProduct,
    this.paidAmount,
  });

  final List<CartItem> items;
  final Product? lastScannedProduct;
  final double? paidAmount;

  /// Rounded sum of all line totals in the cart.
  double get totalAmount =>
      roundMoney(items.fold<double>(0, (sum, item) => sum + item.lineTotal));

  /// Rounded change (`paidAmount - totalAmount`), or `null` when [paidAmount] is unset.
  double? get changeAmount =>
      paidAmount == null ? null : roundMoney(paidAmount! - totalAmount);

  /// Amount still missing when less than the total was received, otherwise 0.
  /// An unset [paidAmount] means the exact amount was paid.
  double get shortageAmount {
    final change = changeAmount;
    return change != null && change < 0 ? -change : 0;
  }

  /// Adds one unit of [product] to the cart and records it as [lastScannedProduct].
  CartState addProduct(Product product) {
    final existingIndex =
        items.indexWhere((item) => item.barcode == product.barcode);
    final updatedItems = List<CartItem>.of(items);
    if (existingIndex >= 0) {
      final existing = updatedItems[existingIndex];
      updatedItems[existingIndex] =
          existing.copyWith(quantity: existing.quantity + 1);
    } else {
      updatedItems.add(
        CartItem(
          barcode: product.barcode,
          name: product.name,
          unitPrice: product.salePrice,
          quantity: 1,
        ),
      );
    }
    return CartState(
      items: List.unmodifiable(updatedItems),
      lastScannedProduct: product,
      paidAmount: paidAmount,
    );
  }

  /// Updates the quantity of the item matching [barcode], removing it when `newQuantity <= 0`.
  CartState updateQuantity(String barcode, int newQuantity) {
    final updatedItems = <CartItem>[];
    for (final item in items) {
      if (item.barcode == barcode) {
        if (newQuantity > 0) {
          updatedItems.add(item.copyWith(quantity: newQuantity));
        }
      } else {
        updatedItems.add(item);
      }
    }
    return CartState(
      items: List.unmodifiable(updatedItems),
      lastScannedProduct: lastScannedProduct,
      paidAmount: paidAmount,
    );
  }

  /// Sets [paidAmount] for change calculation, or clears it when `null` is passed.
  CartState setPaidAmount(double? amount) {
    return CartState(
      items: items,
      lastScannedProduct: lastScannedProduct,
      paidAmount: amount,
    );
  }

  /// Resets the cart back to its initial empty state.
  CartState clear() {
    return const CartState();
  }
}
