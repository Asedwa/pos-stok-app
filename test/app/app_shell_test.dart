import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/app/app_shell.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/auth/presentation/login_screen.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_screen.dart';
import 'package:pos_stok_app/features/settings/presentation/settings_screen.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/presentation/product_form_sheet.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_screen.dart';
import 'package:pos_stok_app/main.dart';

import '../fakes/fake_repositories.dart';

void main() {
  Product makeProduct({
    required String barcode,
    required String name,
    double salePrice = 50.0,
    int stockQuantity = 10,
    int lowStockThreshold = 5,
  }) {
    final now = DateTime(2026, 11, 28, 12, 0);
    return Product(
      barcode: barcode,
      name: name,
      purchasePrice: salePrice * 0.6,
      salePrice: salePrice,
      stockQuantity: stockQuantity,
      lowStockThreshold: lowStockThreshold,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> simulateHardwareScan(WidgetTester tester, String barcode) async {
    for (final rune in barcode.runes) {
      final char = String.fromCharCode(rune);
      final key = LogicalKeyboardKey(0x00000000 + rune);
      await tester.sendKeyDownEvent(key, character: char);
      await tester.sendKeyUpEvent(key);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter, character: '\n');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  }

  late FakeAuthRepository authRepo;
  late FakeProductRepository productRepo;
  late FakeSaleRepository saleRepo;

  const testUser = AuthUser(uid: 'biz-1', email: 'kasa@ornek.com');

  setUp(() async {
    authRepo = FakeAuthRepository(initialUser: testUser);
    productRepo = FakeProductRepository();
    saleRepo = FakeSaleRepository(productRepo);

    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690001',
        name: 'Filtre Kahve',
        salePrice: 60.0,
        stockQuantity: 12,
        lowStockThreshold: 5,
      ),
    );
    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690002',
        name: 'Süt 1L',
        salePrice: 35.0,
        stockQuantity: 2,
        lowStockThreshold: 5,
      ),
    );
    await productRepo.upsertProduct(
      'biz-1',
      makeProduct(
        barcode: '8690003',
        name: 'Şeker 1kg',
        salePrice: 40.0,
        stockQuantity: 0,
        lowStockThreshold: 5,
      ),
    );
  });

  tearDown(() {
    authRepo.dispose();
    productRepo.dispose();
  });

  Widget buildShell({
    String platform = 'windows',
    AuthUser? user = testUser,
  }) {
    return ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(authRepo),
        productRepositoryProvider.overrideWithValue(productRepo),
        saleRepositoryProvider.overrideWithValue(saleRepo),
        activeBusinessIdProvider.overrideWithValue('biz-1'),
        devicePlatformProvider.overrideWithValue(platform),
      ],
      child: MaterialApp(
        home: AppShell(currentUser: user),
      ),
    );
  }

  testWidgets('AppShell warns when data was recovered from the backup',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('pos_shell_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/data.json')..writeAsStringSync('{bozuk');
    File('${file.path}.bak').writeAsStringSync('{"products":[],"sales":[]}');
    final engine = LocalStorageEngine(storageFile: file);
    await tester.runAsync(engine.load);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageEngineProvider.overrideWithValue(engine),
          productRepositoryProvider.overrideWithValue(productRepo),
          saleRepositoryProvider.overrideWithValue(saleRepo),
          activeBusinessIdProvider.overrideWithValue('biz-1'),
          githubUpdateRepoProvider.overrideWith((ref) => ''),
        ],
        child: const MaterialApp(home: AppShell(currentUser: testUser)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Veriler yedekten açıldı'), findsOneWidget);
    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();
    expect(find.text('Veriler yedekten açıldı'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  group('AppShell', () {
    testWidgets('opens on Satış Modu by default and renders NavigationRail on 1280px desktop', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell(platform: 'windows'));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(SalesScreen), findsOneWidget);
      expect(find.byType(StockScreen), findsNothing);
      expect(find.byType(SettingsScreen), findsNothing);

      expect(find.text('Satış'), findsOneWidget);
      expect(find.text('Stok'), findsOneWidget);
      expect(find.text('Ayarlar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders NavigationBar on 400px mobile and switches cleanly between all 3 tabs', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell(platform: 'android'));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(SalesScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Switch to Stok tab.
      await tester.tap(find.text('Stok'));
      await tester.pumpAndSettle();
      expect(find.byType(StockScreen), findsOneWidget);
      expect(find.byType(SalesScreen), findsNothing);
      expect(tester.takeException(), isNull);

      // Switch to Ayarlar tab.
      await tester.tap(find.text('Ayarlar'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(StockScreen), findsNothing);
      expect(tester.takeException(), isNull);

      // Switch back to Satış tab.
      await tester.tap(find.text('Satış'));
      await tester.pumpAndSettle();
      expect(find.byType(SalesScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('switches tabs cleanly at 1280px desktop width with zero overflow', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell(platform: 'windows'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Stok'));
      await tester.pumpAndSettle();
      expect(find.byType(StockScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Ayarlar'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('displays low-stock badge count on Stok destination and updates when stock changes', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell());
      await tester.pumpAndSettle();

      // 2 low-stock items (Süt 1L qty 2, Şeker 1kg qty 0).
      final badgeFinder = find.byType(Badge);
      expect(badgeFinder, findsOneWidget);
      final initialBadge = tester.widget<Badge>(badgeFinder);
      expect(initialBadge.isLabelVisible, isTrue);
      expect(find.descendant(of: badgeFinder, matching: find.text('2')), findsOneWidget);

      // Restock both items above threshold -> badge hides.
      await productRepo.adjustStock('biz-1', '8690002', 10);
      await productRepo.adjustStock('biz-1', '8690003', 10);
      await tester.pumpAndSettle();

      final updatedBadge = tester.widget<Badge>(badgeFinder);
      expect(updatedBadge.isLabelVisible, isFalse);
    });

    testWidgets('jumps from unknown barcode on SalesScreen to StockScreen with create form pre-filled', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell());
      await tester.pumpAndSettle();

      final barcodeInput = find.widgetWithText(TextField, 'Barkod okutun veya yazın...');
      await tester.enterText(barcodeInput, '8697777');
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle'));
      await tester.pumpAndSettle();

      expect(find.text('Stok Modunda Ekle'), findsOneWidget);
      await tester.tap(find.text('Stok Modunda Ekle'));
      await tester.pumpAndSettle();

      expect(find.byType(StockScreen), findsOneWidget);
      expect(find.byType(ProductFormSheet), findsOneWidget);
      final barcodeField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Barkod'),
      );
      expect(barcodeField.controller?.text, '8697777');

      // Closing the form and switching away then back should not re-open it.
      await tester.tap(find.widgetWithText(TextButton, 'İptal'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductFormSheet), findsNothing);

      await tester.tap(find.text('Satış'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stok'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductFormSheet), findsNothing);
    });

    testWidgets('only active tab HardwareBarcodeListener receives HID scan', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell());
      await tester.pumpAndSettle();

      // On Satış tab: HID scan adds to cart, does NOT open StockScreen form.
      await simulateHardwareScan(tester, '8690001');
      await tester.pumpAndSettle();
      expect(find.text('Filtre Kahve'), findsNWidgets(2));
      expect(find.byType(ProductFormSheet), findsNothing);

      // Switch to Ayarlar tab: HID scan does NOT add to cart or open Stock form.
      await tester.tap(find.text('Ayarlar'));
      await tester.pumpAndSettle();
      await simulateHardwareScan(tester, '8690002');
      await tester.pumpAndSettle();
      expect(find.byType(ProductFormSheet), findsNothing);

      await tester.tap(find.text('Satış'));
      await tester.pumpAndSettle();
      expect(find.text('Süt 1L'), findsNothing);
    });

    testWidgets('preserves Alınan Tutar text in SalesScreen across tab switches', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell());
      await tester.pumpAndSettle();

      await simulateHardwareScan(tester, '8690001');
      await tester.pumpAndSettle();

      final paidField = find.widgetWithText(TextField, 'Alınan Tutar');
      await tester.enterText(paidField, '125,50');
      await tester.pump();

      // Switch to Stok and back to Satış (SalesScreen is unmounted and remounted).
      await tester.tap(find.text('Stok'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Satış'));
      await tester.pumpAndSettle();

      final restoredPaidField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Alınan Tutar'),
      );
      expect(restoredPaidField.controller?.text, '125,50');
      expect(find.text('65,50 ₺'), findsOneWidget);
    });
  });

  group('SettingsScreen', () {
    testWidgets('displays business info, platform, sync badge, updates threshold, and signs out', (tester) async {
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            productRepositoryProvider.overrideWithValue(productRepo),
            saleRepositoryProvider.overrideWithValue(saleRepo),
            activeBusinessIdProvider.overrideWithValue('biz-1'),
            devicePlatformProvider.overrideWithValue('windows'),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(
                home: SettingsScreen(currentUser: testUser),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('kasa@ornek.com'), findsOneWidget);
      expect(find.text('biz-1'), findsOneWidget);
      expect(find.text('Windows'), findsOneWidget);
      expect(find.textContaining('Çevrimdışı Öncelikli'), findsOneWidget);

      // Update default low-stock threshold from 5 to 9.
      final thresholdField = find.widgetWithText(TextFormField, 'Varsayılan Kritik Stok Eşiği');
      await tester.enterText(thresholdField, '9');
      await tester.tap(find.widgetWithText(FilledButton, 'Güncelle'));
      await tester.pumpAndSettle();

      expect(container.read(defaultLowStockThresholdProvider), 9);

      // Sign out.
      final signOutButton = find.widgetWithText(OutlinedButton, 'Çıkış Yap');
      await tester.ensureVisible(signOutButton);
      await tester.tap(signOutButton);
      await tester.pumpAndSettle();
      expect(authRepo.currentUser, isNull);
    });
  });

  group('LoginScreen and PosStokApp auth routing', () {
    testWidgets('LoginScreen validates inputs, toggles register mode, and surfaces auth errors', (tester) async {
      authRepo = FakeAuthRepository(initialUser: null);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            productRepositoryProvider.overrideWithValue(productRepo),
            saleRepositoryProvider.overrideWithValue(saleRepo),
            devicePlatformProvider.overrideWithValue('windows'),
          ],
          child: const PosStokApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);

      // Submit empty form -> inline validation errors.
      await tester.tap(find.widgetWithText(FilledButton, 'Giriş Yap'));
      await tester.pump();
      expect(find.text('E-posta adresi girin.'), findsOneWidget);
      expect(find.text('Şifre girin.'), findsOneWidget);

      // Toggle to register mode.
      await tester.tap(find.text('Hesabınız yok mu? Hesap Oluştur'));
      await tester.pump();
      expect(find.widgetWithText(FilledButton, 'Hesap Oluştur'), findsOneWidget);

      // Inject error and attempt submit.
      authRepo.errorToThrow = Exception('E-posta zaten kullanımda');
      await tester.enterText(find.widgetWithText(TextFormField, 'E-posta'), 'yeni@ornek.com');
      await tester.enterText(find.widgetWithText(TextFormField, 'Şifre'), '123456');
      await tester.tap(find.widgetWithText(FilledButton, 'Hesap Oluştur'));
      await tester.pumpAndSettle();
      expect(find.textContaining('E-posta zaten kullanımda'), findsOneWidget);

      // Clear error and register successfully -> routes to AppShell.
      authRepo.errorToThrow = null;
      await tester.tap(find.widgetWithText(FilledButton, 'Hesap Oluştur'));
      await tester.pumpAndSettle();

      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);

      // Sign out from Ayarlar -> routes back to LoginScreen.
      await tester.tap(find.text('Ayarlar'));
      await tester.pumpAndSettle();
      expect(find.text('yeni@ornek.com'), findsOneWidget);

      final signOutButton = find.widgetWithText(OutlinedButton, 'Çıkış Yap');
      await tester.ensureVisible(signOutButton);
      await tester.tap(signOutButton);
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });
}
