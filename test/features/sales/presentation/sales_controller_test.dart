import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_controller.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_screen.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

import '../../../fakes/fake_repositories.dart';

class _FailingSaleRepository implements SaleRepository {
  @override
  Future<SaleRecord> completeSale({
    required String businessId,
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
  }) async {
    throw StateError('Bağlantı hatası');
  }
}

class _DelayedLookupProductRepository extends FakeProductRepository {
  Completer<Product?>? nextLookupCompleter;

  @override
  Future<Product?> getByBarcode(String businessId, String barcode) {
    if (nextLookupCompleter != null) {
      final completer = nextLookupCompleter!;
      nextLookupCompleter = null;
      return completer.future;
    }
    return super.getByBarcode(businessId, barcode);
  }
}

class _DelayedCompleteSaleRepository implements SaleRepository {
  final Completer<SaleRecord> completer = Completer<SaleRecord>();

  @override
  Future<SaleRecord> completeSale({
    required String businessId,
    required List<CartItem> items,
    double? paidAmount,
    required String devicePlatform,
  }) {
    return completer.future;
  }
}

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
  late SalesController controller;

  setUp(() async {
    productRepo = FakeProductRepository();
    saleRepo = FakeSaleRepository(productRepo);

    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690001',
        name: 'Türk Kahvesi',
        salePrice: 45.50,
        stockQuantity: 12,
      ),
    );
    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690002',
        name: 'Maden Suyu',
        salePrice: 12.25,
        stockQuantity: 5,
      ),
    );

    controller = SalesController(
      productRepository: productRepo,
      saleRepository: saleRepo,
      businessId: 'biz-1',
      devicePlatform: 'windows',
    );
  });

  tearDown(() {
    controller.dispose();
    productRepo.dispose();
  });

  group('SalesController', () {
    test('scanning a known barcode adds it to cart and sets lastScannedProduct', () async {
      await controller.onBarcodeScanned('8690001');

      expect(controller.state.cart.items, hasLength(1));
      expect(controller.state.cart.items.single.barcode, '8690001');
      expect(controller.state.cart.items.single.quantity, 1);
      expect(controller.state.cart.totalAmount, 45.50);
      expect(controller.state.lastScannedProduct, isNotNull);
      expect(controller.state.lastScannedProduct!.name, 'Türk Kahvesi');
      expect(controller.state.lastScannedProduct!.salePrice, 45.50);
      expect(
        formatTry(controller.state.lastScannedProduct!.salePrice),
        '45,50 ₺',
      );
      expect(controller.state.unknownBarcode, isNull);
    });

    test('scanning same barcode twice increments quantity and recalculates total', () async {
      await controller.onBarcodeScanned('8690001');
      await controller.onBarcodeScanned('8690001');

      expect(controller.state.cart.items, hasLength(1));
      expect(controller.state.cart.items.single.quantity, 2);
      expect(controller.state.cart.totalAmount, 91.00);
    });

    test('scanning an unknown barcode sets unknownBarcode without throwing or clearing cart', () async {
      await controller.onBarcodeScanned('8690001');
      await controller.onBarcodeScanned('9999999');

      expect(controller.state.unknownBarcode, '9999999');
      expect(controller.state.cart.items, hasLength(1));
      expect(controller.state.cart.items.single.barcode, '8690001');
      expect(controller.state.errorMessage, isNull);

      controller.dismissUnknownBarcode();
      expect(controller.state.unknownBarcode, isNull);
    });

    test('updateQuantity updates item quantity, removes at 0, and setPaidAmount computes change', () async {
      await controller.onBarcodeScanned('8690001');
      await controller.onBarcodeScanned('8690002');

      controller.updateQuantity('8690002', 3);
      expect(controller.state.cart.totalAmount, 82.25);

      controller.setPaidAmount(100.0);
      expect(controller.state.cart.changeAmount, 17.75);

      controller.updateQuantity('8690002', 0);
      expect(controller.state.cart.items, hasLength(1));
      expect(controller.state.cart.totalAmount, 45.50);
      expect(controller.state.cart.changeAmount, 54.50);
    });

    test('completeSale persists sale, decrements stock in FakeProductRepository, and clears cart', () async {
      await controller.onBarcodeScanned('8690001');
      await controller.onBarcodeScanned('8690001');
      await controller.onBarcodeScanned('8690002');
      controller.setPaidAmount(120.0);

      final result = await controller.completeSale();

      expect(result, isTrue);
      expect(controller.state.isSubmitting, isFalse);
      expect(controller.state.cart.items, isEmpty);
      expect(controller.state.cart.paidAmount, isNull);
      expect(controller.state.lastScannedProduct, isNull);
      expect(controller.state.lastCompletedSale, isNotNull);
      expect(controller.state.lastCompletedSale!.totalAmount, 103.25);
      expect(controller.state.lastCompletedSale!.changeAmount, 16.75);

      final sales = saleRepo.salesFor('biz-1');
      expect(sales, hasLength(1));
      expect(sales.single.devicePlatform, 'windows');
      expect(sales.single.items, hasLength(2));

      final coffee = await productRepo.getByBarcode('biz-1', '8690001');
      final water = await productRepo.getByBarcode('biz-1', '8690002');
      expect(coffee?.stockQuantity, 10);
      expect(water?.stockQuantity, 4);
    });

    test('completeSale on empty cart returns false with error message', () async {
      final result = await controller.completeSale();

      expect(result, isFalse);
      expect(controller.state.errorMessage, isNotNull);
      expect(saleRepo.salesFor('biz-1'), isEmpty);
    });

    test('completeSale failure preserves cart and surfaces error message', () async {
      final failingController = SalesController(
        productRepository: productRepo,
        saleRepository: _FailingSaleRepository(),
        businessId: 'biz-1',
        devicePlatform: 'android',
      );
      addTearDown(failingController.dispose);

      await failingController.onBarcodeScanned('8690001');
      final result = await failingController.completeSale();

      expect(result, isFalse);
      expect(failingController.state.isSubmitting, isFalse);
      expect(failingController.state.cart.items, hasLength(1));
      expect(failingController.state.errorMessage, isNotNull);
    });

    test('ignores in-flight onBarcodeScanned result if completeSale starts before lookup finishes', () async {
      final delayedProductRepo = _DelayedLookupProductRepository();
      final delayedSaleRepo = _DelayedCompleteSaleRepository();
      addTearDown(delayedProductRepo.dispose);

      final coffee = makeProduct(
        barcode: '8690001',
        name: 'Türk Kahvesi',
        salePrice: 45.50,
      );
      final water = makeProduct(
        barcode: '8690002',
        name: 'Maden Suyu',
        salePrice: 12.25,
      );
      await delayedProductRepo.upsertProduct('biz-1', coffee);
      await delayedProductRepo.upsertProduct('biz-1', water);

      final raceController = SalesController(
        productRepository: delayedProductRepo,
        saleRepository: delayedSaleRepo,
        businessId: 'biz-1',
        devicePlatform: 'windows',
      );
      addTearDown(raceController.dispose);

      await raceController.onBarcodeScanned('8690001');
      expect(raceController.state.cart.items, hasLength(1));

      // Start an async barcode lookup that stays in flight while completeSale() starts.
      final lookupCompleter = Completer<Product?>();
      delayedProductRepo.nextLookupCompleter = lookupCompleter;
      final scanFuture = raceController.onBarcodeScanned('8690002');

      final saleFuture = raceController.completeSale();
      expect(raceController.state.isSubmitting, isTrue);

      // Lookup finishes while completeSale() is submitting -> must be ignored.
      lookupCompleter.complete(water);
      await scanFuture;
      expect(raceController.state.isSubmitting, isTrue);
      expect(raceController.state.cart.items, hasLength(1));
      expect(raceController.state.cart.items.single.barcode, '8690001');

      delayedSaleRepo.completer.complete(
        SaleRecord(
          id: 'sale-race',
          items: raceController.state.cart.items,
          totalAmount: 45.50,
          paidAmount: null,
          changeAmount: null,
          devicePlatform: 'windows',
          createdAt: DateTime(2026, 11, 28, 12, 5),
        ),
      );
      expect(await saleFuture, isTrue);
      expect(raceController.state.cart.items, isEmpty);
    });
  });

  group('SalesScreen narrow viewport', () {
    testWidgets('renders without overflow on tight 360x480 viewport with scanned item and unknown banner', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            productRepositoryProvider.overrideWithValue(productRepo),
            saleRepositoryProvider.overrideWithValue(saleRepo),
            activeBusinessIdProvider.overrideWithValue('biz-1'),
            devicePlatformProvider.overrideWithValue('android'),
          ],
          child: const MaterialApp(
            home: SalesScreen(),
          ),
        ),
      );

      final barcodeInput =
          find.widgetWithText(TextField, 'Barkod okutun veya yazın...');
      await tester.enterText(barcodeInput, '8690001');
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle'));
      await tester.pumpAndSettle();

      await tester.enterText(barcodeInput, '8699999999999');
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Türk Kahvesi'), findsWidgets);
      expect(find.text('Barkod bulunamadı: 8699999999999'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.widgetWithText(FilledButton, 'Satışı Tamamla'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.widgetWithText(FilledButton, 'Satışı Tamamla'), findsOneWidget);
    });

    testWidgets('unfocuses Alınan Tutar after Satışı Tamamla so next HID scan goes to HardwareBarcodeListener', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            productRepositoryProvider.overrideWithValue(productRepo),
            saleRepositoryProvider.overrideWithValue(saleRepo),
            activeBusinessIdProvider.overrideWithValue('biz-1'),
            devicePlatformProvider.overrideWithValue('windows'),
          ],
          child: const MaterialApp(
            home: SalesScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> simulateHidScan(String barcode) async {
        for (final rune in barcode.runes) {
          final char = String.fromCharCode(rune);
          final key = LogicalKeyboardKey(rune);
          await tester.sendKeyDownEvent(key, character: char);
          await tester.sendKeyUpEvent(key);
        }
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter, character: '\n');
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      }

      // First HID scan adds item to cart.
      await simulateHidScan('8690001');
      await tester.pumpAndSettle();
      expect(find.text('Türk Kahvesi'), findsNWidgets(2));

      // Focus Alınan Tutar, enter payment, and complete sale.
      final paidField = find.widgetWithText(TextField, 'Alınan Tutar');
      await tester.enterText(paidField, '100');
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNotNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Satışı Tamamla'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Satış tamamlandı'), findsOneWidget);
      final paidTextField = tester.widget<TextField>(paidField);
      expect(paidTextField.controller?.text, isEmpty);

      // Next HID scan must be captured by HardwareBarcodeListener, not typed into Alınan Tutar.
      await simulateHidScan('8690002');
      await tester.pumpAndSettle();

      expect(find.text('Maden Suyu'), findsNWidgets(2));
      expect(paidTextField.controller?.text, isEmpty);
    });

    test('completeSale refuses a short payment and keeps the cart', () async {
      await controller.onBarcodeScanned('8690001');
      controller.setPaidAmount(20);
      expect(await controller.completeSale(), isFalse);
      expect(controller.state.errorMessage, contains('25,50 ₺'));
      expect(controller.state.cart.items, hasLength(1));
      expect(saleRepo.salesFor('biz-1'), isEmpty);

      controller.setPaidAmount(45.50);
      expect(await controller.completeSale(), isTrue);
    });
  });
}
