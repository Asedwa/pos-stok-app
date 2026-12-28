import 'dart:convert';

import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/storage/stock_ledger.dart';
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
    this.ledger,
  });

  /// Everything [engine] knows, ready to send to another device.
  factory SyncPackage.fromEngine(
    LocalStorageEngine engine, {
    required DateTime exportedAt,
    required String devicePlatform,
  }) {
    return SyncPackage(
      exportedAt: exportedAt,
      devicePlatform: devicePlatform,
      products: engine.currentProducts(),
      sales: engine.currentSales().toList()
        ..sort((a, b) => a.id.compareTo(b.id)),
      ledger: StockLedger.fromMap(engine.exportLedger()),
    );
  }

  static const int currentSchemaVersion = 2;

  final int schemaVersion;
  final DateTime exportedAt;
  final String devicePlatform;
  final List<Product> products;
  final List<SaleRecord> sales;

  /// Stock records; `null` in files created by v1.2.1 and older.
  final StockLedger? ledger;

  Map<String, dynamic> toMap() {
    return {
      'app': 'pos_stok_app',
      'schemaVersion': schemaVersion,
      'exportedAt': exportedAt.toIso8601String(),
      'devicePlatform': devicePlatform,
      'products': products.map((p) => p.toMap()).toList(),
      'sales': sales.map((s) => s.toMap()).toList(),
      if (ledger != null) 'stockLedger': ledger!.toMap(),
    };
  }

  /// Whether both packages hold the same data, ignoring who exported it when.
  bool hasSameContentAs(SyncPackage other) {
    String content(SyncPackage p) => jsonEncode(
          p.toMap()
            ..remove('exportedAt')
            ..remove('devicePlatform')
            ..remove('schemaVersion'),
        );
    return content(this) == content(other);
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
      final rawLedger = decoded['stockLedger'];
      return SyncPackage(
        schemaVersion: version.toInt(),
        exportedAt: exportedAt,
        devicePlatform: (decoded['devicePlatform'] as String?) ?? 'other',
        products: List.unmodifiable(products),
        sales: List.unmodifiable(sales),
        ledger: rawLedger is Map
            ? StockLedger.fromMap(Map<String, dynamic>.from(rawLedger))
            : null,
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
    this.removedProducts = 0,
    required this.appliedSales,
    required this.totalStockDeducted,
  });

  final int addedProducts;
  final int updatedProducts;
  final int removedProducts;
  final int appliedSales;
  final int totalStockDeducted;

  bool get hasChanges =>
      addedProducts > 0 ||
      updatedProducts > 0 ||
      removedProducts > 0 ||
      appliedSales > 0;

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
    if (removedProducts > 0) {
      parts.add('$removedProducts ürün silindi');
    }
    if (appliedSales > 0) {
      parts.add(
        '$appliedSales yeni satış işlendi ($totalStockDeducted adet stoktan düşüldü)',
      );
    }
    return '${parts.join(', ')}.';
  }
}

/// Merges [incoming] into [engine]; see [LocalStorageEngine.merge].
Future<SyncMergeResult> mergeSyncPackageIntoLocal({
  required LocalStorageEngine engine,
  required SyncPackage incoming,
}) =>
    engine.merge(incoming);
