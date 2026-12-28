import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_controller.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_screen.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

import '../../../fakes/fake_repositories.dart';

void main() {
  Product makeProduct({
    required String barcode,
    required String name,
    required double salePrice,
    int stockQuantity = 10,
  }) {
    final now = DateTime(2026, 11, 28, 12, 0);
    return Product(
      barcode: barcode,
      name: name,
      purchasePrice: salePrice * 0.7,
      salePrice: salePrice,
      stockQuantity: stockQuantity,
      createdAt: now,
      updatedAt: now,
    );
  }

  late FakeProductRepository productRepo;
  late FakeSaleRepository saleRepo;

  setUp(() async {
    productRepo = FakeProductRepository();
    saleRepo = FakeSaleRepository(productRepo);

    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690001',
        name: 'Filtre Kahve',
        salePrice: 60.0,
        stockQuantity: 8,
      ),
    );
  });

  tearDown(() {
    productRepo.dispose();
  });

  Widget buildTestApp({
    required String platform,
    void Function(String barcode)? onAddUnknownBarcode,
  }) {
    return ProviderScope(
      overrides: [
        productRepositoryProvider.overrideWithValue(productRepo),
        saleRepositoryProvider.overrideWithValue(saleRepo),
        activeBusinessIdProvider.overrideWithValue('biz-1'),
        devicePlatformProvider.overrideWithValue(platform),
      ],
      child: MaterialApp(
        home: SalesScreen(onAddUnknownBarcode: onAddUnknownBarcode),
      ),
    );
  }

  group('SalesScreen', () {
    testWidgets('scans known barcode, updates qty, computes change, and completes sale', (tester) async {
      await tester.pumpWidget(buildTestApp(platform: 'windows'));

      expect(find.text('Satış Modu'), findsOneWidget);
      expect(find.text('Kamerayla Barkod Tara'), findsNothing);

      final barcodeInput = find.widgetWithText(TextField, 'Barkod okutun veya yazın...');
      await tester.enterText(barcodeInput, '8690001');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // Prominent scanned-product banner shows product name and sale price.
      expect(find.text('Filtre Kahve'), findsNWidgets(2)); // banner + cart item
      expect(find.text('60,00 ₺'), findsNWidgets(3)); // banner + line total + total

      // Increment quantity with '+' icon button.
      await tester.tap(find.byTooltip('Artır'));
      await tester.pump();
      expect(find.text('120,00 ₺'), findsNWidgets(2)); // line total + total

      // Enter paid amount with Turkish comma decimal separator.
      final paidInput = find.widgetWithText(TextField, 'Alınan Tutar');
      await tester.enterText(paidInput, '150,50');
      await tester.pump();

      expect(find.text('Para Üstü'), findsOneWidget);
      expect(find.text('30,50 ₺'), findsOneWidget);

      // Complete sale.
      await tester.tap(find.widgetWithText(FilledButton, 'Satışı Tamamla'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Satış tamamlandı'), findsOneWidget);
      expect(saleRepo.salesFor('biz-1'), hasLength(1));
      final updated = await productRepo.getByBarcode('biz-1', '8690001');
      expect(updated?.stockQuantity, 6);
    });

    testWidgets('shows unknown barcode prompt and forwards to Stock Mode callback', (tester) async {
      String? jumpedBarcode;
      await tester.pumpWidget(
        buildTestApp(
          platform: 'android',
          onAddUnknownBarcode: (code) => jumpedBarcode = code,
        ),
      );

      // Android shows collapsible camera scanner toggle.
      expect(find.text('Kamerayla Barkod Tara'), findsOneWidget);

      final barcodeInput = find.widgetWithText(TextField, 'Barkod okutun veya yazın...');
      await tester.enterText(barcodeInput, '8699999');
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle'));
      await tester.pumpAndSettle();

      expect(find.text('Barkod bulunamadı: 8699999'), findsOneWidget);
      expect(find.text('Stok Modunda Ekle'), findsOneWidget);

      await tester.tap(find.text('Stok Modunda Ekle'));
      await tester.pump();

      expect(jumpedBarcode, '8699999');
      expect(find.text('Barkod bulunamadı: 8699999'), findsNothing);
    });

    testWidgets('short payment shows the missing amount and blocks the sale',
        (tester) async {
      await tester.pumpWidget(buildTestApp(platform: 'windows'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Barkod okutun veya yazın...'),
        '8690001',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Alınan Tutar'),
        '50',
      );
      await tester.pump();

      expect(find.text('Eksik Tutar'), findsOneWidget);
      expect(find.text('10,00 ₺'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Satışı Tamamla'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('warns about selling more than the stock but allows it',
        (tester) async {
      await tester.pumpWidget(buildTestApp(platform: 'windows'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Barkod okutun veya yazın...'),
        '8690001',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.byTooltip('Artır'));
        await tester.pump();
      }
      expect(find.textContaining('Stokta 8 adet'), findsNothing);
      await tester.tap(find.byTooltip('Artır'));
      await tester.pump();
      expect(find.text('Stokta 8 adet görünüyor'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Satışı Tamamla'));
      await tester.pumpAndSettle();
      expect(saleRepo.salesFor('biz-1'), hasLength(1));
    });
  });
}
