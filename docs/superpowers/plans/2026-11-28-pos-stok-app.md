# POS & Stok Takip Uygulaması Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native Windows and Android barcode scanning POS & inventory management application in Flutter with real-time, offline-first Google Cloud Firestore synchronization.

**Architecture:** Feature-first Flutter app using `flutter_riverpod` for state management and dependency injection. Core domain models, cart/change calculations, low-stock filtering, and USB/Bluetooth HID barcode buffer parsing live in pure Dart behind `ProductRepository` and `SaleRepository` abstractions, backed by `cloud_firestore` (with offline persistence and atomic `FieldValue.increment` stock decrements) and `firebase_auth`.

**Tech Stack:** Flutter 3.x (Dart 3.x), `flutter_riverpod`, `firebase_core`, `firebase_auth`, `cloud_firestore`, `mobile_scanner` (Android camera), `intl` (TR currency formatting), `flutter_test` (unit & widget tests with in-memory fake repositories).

**Spec:** `docs/superpowers/specs/2026-11-28-pos-stok-design.md`

## Global Constraints
- Native targets only: **Windows** and **Android** (no web target).
- Cloud backend: **Google Cloud Firestore** + **Firebase Auth** (single business account shared across devices).
- Offline-first: Firestore persistence must be enabled; sales must never block when offline.
- Atomic stock updates: sales must decrement stock with `FieldValue.increment(-qty)` inside a `WriteBatch`.
- Negative stock policy: sales are allowed even when `stockQuantity` drops to `<= 0`; low-stock tracking flags `<= 0` in red and `1..lowStockThreshold` in amber.
- Default `lowStockThreshold`: `5`.
- Currency formatting: Turkish Lira (`₺`), 2 decimal places (`125,50 ₺`).
- All UI labels and user-facing messages are in Turkish.

## Review Focus
1. **Duplicate/rapid hardware barcode scans (bounce or partial input):** USB HID scanners send characters < 50ms apart ending in `Enter`; stray slow typing or empty `Enter` must not fire a scan, and valid rapid bursts must emit the exact trimmed barcode string (pinned in Task 3).
2. **Floating-point rounding in cart totals and change calculation:** Prices like `19.99 * 3` or `paid = 100.00 - 99.90` must not produce `0.09999999999999432`; totals and change must round cleanly to 2 decimal places (pinned in Task 2).
3. **Concurrent / empty-cart sale submission:** Submitting an empty cart must throw a domain error and never write a sale; completing a sale must clear the cart and decrement each distinct barcode by its total cart quantity (pinned in Task 2 & Task 4).
4. **Negative or invalid product form inputs:** Empty barcode, empty product name, or negative purchase/sale price must be rejected before persistence; negative stock is allowed when decremented by sales, while manual form entry accepts `>= 0` (pinned in Task 1 & Task 6).
5. **Low-stock sorting and boundary conditions:** Products with `stockQuantity == lowStockThreshold` MUST be included in "Azalan Stoklar", sorted ascending by `stockQuantity` (negative first, then `0`, then positive), with tie-breaking by `name` (pinned in Task 1 & Task 6).

---

## File Structure

- `pubspec.yaml` — Flutter project manifest and dependencies.
- `lib/main.dart` — App bootstrap, Firebase init, Firestore offline persistence setup, `ProviderScope`.
- `lib/core/formatting/currency_formatter.dart` — `formatTry(double amount)` (`125,50 ₺`) and `roundMoney(double amount)`.
- `lib/core/barcode/hardware_barcode_buffer.dart` — Pure Dart HID scanner keystroke buffer & timing detector.
- `lib/core/barcode/barcode_scanner_service.dart` — Platform-aware widget/listener combining Windows HID listener, Android `mobile_scanner` camera panel, and manual entry.
- `lib/features/auth/domain/auth_repository.dart` — Abstract auth interface (`AuthUser`, `AuthRepository`).
- `lib/features/auth/data/firebase_auth_repository.dart` — Firebase Auth Email/Password implementation.
- `lib/features/auth/presentation/login_screen.dart` — Business login/registration screen.
- `lib/features/stock/domain/product.dart` — Immutable `Product` model, validation, and `isLowStock` / `isOutOfStock` helpers.
- `lib/features/stock/domain/product_repository.dart` — Abstract `ProductRepository` + `sortLowStockProducts`.
- `lib/features/stock/data/firestore_product_repository.dart` — Firestore implementation under `businesses/{businessId}/products/{barcode}`.
- `lib/features/stock/presentation/stock_providers.dart` — Riverpod stream/notifier providers for products, search, and low-stock filtering.
- `lib/features/stock/presentation/stock_screen.dart` — Stock Mode UI with "Tüm Ürünler" & "Azalan Stoklar" tabs + low-stock badge.
- `lib/features/stock/presentation/product_form_sheet.dart` — Add/Edit product form + quick restock (`+1`, `+5`, `+10`) controls.
- `lib/features/sales/domain/sale.dart` — `CartItem`, `SaleRecord`, and `CartState` with exact rounding & change math.
- `lib/features/sales/domain/sale_repository.dart` — Abstract `SaleRepository`.
- `lib/features/sales/data/firestore_sale_repository.dart` — Firestore `WriteBatch` recording `sales/{saleId}` and atomic `FieldValue.increment(-qty)` on each product.
- `lib/features/sales/presentation/sales_controller.dart` — Riverpod `StateNotifier` handling barcode scan lookup, cart mutations, paid amount, and checkout.
- `lib/features/sales/presentation/sales_screen.dart` — Sales Mode UI: scanned product highlight card (name + sale price), cart list, total/change panel, and "Satışı Tamamla".
- `lib/features/settings/presentation/settings_screen.dart` — Business account info, sync status indicator, default low-stock threshold, sign-out.
- `lib/app/app_shell.dart` — Responsive navigation (`NavigationRail` on Windows/wide screens, `NavigationBar` on Android/narrow screens) switching between Satış Modu, Stok Modu, Ayarlar.
- `test/fakes/fake_repositories.dart` — In-memory `FakeProductRepository`, `FakeSaleRepository`, `FakeAuthRepository` for fast unit & widget tests.

---

### Task 1: Project Scaffold, Formatting, and Stock Domain (`Product` + Low-Stock Sorting)

**Files:**
- Create: `pubspec.yaml` (via `flutter create --platforms=android,windows .`)
- Create: `lib/core/formatting/currency_formatter.dart`
- Create: `lib/features/stock/domain/product.dart`
- Create: `lib/features/stock/domain/product_repository.dart`
- Test: `test/features/stock/domain/product_test.dart`

**Interfaces:**
- Consumes: none
- Produces:
  - `double roundMoney(double amount)`
  - `String formatTry(double amount)`
  - `class Product` (`barcode`, `name`, `purchasePrice`, `salePrice`, `stockQuantity`, `lowStockThreshold = 5`, `note = ''`, `createdAt`, `updatedAt`; getters `bool get isLowStock`, `bool get isOutOfStock`; `String? validate()`; `Map<String, dynamic> toMap()`; `factory Product.fromMap(Map<String, dynamic> map)`)
  - `List<Product> filterAndSortLowStock(List<Product> products)`
  - `abstract class ProductRepository` (`Stream<List<Product>> watchProducts(String businessId)`, `Future<Product?> getByBarcode(String businessId, String barcode)`, `Future<void> upsertProduct(String businessId, Product product)`, `Future<void> adjustStock(String businessId, String barcode, int delta)`, `Future<void> deleteProduct(String businessId, String barcode)`)

- [ ] **Step 1: Initialize Flutter project for Android & Windows and add dependencies**

Run:
```bash
flutter create --platforms=android,windows --project-name pos_stok_app .
flutter pub add flutter_riverpod firebase_core firebase_auth cloud_firestore mobile_scanner intl
```
Expected: Project created with `android/` and `windows/` directories (no `web/`), `flutter pub get` succeeds.

- [ ] **Step 2: Write failing unit tests for currency formatting, `Product` validation, and low-stock filtering/sorting**

Create `test/features/stock/domain/product_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

void main() {
  test('roundMoney and formatTry handle floating point precision cleanly', () {
    expect(roundMoney(19.99 * 3), 59.97);
    expect(roundMoney(100.00 - 99.90), 0.10);
    expect(formatTry(125.5), '125,50 ₺');
  });

  test('Product.validate rejects empty barcode, empty name, or negative prices', () {
    final now = DateTime(2026, 11, 28);
    expect(
      Product(barcode: ' ', name: 'Su', purchasePrice: 5, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: '', purchasePrice: 5, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: 'Su', purchasePrice: -1, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: 'Su', purchasePrice: 5, salePrice: -0.5, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNotNull,
    );
    expect(
      Product(barcode: '869001', name: 'Su', purchasePrice: 5, salePrice: 10, stockQuantity: 10, createdAt: now, updatedAt: now).validate(),
      isNull,
    );
  });

  test('filterAndSortLowStock includes <= threshold and sorts ascending with negative first', () {
    final now = DateTime(2026, 11, 28);
    final items = [
      Product(barcode: '1', name: 'Çay', purchasePrice: 10, salePrice: 15, stockQuantity: 6, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '2', name: 'Ekmek', purchasePrice: 5, salePrice: 10, stockQuantity: 5, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '3', name: 'Süt', purchasePrice: 20, salePrice: 30, stockQuantity: -2, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '4', name: 'Ayran', purchasePrice: 8, salePrice: 12, stockQuantity: 0, lowStockThreshold: 5, createdAt: now, updatedAt: now),
      Product(barcode: '5', name: 'Bisküvi', purchasePrice: 10, salePrice: 15, stockQuantity: 0, lowStockThreshold: 5, createdAt: now, updatedAt: now),
    ];
    final low = filterAndSortLowStock(items);
    expect(low.map((p) => p.barcode).toList(), ['3', '4', '5', '2']);
    expect(low.first.isOutOfStock, isTrue);
    expect(low.last.isLowStock, isTrue);
    expect(low.last.isOutOfStock, isFalse);
  });
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `flutter test test/features/stock/domain/product_test.dart`
Expected: FAIL (files not found).

- [ ] **Step 4: Implement `currency_formatter.dart`, `product.dart`, and `product_repository.dart`**

Implement:
- `roundMoney(double amount)` using `(amount * 100).round() / 100.0` and `formatTry(double amount)` formatting with `,` decimal separator and ` ₺` suffix.
- `Product` immutable value object with `copyWith`, `toMap`/`fromMap`, `isLowStock` (`stockQuantity <= lowStockThreshold`), `isOutOfStock` (`stockQuantity <= 0`), and `validate()`.
- `ProductRepository` abstract class and `filterAndSortLowStock(List<Product> products)` filtering `p.isLowStock` and sorting by `stockQuantity` ascending then `name.toLowerCase()` ascending.

- [ ] **Step 5: Run tests and commit**

Run: `flutter test test/features/stock/domain/product_test.dart`
Expected: PASS.
```bash
git init && git add . && git commit -m "feat: initialize Flutter app with currency formatting and stock domain"
```

---

### Task 2: Sales Domain (`CartState`, `SaleRecord`, Change Math) & In-Memory Fakes

**Files:**
- Create: `lib/features/sales/domain/sale.dart`
- Create: `lib/features/sales/domain/sale_repository.dart`
- Create: `test/fakes/fake_repositories.dart`
- Test: `test/features/sales/domain/sale_test.dart`

**Interfaces:**
- Consumes: `Product` (Task 1), `roundMoney` (Task 1)
- Produces:
  - `class CartItem` (`barcode`, `name`, `unitPrice`, `quantity`, `double get lineTotal`)
  - `class SaleRecord` (`id`, `items`, `totalAmount`, `paidAmount`, `changeAmount`, `devicePlatform`, `createdAt`, `toMap()`)
  - `class CartState` (`items`, `lastScannedProduct`, `paidAmount`, `double get totalAmount`, `double? get changeAmount`, `CartState addProduct(Product product)`, `CartState updateQuantity(String barcode, int newQuantity)`, `CartState setPaidAmount(double? amount)`, `CartState clear()`)
  - `abstract class SaleRepository` (`Future<SaleRecord> completeSale({required String businessId, required List<CartItem> items, double? paidAmount, required String devicePlatform})`)
  - `FakeProductRepository`, `FakeSaleRepository`, `FakeAuthRepository` in `test/fakes/fake_repositories.dart`

- [ ] **Step 1: Write failing tests for `CartState` totals, change math, and `FakeSaleRepository` atomic stock decrement**

Create `test/features/sales/domain/sale_test.dart` asserting:
- Scanning same product twice increments `quantity` to `2` and updates `lastScannedProduct`.
- `totalAmount` for `19.99 * 3` equals `59.97`; `paidAmount = 100.00` gives `changeAmount = 40.03`; `paidAmount < totalAmount` gives negative change (shortfall).
- Updating quantity to `0` removes the item from cart.
- `completeSale` with empty `items` throws `ArgumentError`.
- `completeSale` decrements `FakeProductRepository` stock quantities accurately, including below `0` without throwing.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/sales/domain/sale_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `sale.dart`, `sale_repository.dart`, and `test/fakes/fake_repositories.dart`**

Implement `CartItem`, `SaleRecord`, `CartState` using `roundMoney` for `lineTotal`, `totalAmount`, and `changeAmount`, plus `SaleRepository` and the in-memory fakes.

- [ ] **Step 4: Run tests and commit**

Run: `flutter test test/features/sales/domain/sale_test.dart`
Expected: PASS.
```bash
git add lib/features/sales/domain test/fakes test/features/sales/domain
git commit -m "feat: add sales cart domain, change calculation, and fake repositories"
```

---

### Task 3: Hardware Barcode Buffer (Windows USB/Bluetooth HID Scanner Logic)

**Files:**
- Create: `lib/core/barcode/hardware_barcode_buffer.dart`
- Test: `test/core/barcode/hardware_barcode_buffer_test.dart`

**Interfaces:**
- Consumes: none
- Produces:
  - `class HardwareBarcodeBuffer` (`HardwareBarcodeBuffer({Duration maxInterKeyDelay = const Duration(milliseconds: 80), int minLength = 4})`, `String? handleKey({required String? character, required bool isEnter, required DateTime timestamp})`, `void reset()`)

- [ ] **Step 1: Write failing tests for rapid HID burst vs slow human typing**

Create `test/core/barcode/hardware_barcode_buffer_test.dart` testing:
- Rapid burst `"8690123456789"` (10ms apart) + `Enter` returns `"8690123456789"` and clears buffer.
- Slow typing (200ms apart) resets buffer on delay so `Enter` returns `null`.
- Empty `Enter` or burst shorter than `minLength` (`"12"`) returns `null`.
- Two consecutive rapid scans emit both barcodes independently.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/barcode/hardware_barcode_buffer_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `HardwareBarcodeBuffer` in `lib/core/barcode/hardware_barcode_buffer.dart`**

Track `_buffer` and `_lastKeyTime`; if `timestamp.difference(_lastKeyTime) > maxInterKeyDelay`, clear `_buffer` before appending; on `isEnter`, emit trimmed buffer if `length >= minLength`, then clear.

- [ ] **Step 4: Run tests and commit**

Run: `flutter test test/core/barcode/hardware_barcode_buffer_test.dart`
Expected: PASS.
```bash
git add lib/core/barcode/hardware_barcode_buffer.dart test/core/barcode/hardware_barcode_buffer_test.dart
git commit -m "feat: add hardware HID barcode keystroke buffer"
```

---

### Task 4: Firestore & Firebase Auth Repositories (Cloud Sync + Offline-First)

**Files:**
- Create: `lib/features/auth/domain/auth_repository.dart`
- Create: `lib/features/auth/data/firebase_auth_repository.dart`
- Create: `lib/features/stock/data/firestore_product_repository.dart`
- Create: `lib/features/sales/data/firestore_sale_repository.dart`
- Test: `test/features/sales/data/firestore_mapping_test.dart`

**Interfaces:**
- Consumes: `Product`, `ProductRepository` (Task 1), `CartItem`, `SaleRecord`, `SaleRepository` (Task 2)
- Produces:
  - `class AuthUser` (`uid`, `email`)
  - `abstract class AuthRepository` (`Stream<AuthUser?> authStateChanges()`, `Future<AuthUser> signIn(String email, String password)`, `Future<AuthUser> register(String email, String password)`, `Future<void> signOut()`)
  - `FirebaseAuthRepository`, `FirestoreProductRepository`, `FirestoreSaleRepository`

- [ ] **Step 1: Write failing tests for Firestore document serialization & batch payload mapping**

Create `test/features/sales/data/firestore_mapping_test.dart` testing `Product.toMap()`/`Product.fromMap()` round-trip (including `note` and `lowStockThreshold`) and `SaleRecord.toMap()` structure.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/sales/data/firestore_mapping_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement Auth and Firestore repositories**

- `FirestoreProductRepository`: reads/writes `businesses/$businessId/products/$barcode`, `adjustStock` uses `FieldValue.increment(delta)`.
- `FirestoreSaleRepository`: uses `firestore.batch()` to write `businesses/$businessId/sales/$saleId` and apply `FieldValue.increment(-item.quantity)` to each product doc in a single atomic batch.
- `FirebaseAuthRepository`: wraps `FirebaseAuth.instance`.

- [ ] **Step 4: Run tests and commit**

Run: `flutter test test/features/sales/data/firestore_mapping_test.dart`
Expected: PASS.
```bash
git add lib/features/auth lib/features/stock/data lib/features/sales/data test/features/sales/data
git commit -m "feat: implement Firebase Auth and Cloud Firestore repositories"
```

---

### Task 5: Sales Mode Controller & UI (Checkout, Cart, Change, Auto Stock Decrement)

**Files:**
- Create: `lib/core/barcode/barcode_scanner_service.dart`
- Create: `lib/features/sales/presentation/sales_controller.dart`
- Create: `lib/features/sales/presentation/sales_screen.dart`
- Test: `test/features/sales/presentation/sales_controller_test.dart`

**Interfaces:**
- Consumes: `ProductRepository`, `SaleRepository`, `CartState`, `HardwareBarcodeBuffer`, `formatTry`
- Produces:
  - `class SalesUiState` (`cart`, `isSubmitting`, `unknownBarcode`, `lastCompletedSale`, `errorMessage`)
  - `class SalesController extends StateNotifier<SalesUiState>` (`Future<void> onBarcodeScanned(String barcode)`, `void updateQuantity(String barcode, int qty)`, `void setPaidAmount(double? amount)`, `Future<bool> completeSale()`, `void dismissUnknownBarcode()`)
  - `SalesScreen` widget accepting `onAddUnknownBarcode(String barcode)` callback to jump to Stock Mode with pre-filled barcode.

- [ ] **Step 1: Write failing unit tests for `SalesController`**

Create `test/features/sales/presentation/sales_controller_test.dart` using `FakeProductRepository` and `FakeSaleRepository`:
- Scanning a known barcode adds it to cart and sets `lastScannedProduct` (exposing name + sale price).
- Scanning an unknown barcode sets `unknownBarcode` without throwing or clearing cart.
- `completeSale()` persists the sale, decrements product stock in `FakeProductRepository`, and clears the cart.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/sales/presentation/sales_controller_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `barcode_scanner_service.dart`, `sales_controller.dart`, and `sales_screen.dart`**

- `HardwareBarcodeListener` widget wrapping screens on Windows/desktop (using `HardwareKeyboard.instance` + `HardwareBarcodeBuffer`).
- On Android, collapsible `MobileScanner` camera viewfinder with 1.5s duplicate-scan cooldown per barcode.
- `SalesScreen`: prominent scanned-product banner (product name + formatted sale price), cart list with `+`/`-`/delete, total + paid amount input + live change display, and "Satışı Tamamla" button.

- [ ] **Step 4: Run tests and commit**

Run: `flutter test test/features/sales/presentation/sales_controller_test.dart`
Expected: PASS.
```bash
git add lib/core/barcode/barcode_scanner_service.dart lib/features/sales/presentation test/features/sales/presentation
git commit -m "feat: add Sales Mode controller, hardware/camera scanner widget, and POS UI"
```

---

### Task 6: Stock Mode UI, Low-Stock Tracking Tab, and Product Form

**Files:**
- Create: `lib/features/stock/presentation/stock_providers.dart`
- Create: `lib/features/stock/presentation/product_form_sheet.dart`
- Create: `lib/features/stock/presentation/stock_screen.dart`
- Test: `test/features/stock/presentation/stock_screen_test.dart`

**Interfaces:**
- Consumes: `Product`, `ProductRepository`, `filterAndSortLowStock`, `formatTry`, `HardwareBarcodeListener`
- Produces:
  - `productsStreamProvider`, `lowStockProductsProvider`, `lowStockCountProvider`
  - `StockScreen` widget (accepts optional `initialBarcodeToCreate` when jumped from Sales Mode)
  - `ProductFormSheet` widget (fields: Barkod, Ürün Adı, Alış Fiyatı, Satış Fiyatı, Stok Adedi, Kritik Stok Eşiği, Not + quick restock buttons for existing products)

- [ ] **Step 1: Write failing widget test for `StockScreen` and "Azalan Stoklar" tab**

Create `test/features/stock/presentation/stock_screen_test.dart` overriding `productRepositoryProvider` with `FakeProductRepository`:
- Renders both "Tüm Ürünler" and "Azalan Stoklar" tabs with exact low-stock badge count.
- Switching to "Azalan Stoklar" shows only low-stock products sorted by lowest stock first.
- Submitting `ProductFormSheet` with valid fields saves the product (including `note`, `purchasePrice`, `salePrice`, `stockQuantity`) to `FakeProductRepository`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/stock/presentation/stock_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `stock_providers.dart`, `product_form_sheet.dart`, and `stock_screen.dart`**

Implement live stream providers, search bar, barcode-scan-to-open-product behavior, red (`<= 0`) / amber (`1..threshold`) stock badges, and product create/edit/restock modal.

- [ ] **Step 4: Run tests and commit**

Run: `flutter test test/features/stock/presentation/stock_screen_test.dart`
Expected: PASS.
```bash
git add lib/features/stock/presentation test/features/stock/presentation
git commit -m "feat: add Stock Mode screen, low-stock tracking tab, and product form"
```

---

### Task 7: Auth Screen, Settings Screen, App Shell & Bootstrap (`main.dart`)

**Files:**
- Create: `lib/features/auth/presentation/login_screen.dart`
- Create: `lib/features/settings/presentation/settings_screen.dart`
- Create: `lib/app/app_shell.dart`
- Modify: `lib/main.dart`
- Test: `test/app/app_shell_test.dart`

**Interfaces:**
- Consumes: `AuthRepository`, `SalesScreen`, `StockScreen`, `lowStockCountProvider`
- Produces:
  - `LoginScreen`, `SettingsScreen`, `AppShell` (responsive `NavigationRail` >= 800px / `NavigationBar` < 800px, with low-stock badge on Stok tab)
  - Configured `main()` with `Firebase.initializeApp()`, `FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: true)`

- [ ] **Step 1: Write failing widget test for `AppShell` navigation and cross-mode jump**

Create `test/app/app_shell_test.dart` verifying:
- App opens on Satış Modu by default.
- Low-stock badge appears on the Stok Modu navigation destination.
- Switching between Satış, Stok, and Ayarlar renders each screen cleanly at both mobile (400px) and desktop (1280px) widths.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/app/app_shell_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `login_screen.dart`, `settings_screen.dart`, `app_shell.dart`, and `main.dart`**

Wire Firebase initialization gracefully (with clear setup prompt if `firebase_options.dart` has not been generated yet via `flutterfire configure`).

- [ ] **Step 4: Run full test suite and commit**

Run: `flutter test`
Expected: All tests PASS.
```bash
git add lib/features/auth/presentation lib/features/settings lib/app lib/main.dart test/app
git commit -m "feat: wire login, settings, responsive app shell, and offline-first Firebase bootstrap"
```
