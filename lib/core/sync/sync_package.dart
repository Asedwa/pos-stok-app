import 'dart:convert';

import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

/// Portable JSON transfer package for syncing products and sales between
/// Android and Windows devices without requiring a cloud connection.
class SyncPackage {
  const SyncPackage({
    this.schemaVersion = currentSchemaVersion,
    required this.exportedAt,
    required this.devicePlatform,
    required this.products,
    required this.sales,
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final DateTime exportedAt;
  final String devicePlatform;
  final List<Product> products;
  final List<SaleRecord> sales;

  Map<String, dynamic> toMap() {
    return {
      'app': 'pos_stok_app',
      'schemaVersion': schemaVersion,
      'exportedAt': exportedAt.toIso8601String(),
      'devicePlatform': devicePlatform,
      'products': products.map((p) => p.toMap()).toList(),
      'sales': sales.map((s) => s.toMap()).toList(),
    };
  }

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toMap());

  factory SyncPackage.fromJsonString(String raw) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on Object {
      throw const FormatException(
        'Dosya geçerli bir JSON formatında değil.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Geçersiz senkronizasyon dosyası yapısı.',
      );
    }
    final version = decoded['schemaVersion'];
    if (version is! num || version.toInt() < 1) {
      throw const FormatException(
        'Bu dosya POS & Stok Uygulaması aktarım dosyası değil.',
      );
    }
    final rawProducts = decoded['products'];
    final rawSales = decoded['sales'];
    if (rawProducts is! List || rawSales is! List) {
      throw const FormatException(
        'Dosyada ürün veya satış listesi eksik.',
      );
    }
    try {
      final products = rawProducts
          .map((e) => Product.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      final sales = rawSales
          .map((e) => SaleRecord.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      final rawExportedAt = decoded['exportedAt'];
      final exportedAt = rawExportedAt is String
          ? DateTime.parse(rawExportedAt)
          : DateTime.now();
      return SyncPackage(
        schemaVersion: version.toInt(),
        exportedAt: exportedAt,
        devicePlatform: (decoded['devicePlatform'] as String?) ?? 'other',
        products: List.unmodifiable(products),
        sales: List.unmodifiable(sales),
      );
    } on Object {
      throw const FormatException(
        'Dosyadaki ürün veya satış verileri okunamadı.',
      );
    }
  }
}

/// Summary of what changed after merging an imported [SyncPackage].
class SyncMergeResult {
  const SyncMergeResult({
    required this.addedProducts,
    required this.updatedProducts,
    required this.appliedSales,
    required this.totalStockDeducted,
  });

  final int addedProducts;
  final int updatedProducts;
  final int appliedSales;
  final int totalStockDeducted;

  bool get hasChanges =>
      addedProducts > 0 || updatedProducts > 0 || appliedSales > 0;

  String get summaryMessage {
    if (!hasChanges) {
      return 'Tüm veriler zaten güncel, yeni değişiklik yok.';
    }
    final parts = <String>[];
    if (addedProducts > 0) {
      parts.add('$addedProducts yeni ürün eklendi');
    }
    if (updatedProducts > 0) {
      parts.add('$updatedProducts ürün güncellendi');
    }
    if (appliedSales > 0) {
      parts.add(
        '$appliedSales yeni satış işlendi ($totalStockDeducted adet stoktan düşüldü)',
      );
    }
    return '${parts.join(', ')}.';
  }
}

/// Merges [incoming] products and unseen sales into [engine] idempotently:
/// - New barcodes are added with their current stock from the file.
/// - Unseen sales (by `sale.id`) deduct stock from existing barcodes and are
///   recorded locally so re-importing the same file never double-deducts.
/// - Existing products with newer `updatedAt` update metadata (and stock when
///   no unseen sales already adjusted that barcode).
Future<SyncMergeResult> mergeSyncPackageIntoLocal({
  required LocalStorageEngine engine,
  required SyncPackage incoming,
}) async {
  final mergedProducts = <String, Product>{
    for (final p in engine.currentProducts()) p.barcode: p,
  };
  final existingSaleIds = engine.currentSales().map((s) => s.id).toSet();

  // Identify sales that have not yet been applied on this device.
  final unseenSales = incoming.sales
      .where((sale) => !existingSaleIds.contains(sale.id))
      .toList();

  final unseenDeductionsByBarcode = <String, int>{};
  for (final sale in unseenSales) {
    for (final item in sale.items) {
      unseenDeductionsByBarcode[item.barcode] =
          (unseenDeductionsByBarcode[item.barcode] ?? 0) + item.quantity;
    }
  }

  var addedProducts = 0;
  var updatedProducts = 0;
  var totalStockDeducted = 0;
  final newlyAddedBarcodes = <String>{};

  for (final incomingProduct in incoming.products) {
    final existing = mergedProducts[incomingProduct.barcode];
    if (existing == null) {
      // Incoming product's stockQuantity already reflects sales made on the source device.
      mergedProducts[incomingProduct.barcode] = incomingProduct;
      newlyAddedBarcodes.add(incomingProduct.barcode);
      addedProducts += 1;
      continue;
    }

    final unseenDeduction =
        unseenDeductionsByBarcode[incomingProduct.barcode] ?? 0;
    final isNewer = incomingProduct.updatedAt.isAfter(existing.updatedAt);

    if (unseenDeduction > 0) {
      // Apply unseen sale stock deduction on top of local stock, plus newer metadata if any.
      final updated = (isNewer
              ? existing.copyWith(
                  name: incomingProduct.name,
                  purchasePrice: incomingProduct.purchasePrice,
                  salePrice: incomingProduct.salePrice,
                  lowStockThreshold: incomingProduct.lowStockThreshold,
                  note: incomingProduct.note,
                  updatedAt: incomingProduct.updatedAt,
                )
              : existing)
          .copyWith(
        stockQuantity: existing.stockQuantity - unseenDeduction,
      );
      mergedProducts[incomingProduct.barcode] = updated;
      totalStockDeducted += unseenDeduction;
      if (isNewer) {
        updatedProducts += 1;
      }
    } else if (isNewer) {
      // No unseen sales for this barcode, so accept the newer product snapshot (e.g. restock/price edit).
      mergedProducts[incomingProduct.barcode] = incomingProduct;
      updatedProducts += 1;
    }
  }

  // Handle unseen sales referencing an existing local barcode that wasn't in incoming.products.
  for (final entry in unseenDeductionsByBarcode.entries) {
    if (newlyAddedBarcodes.contains(entry.key)) continue;
    final inIncomingProducts =
        incoming.products.any((p) => p.barcode == entry.key);
    if (inIncomingProducts) continue;
    final existing = mergedProducts[entry.key];
    if (existing != null) {
      mergedProducts[entry.key] = existing.copyWith(
        stockQuantity: existing.stockQuantity - entry.value,
      );
      totalStockDeducted += entry.value;
    }
  }

  if (addedProducts > 0 || updatedProducts > 0 || unseenSales.isNotEmpty) {
    await engine.applyMergedState(
      updatedProducts: mergedProducts,
      addedSales: unseenSales,
    );
  }

  return SyncMergeResult(
    addedProducts: addedProducts,
    updatedProducts: updatedProducts,
    appliedSales: unseenSales.length,
    totalStockDeducted: totalStockDeducted,
  );
}
