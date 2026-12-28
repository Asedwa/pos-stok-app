import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/presentation/product_form_sheet.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_screen.dart';

import '../../../fakes/fake_repositories.dart';

class _FailingLookupProductRepository extends FakeProductRepository {
  @override
  Future<Product?> getByBarcode(String businessId, String barcode) async {
    throw StateError('Ağ zaman aşımı');
  }
}

void main() {
  Product makeProduct({
    required String barcode,
    required String name,
    double purchasePrice = 10.0,
    double salePrice = 20.0,
    required int stockQuantity,
    int lowStockThreshold = 5,
    String note = '',
  }) {
    final now = DateTime(2026, 11, 28, 12, 0);
    return Product(
      barcode: barcode,
      name: name,
      purchasePrice: purchasePrice,
      salePrice: salePrice,
      stockQuantity: stockQuantity,
      lowStockThreshold: lowStockThreshold,
      note: note,
      createdAt: now,
      updatedAt: now,
    );
  }

  late FakeProductRepository productRepo;

  setUp(() async {
    productRepo = FakeProductRepository();

    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690001',
        name: 'Filtre Kahve',
        purchasePrice: 40.0,
        salePrice: 65.0,
        stockQuantity: 15,
        lowStockThreshold: 5,
      ),
    );
    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690002',
        name: 'Süt 1L',
        purchasePrice: 20.0,
        salePrice: 32.5,
        stockQuantity: 3,
        lowStockThreshold: 5,
      ),
    );
    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690003',
        name: 'Şeker 1kg',
        purchasePrice: 25.0,
        salePrice: 39.9,
        stockQuantity: 0,
        lowStockThreshold: 5,
      ),
    );
  });

  tearDown(() {
    productRepo.dispose();
  });

  Widget buildTestApp({
    String platform = 'windows',
    String? initialBarcodeToCreate,
    VoidCallback? onInitialBarcodeHandled,
  }) {
    return ProviderScope(
      overrides: [
        productRepositoryProvider.overrideWithValue(productRepo),
        activeBusinessIdProvider.overrideWithValue('biz-1'),
        devicePlatformProvider.overrideWithValue(platform),
      ],
      child: MaterialApp(
        home: StockScreen(
          initialBarcodeToCreate: initialBarcodeToCreate,
          onInitialBarcodeHandled: onInitialBarcodeHandled,
        ),
      ),
    );
  }

  Future<void> simulateHardwareScan(WidgetTester tester, String barcode) async {
    for (final char in barcode.split('')) {
      final key = LogicalKeyboardKey(char.codeUnitAt(0));
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  }

  group('StockScreen', () {
    testWidgets('renders Tüm Ürünler and Azalan Stoklar tabs with low-stock badge count and sorted list', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Tüm Ürünler'), findsOneWidget);
      expect(find.text('Azalan Stoklar'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Tüm Ürünler shows all 3 products.
      expect(find.text('Filtre Kahve'), findsOneWidget);
      expect(find.text('Süt 1L'), findsOneWidget);
      expect(find.text('Şeker 1kg'), findsOneWidget);

      // Switch to Azalan Stoklar tab.
      await tester.tap(find.text('Azalan Stoklar'));
      await tester.pumpAndSettle();

      expect(find.text('Filtre Kahve'), findsNothing);
      expect(find.text('Şeker 1kg'), findsOneWidget);
      expect(find.text('Süt 1L'), findsOneWidget);

      // Verify lowest stock first: Şeker 1kg (0) appears above Süt 1L (3).
      final sekerY = tester.getTopLeft(find.text('Şeker 1kg')).dy;
      final sutY = tester.getTopLeft(find.text('Süt 1L')).dy;
      expect(sekerY, lessThan(sutY));
    });

    testWidgets('search bar filters products by name or barcode', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      final searchField = find.widgetWithText(TextField, 'Ürün adı veya barkod ara...');
      await tester.enterText(searchField, '8690002');
      await tester.pump();

      expect(find.text('Süt 1L'), findsOneWidget);
      expect(find.text('Filtre Kahve'), findsNothing);
      expect(find.text('Şeker 1kg'), findsNothing);

      await tester.enterText(searchField, 'kahve');
      await tester.pump();

      expect(find.text('Filtre Kahve'), findsOneWidget);
      expect(find.text('Süt 1L'), findsNothing);
    });

    testWidgets('submitting ProductFormSheet creates a product with comma/dot decimals and note', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Yeni Ürün'));
      await tester.pumpAndSettle();

      expect(find.byType(ProductFormSheet), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Barkod'), '8690099');
      await tester.enterText(find.widgetWithText(TextFormField, 'Ürün Adı'), 'Türk Kahvesi');
      await tester.enterText(find.widgetWithText(TextFormField, 'Alış Fiyatı'), '12,50');
      await tester.enterText(find.widgetWithText(TextFormField, 'Satış Fiyatı'), '18.75');
      await tester.enterText(find.widgetWithText(TextFormField, 'Stok Adedi'), '20');
      await tester.enterText(find.widgetWithText(TextFormField, 'Kritik Stok Eşiği'), '4');
      await tester.enterText(find.widgetWithText(TextFormField, 'Not'), 'Orta kavrum');

      await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
      await tester.pumpAndSettle();

      final saved = await productRepo.getByBarcode('biz-1', '8690099');
      expect(saved, isNotNull);
      expect(saved!.name, 'Türk Kahvesi');
      expect(saved.purchasePrice, 12.5);
      expect(saved.salePrice, 18.75);
      expect(saved.stockQuantity, 20);
      expect(saved.lowStockThreshold, 4);
      expect(saved.note, 'Orta kavrum');
      expect(find.text('Türk Kahvesi'), findsOneWidget);
    });

    testWidgets('rejects negative stock on new product but allows restocking existing negative-stock product', (tester) async {
      await productRepo.upsertProduct(
        'biz-1',
        makeProduct(
          barcode: '8690004',
          name: 'Çay 500g',
          stockQuantity: -2,
        ),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // 1) Creating new product with negative stock fails inline validation.
      await tester.tap(find.widgetWithText(FilledButton, 'Yeni Ürün'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextFormField, 'Barkod'), '8690077');
      await tester.enterText(find.widgetWithText(TextFormField, 'Ürün Adı'), 'Bisküvi');
      await tester.enterText(find.widgetWithText(TextFormField, 'Alış Fiyatı'), '5');
      await tester.enterText(find.widgetWithText(TextFormField, 'Satış Fiyatı'), '10');
      await tester.enterText(find.widgetWithText(TextFormField, 'Stok Adedi'), '-1');

      await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
      await tester.pumpAndSettle();

      expect(find.text('Stok adedi negatif olamaz.'), findsOneWidget);
      expect(await productRepo.getByBarcode('biz-1', '8690077'), isNull);

      await tester.tap(find.widgetWithText(TextButton, 'İptal'));
      await tester.pumpAndSettle();

      // 2) Opening existing negative-stock product allows quick restock (+5) and saving.
      await tester.tap(find.text('Çay 500g'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, '+5'));
      await tester.pumpAndSettle();

      var updated = await productRepo.getByBarcode('biz-1', '8690004');
      expect(updated?.stockQuantity, 3);

      await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
      await tester.pumpAndSettle();

      updated = await productRepo.getByBarcode('biz-1', '8690004');
      expect(updated?.stockQuantity, 3);
    });

    testWidgets('opens ProductFormSheet automatically when initialBarcodeToCreate is passed', (tester) async {
      var handled = false;
      await tester.pumpWidget(
        buildTestApp(
          initialBarcodeToCreate: '8695555',
          onInitialBarcodeHandled: () => handled = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(handled, isTrue);
      expect(find.byType(ProductFormSheet), findsOneWidget);
      final barcodeField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Barkod'),
      );
      expect(barcodeField.controller?.text, '8695555');
    });

    testWidgets('hardware barcode scan opens edit form for existing product and create form for unknown product', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Existing barcode opens edit form with product name pre-filled.
      await simulateHardwareScan(tester, '8690002');
      await tester.pumpAndSettle();

      expect(find.byType(ProductFormSheet), findsOneWidget);
      final nameField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Ürün Adı'),
      );
      expect(nameField.controller?.text, 'Süt 1L');

      await tester.tap(find.widgetWithText(TextButton, 'İptal'));
      await tester.pumpAndSettle();

      // Unknown barcode opens create form with barcode pre-filled.
      await simulateHardwareScan(tester, '8698888');
      await tester.pumpAndSettle();

      expect(find.byType(ProductFormSheet), findsOneWidget);
      final barcodeField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Barkod'),
      );
      expect(barcodeField.controller?.text, '8698888');
    });

    testWidgets('renders cleanly on narrow 360px phone viewport without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildTestApp(platform: 'android'));
      await tester.pumpAndSettle();

      expect(find.text('Kamerayla Barkod Tara'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Yeni Ürün'));
      await tester.pumpAndSettle();

      expect(find.byType(ProductFormSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows Tükendi and Kritik status badges and respects defaultLowStockThresholdProvider', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            productRepositoryProvider.overrideWithValue(productRepo),
            activeBusinessIdProvider.overrideWithValue('biz-1'),
            devicePlatformProvider.overrideWithValue('windows'),
            defaultLowStockThresholdProvider.overrideWith((ref) => 8),
          ],
          child: const MaterialApp(home: StockScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Out-of-stock (0) shows Tükendi; low-stock (3) shows Kritik; healthy (15) shows Stok.
      expect(find.text('Tükendi'), findsOneWidget);
      expect(find.text('Kritik'), findsOneWidget);
      expect(find.text('Stok'), findsOneWidget);

      // Opening new product form pre-fills default threshold from provider (8).
      await tester.tap(find.widgetWithText(FilledButton, 'Yeni Ürün'));
      await tester.pumpAndSettle();

      final thresholdField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Kritik Stok Eşiği'),
      );
      expect(thresholdField.controller?.text, '8');
    });

    testWidgets('re-enables HardwareBarcodeListener after quick restock and İptal so subsequent scans still work', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Open existing product, trigger stream emission via quick restock (+5), then cancel.
      await tester.tap(find.text('Süt 1L'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, '+5'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'İptal'));
      await tester.pumpAndSettle();

      // Subsequent hardware barcode scan must still open the form.
      await simulateHardwareScan(tester, '8690001');
      await tester.pumpAndSettle();

      expect(find.byType(ProductFormSheet), findsOneWidget);
      final nameField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Ürün Adı'),
      );
      expect(nameField.controller?.text, 'Filtre Kahve');
    });

    testWidgets('handles getByBarcode repository errors gracefully without unhandled exception', (tester) async {
      final failingRepo = _FailingLookupProductRepository();
      addTearDown(failingRepo.dispose);

      await failingRepo.upsertProduct(
        'biz-1',
        makeProduct(
          barcode: '8690001',
          name: 'Filtre Kahve',
          stockQuantity: 15,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            productRepositoryProvider.overrideWithValue(failingRepo),
            activeBusinessIdProvider.overrideWithValue('biz-1'),
            devicePlatformProvider.overrideWithValue('windows'),
          ],
          child: const MaterialApp(home: StockScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Existing in-memory product opens cleanly even if repo.getByBarcode would throw.
      await simulateHardwareScan(tester, '8690001');
      await tester.pumpAndSettle();
      expect(find.byType(ProductFormSheet), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'İptal'));
      await tester.pumpAndSettle();

      // Unknown barcode hits repo.getByBarcode -> throws -> SnackBar shown, no unhandled exception.
      await simulateHardwareScan(tester, '8699999');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(ProductFormSheet), findsNothing);
      expect(
        find.textContaining('Barkod sorgulanırken hata oluştu'),
        findsOneWidget,
      );
    });

    testWidgets('deletes a product only after confirmation', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Süt 1L'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(await productRepo.getByBarcode('biz-1', '8690002'), isNotNull);

      await tester.tap(find.text('Sil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ürünü Sil'));
      await tester.pumpAndSettle();
      expect(await productRepo.getByBarcode('biz-1', '8690002'), isNull);
      expect(find.text('Süt 1L'), findsNothing);
    });

    testWidgets('saving the form keeps a sale made while it was open',
        (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Süt 1L'));
      await tester.pumpAndSettle();

      await productRepo.adjustStock('biz-1', '8690002', -2);
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      final saved = await productRepo.getByBarcode('biz-1', '8690002');
      expect(saved?.stockQuantity, 1);
    });
  });
}
