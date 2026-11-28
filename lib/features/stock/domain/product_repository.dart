import 'package:pos_stok_app/features/stock/domain/product.dart';

/// Filters [products] to low-stock items and sorts by stock ascending, then name ascending.
List<Product> filterAndSortLowStock(List<Product> products) {
  final lowStock = products.where((p) => p.isLowStock).toList();
  lowStock.sort((a, b) {
    final stockCompare = a.stockQuantity.compareTo(b.stockQuantity);
    if (stockCompare != 0) {
      return stockCompare;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return lowStock;
}

/// Abstract repository contract for managing products in a business's inventory.
abstract class ProductRepository {
  Stream<List<Product>> watchProducts(String businessId);
  Future<Product?> getByBarcode(String businessId, String barcode);
  Future<void> upsertProduct(String businessId, Product product);
  Future<void> adjustStock(String businessId, String barcode, int delta);
  Future<void> deleteProduct(String businessId, String barcode);
}
