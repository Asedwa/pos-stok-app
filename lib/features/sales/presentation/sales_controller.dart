import 'package:flutter_riverpod/legacy.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

export 'package:pos_stok_app/core/providers/app_providers.dart';

/// Immutable UI state for POS Sales Mode.
class SalesUiState {
  const SalesUiState({
    this.cart = const CartState(),
    this.isSubmitting = false,
    this.unknownBarcode,
    this.lastCompletedSale,
    this.errorMessage,
  });

  final CartState cart;
  final bool isSubmitting;
  final String? unknownBarcode;
  final SaleRecord? lastCompletedSale;
  final String? errorMessage;

  /// Most recently scanned product in the active cart, if any.
  Product? get lastScannedProduct => cart.lastScannedProduct;

  /// Returns a copy of this state with specified fields updated or cleared.
  SalesUiState copyWith({
    CartState? cart,
    bool? isSubmitting,
    String? unknownBarcode,
    bool clearUnknownBarcode = false,
    SaleRecord? lastCompletedSale,
    bool clearLastCompletedSale = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return SalesUiState(
      cart: cart ?? this.cart,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      unknownBarcode:
          clearUnknownBarcode ? null : (unknownBarcode ?? this.unknownBarcode),
      lastCompletedSale: clearLastCompletedSale
          ? null
          : (lastCompletedSale ?? this.lastCompletedSale),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages active cart scanning, quantity adjustments, change calculation, and
/// checkout persistence with automatic stock decrement.
class SalesController extends StateNotifier<SalesUiState> {
  SalesController({
    required this._productRepository,
    required this._saleRepository,
    required this._businessId,
    required this._devicePlatform,
  }) : super(const SalesUiState());

  final ProductRepository _productRepository;
  final SaleRepository _saleRepository;
  final String _businessId;
  final String _devicePlatform;

  /// Looks up [barcode] in inventory and adds it to the cart or flags it as unknown.
  Future<void> onBarcodeScanned(String barcode) async {
    if (state.isSubmitting) {
      return;
    }
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) {
      return;
    }

    try {
      final product =
          await _productRepository.getByBarcode(_businessId, trimmed);
      if (!mounted || state.isSubmitting) {
        return;
      }
      if (product == null) {
        state = state.copyWith(
          unknownBarcode: trimmed,
          clearErrorMessage: true,
        );
        return;
      }
      state = state.copyWith(
        cart: state.cart.addProduct(product),
        clearUnknownBarcode: true,
        clearLastCompletedSale: true,
        clearErrorMessage: true,
      );
    } on Object catch (error) {
      if (!mounted || state.isSubmitting) {
        return;
      }
      state = state.copyWith(
        errorMessage: 'Barkod sorgulanırken hata oluştu: $error',
      );
    }
  }

  /// Updates the quantity of the cart line matching [barcode], removing it when `qty <= 0`.
  void updateQuantity(String barcode, int qty) {
    if (state.isSubmitting) {
      return;
    }
    state = state.copyWith(
      cart: state.cart.updateQuantity(barcode, qty),
      clearErrorMessage: true,
    );
  }

  /// Updates the cash amount received from the customer for live change calculation.
  void setPaidAmount(double? amount) {
    if (state.isSubmitting) {
      return;
    }
    final sanitized =
        amount != null && (!amount.isFinite || amount < 0) ? null : amount;
    state = state.copyWith(
      cart: state.cart.setPaidAmount(sanitized),
      clearErrorMessage: true,
    );
  }

  /// Persists the active cart via [SaleRepository], decrements stock, and resets the cart.
  Future<bool> completeSale() async {
    if (state.isSubmitting) {
      return false;
    }
    if (state.cart.items.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Sepet boş. Satış tamamlamak için ürün okutun.',
      );
      return false;
    }
    final shortage = state.cart.shortageAmount;
    if (shortage > 0) {
      state = state.copyWith(
        errorMessage: 'Alınan tutar eksik: ${formatTry(shortage)} daha gerekli.',
      );
      return false;
    }

    state = state.copyWith(
      isSubmitting: true,
      clearUnknownBarcode: true,
      clearErrorMessage: true,
    );

    try {
      final sale = await _saleRepository.completeSale(
        businessId: _businessId,
        items: state.cart.items,
        paidAmount: state.cart.paidAmount,
        devicePlatform: _devicePlatform,
      );
      if (!mounted) {
        return true;
      }
      state = SalesUiState(
        cart: state.cart.clear(),
        isSubmitting: false,
        lastCompletedSale: sale,
      );
      return true;
    } on Object catch (error) {
      if (!mounted) {
        return false;
      }
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Satış tamamlanamadı: $error',
      );
      return false;
    }
  }

  /// Clears any active unknown-barcode notification banner.
  void dismissUnknownBarcode() {
    state = state.copyWith(clearUnknownBarcode: true);
  }

  /// Clears any active error message.
  void clearError() {
    state = state.copyWith(clearErrorMessage: true);
  }
}

/// Provides [SalesController] scoped to the active business and device platform.
final salesControllerProvider =
    StateNotifierProvider<SalesController, SalesUiState>((ref) {
  return SalesController(
    productRepository: ref.watch(productRepositoryProvider),
    saleRepository: ref.watch(saleRepositoryProvider),
    businessId: ref.watch(activeBusinessIdProvider),
    devicePlatform: ref.watch(devicePlatformProvider),
  );
});
