import 'package:pos_stok_app/features/sales/domain/sale.dart';

/// Abstract repository contract for recording completed sales and decrementing stock.
abstract class SaleRepository {
  Future<SaleRecord> completeSale({
    required String businessId,
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
  });
}
