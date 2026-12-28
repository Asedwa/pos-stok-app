import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pos_stok_app/core/barcode/barcode_scanner_service.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_controller.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';

/// POS Sales Mode screen supporting hardware/camera/manual barcode entry,
/// live cart management, change calculation, and checkout with stock decrement.
class SalesScreen extends ConsumerStatefulWidget {
  const SalesScreen({
    super.key,
    this.onAddUnknownBarcode,
  });

  /// Invoked when the user chooses to register an unknown barcode in Stock Mode.
  final void Function(String barcode)? onAddUnknownBarcode;

  @override
  ConsumerState<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends ConsumerState<SalesScreen> {
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _paidController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final paidAmount = ref.read(salesControllerProvider).cart.paidAmount;
    if (paidAmount != null) {
      _paidController.text = _formatEditableAmount(paidAmount);
    }
  }

  static String _formatEditableAmount(double amount) {
    final rounded = roundMoney(amount);
    if ((rounded - rounded.truncateToDouble()).abs() < 1e-9) {
      return rounded.toInt().toString();
    }
    return rounded.toStringAsFixed(2).replaceAll('.', ',');
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _paidController.dispose();
    super.dispose();
  }

  Future<void> _submitManualBarcode() async {
    final code = _barcodeController.text.trim();
    if (code.isEmpty) {
      return;
    }
    _barcodeController.clear();
    await ref.read(salesControllerProvider.notifier).onBarcodeScanned(code);
  }

  void _onPaidAmountChanged(String raw) {
    final normalized = raw.trim().replaceAll(',', '.');
    if (normalized.isEmpty) {
      ref.read(salesControllerProvider.notifier).setPaidAmount(null);
      return;
    }
    final parsed = double.tryParse(normalized);
    ref.read(salesControllerProvider.notifier).setPaidAmount(parsed);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SalesUiState>(salesControllerProvider, (previous, next) {
      if (previous?.lastCompletedSale != next.lastCompletedSale &&
          next.lastCompletedSale != null) {
        if (_paidController.text.isNotEmpty) {
          _paidController.clear();
        }
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });

    final state = ref.watch(salesControllerProvider);
    final controller = ref.read(salesControllerProvider.notifier);
    final isAndroid = ref.watch(devicePlatformProvider) == 'android';
    final stockByBarcode = {
      for (final product
          in ref.watch(productsStreamProvider).asData?.value ??
              const <Product>[])
        product.barcode: product.stockQuantity,
    };

    return HardwareBarcodeListener(
      onBarcodeScanned: controller.onBarcodeScanned,
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 840;
              final scannerAndBanners = _ScannerAndBannersSection(
                barcodeController: _barcodeController,
                isAndroid: isAndroid,
                state: state,
                onSubmitManualBarcode: _submitManualBarcode,
                onBarcodeScanned: controller.onBarcodeScanned,
                onAddUnknownBarcode: widget.onAddUnknownBarcode,
                onDismissUnknownBarcode: controller.dismissUnknownBarcode,
                onClearError: controller.clearError,
              );

              final cartList = _CartListSection(
                items: state.cart.items,
                stockByBarcode: stockByBarcode,
                isSubmitting: state.isSubmitting,
                onUpdateQuantity: controller.updateQuantity,
              );

              final summaryPanel = _CheckoutSummaryCard(
                cart: state.cart,
                isSubmitting: state.isSubmitting,
                paidController: _paidController,
                onPaidAmountChanged: _onPaidAmountChanged,
                onCompleteSale: controller.completeSale,
              );

              if (isWide) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            scannerAndBanners,
                            const SizedBox(height: 12),
                            Expanded(child: cartList),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 340,
                        child: SingleChildScrollView(child: summaryPanel),
                      ),
                    ],
                  ),
                );
              }

              return Padding(
                padding: const EdgeInsets.all(12),
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: scannerAndBanners),
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    if (state.cart.items.isEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: _EmptyCartState(),
                        ),
                      )
                    else
                      SliverList.separated(
                        itemCount: state.cart.items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          return _CartItemCard(
                            item: state.cart.items[index],
                            stockQuantity: stockByBarcode[
                                state.cart.items[index].barcode],
                            isSubmitting: state.isSubmitting,
                            onUpdateQuantity: controller.updateQuantity,
                          );
                        },
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: summaryPanel,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ScannerAndBannersSection extends StatelessWidget {
  const _ScannerAndBannersSection({
    required this.barcodeController,
    required this.isAndroid,
    required this.state,
    required this.onSubmitManualBarcode,
    required this.onBarcodeScanned,
    required this.onAddUnknownBarcode,
    required this.onDismissUnknownBarcode,
    required this.onClearError,
  });

  final TextEditingController barcodeController;
  final bool isAndroid;
  final SalesUiState state;
  final VoidCallback onSubmitManualBarcode;
  final ValueChanged<String> onBarcodeScanned;
  final void Function(String barcode)? onAddUnknownBarcode;
  final VoidCallback onDismissUnknownBarcode;
  final VoidCallback onClearError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Satış Modu',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: barcodeController,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => onSubmitManualBarcode(),
                decoration: const InputDecoration(
                  hintText: 'Barkod okutun veya yazın...',
                  prefixIcon: Icon(Icons.qr_code_2),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: onSubmitManualBarcode,
              icon: const Icon(Icons.add),
              label: const Text('Ekle'),
            ),
          ],
        ),
        if (isAndroid) ...[
          const SizedBox(height: 8),
          CollapsibleCameraScanner(onBarcodeScanned: onBarcodeScanned),
        ],
        if (state.lastScannedProduct != null) ...[
          const SizedBox(height: 10),
          _LastScannedProductBanner(product: state.lastScannedProduct!),
        ],
        if (state.unknownBarcode != null) ...[
          const SizedBox(height: 10),
          _UnknownBarcodeBanner(
            barcode: state.unknownBarcode!,
            onAddInStockMode: onAddUnknownBarcode == null
                ? null
                : () {
                    final code = state.unknownBarcode!;
                    onDismissUnknownBarcode();
                    onAddUnknownBarcode!(code);
                  },
            onDismiss: onDismissUnknownBarcode,
          ),
        ],
        if (state.lastCompletedSale != null) ...[
          const SizedBox(height: 10),
          _CompletedSaleBanner(sale: state.lastCompletedSale!),
        ],
        if (state.errorMessage != null) ...[
          const SizedBox(height: 10),
          Material(
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.errorMessage!,
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Kapat',
                    onPressed: onClearError,
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _LastScannedProductBanner extends StatelessWidget {
  const _LastScannedProductBanner({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.primaryContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.check_circle_outline,
              color: theme.colorScheme.onPrimaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                  Text(
                    'Stok: ${product.stockQuantity}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  formatTry(product.salePrice),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnknownBarcodeBanner extends StatelessWidget {
  const _UnknownBarcodeBanner({
    required this.barcode,
    required this.onAddInStockMode,
    required this.onDismiss,
  });

  final String barcode;
  final VoidCallback? onAddInStockMode;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.tertiaryContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: theme.colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Barkod bulunamadı: $barcode',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onAddInStockMode != null)
                  FilledButton.tonal(
                    onPressed: onAddInStockMode,
                    child: const Text('Stok Modunda Ekle'),
                  ),
                IconButton(
                  onPressed: onDismiss,
                  tooltip: 'Kapat',
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CompletedSaleBanner extends StatelessWidget {
  const _CompletedSaleBanner({required this.sale});

  final SaleRecord sale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changeText = sale.changeAmount == null
        ? ''
        : ' • Para Üstü: ${formatTry(sale.changeAmount!)}';
    return Card(
      color: theme.colorScheme.secondaryContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              Icons.receipt_long,
              color: theme.colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Satış tamamlandı (${formatTry(sale.totalAmount)}$changeText)',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CartListSection extends StatelessWidget {
  const _CartListSection({
    required this.items,
    required this.stockByBarcode,
    required this.isSubmitting,
    required this.onUpdateQuantity,
  });

  final List<CartItem> items;
  final Map<String, int> stockByBarcode;
  final bool isSubmitting;
  final void Function(String barcode, int qty) onUpdateQuantity;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const Center(child: _EmptyCartState());
    }

    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        return _CartItemCard(
          item: items[index],
          stockQuantity: stockByBarcode[items[index].barcode],
          isSubmitting: isSubmitting,
          onUpdateQuantity: onUpdateQuantity,
        );
      },
    );
  }
}

class _EmptyCartState extends StatelessWidget {
  const _EmptyCartState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.shopping_cart_outlined,
          size: 48,
          color: theme.colorScheme.outline,
        ),
        const SizedBox(height: 8),
        Text(
          'Sepet boş. Barkod okutarak ürün ekleyin.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _CartItemCard extends StatelessWidget {
  const _CartItemCard({
    required this.item,
    required this.stockQuantity,
    required this.isSubmitting,
    required this.onUpdateQuantity,
  });

  final CartItem item;

  /// Recorded stock, or `null` when unknown.
  final int? stockQuantity;
  final bool isSubmitting;
  final void Function(String barcode, int qty) onUpdateQuantity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stock = stockQuantity;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatTry(item.unitPrice)} × ${item.quantity}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (stock != null && item.quantity > stock)
                    Text(
                      stock > 0
                          ? 'Stokta $stock adet görünüyor'
                          : 'Stokta görünmüyor',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Azalt',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.remove, size: 20),
              onPressed: isSubmitting
                  ? null
                  : () => onUpdateQuantity(item.barcode, item.quantity - 1),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${item.quantity}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Artır',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.add, size: 20),
              onPressed: isSubmitting
                  ? null
                  : () => onUpdateQuantity(item.barcode, item.quantity + 1),
            ),
            const SizedBox(width: 4),
            Text(
              formatTry(item.lineTotal),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            IconButton(
              tooltip: 'Ürünü Sil',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed:
                  isSubmitting ? null : () => onUpdateQuantity(item.barcode, 0),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckoutSummaryCard extends StatelessWidget {
  const _CheckoutSummaryCard({
    required this.cart,
    required this.isSubmitting,
    required this.paidController,
    required this.onPaidAmountChanged,
    required this.onCompleteSale,
  });

  final CartState cart;
  final bool isSubmitting;
  final TextEditingController paidController;
  final ValueChanged<String> onPaidAmountChanged;
  final Future<bool> Function() onCompleteSale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final change = cart.changeAmount;
    final shortage = cart.shortageAmount;
    final hasShortage = shortage > 0;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Toplam Tutar',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      formatTry(cart.totalAmount),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: paidController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              onChanged: onPaidAmountChanged,
              decoration: const InputDecoration(
                labelText: 'Alınan Tutar',
                hintText: '0,00',
                suffixText: '₺',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (change != null) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      hasShortage ? 'Eksik Tutar' : 'Para Üstü',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        formatTry(hasShortage ? shortage : change),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: hasShortage
                              ? theme.colorScheme.error
                              : theme.colorScheme.secondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed:
                  cart.items.isEmpty || isSubmitting || hasShortage
                      ? null
                      : onCompleteSale,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: isSubmitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Satışı Tamamla'),
            ),
          ],
        ),
      ),
    );
  }
}
