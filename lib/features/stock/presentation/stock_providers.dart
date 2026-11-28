import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// Default low-stock threshold applied to newly created products (editable from Settings).
final defaultLowStockThresholdProvider = StateProvider<int>((ref) => 5);

/// Live stream of all products belonging to the active business.
final productsStreamProvider = StreamProvider<List<Product>>((ref) {
  final businessId = ref.watch(activeBusinessIdProvider);
  if (businessId.isEmpty) {
    return Stream.value(const <Product>[]);
  }
  final repository = ref.watch(productRepositoryProvider);
  return repository.watchProducts(businessId);
});

/// Live filtered and sorted list of products at or below their low-stock threshold.
final lowStockProductsProvider = Provider<List<Product>>((ref) {
  final products = ref.watch(productsStreamProvider).asData?.value ?? const [];
  return filterAndSortLowStock(products);
});

/// Total count of low-stock and out-of-stock products for navigation badges.
final lowStockCountProvider = Provider<int>((ref) {
  return ref.watch(lowStockProductsProvider).length;
});
