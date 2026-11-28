import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/barcode/barcode_scanner_service.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/presentation/product_form_sheet.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';

/// Inventory management screen with full catalog, low-stock tracking tab,
/// search, hardware/camera barcode scanning, and product create/edit/restock modal.
class StockScreen extends ConsumerStatefulWidget {
  const StockScreen({
    super.key,
    this.initialBarcodeToCreate,
    this.onInitialBarcodeHandled,
  });

  /// Optional barcode forwarded from Sales Mode to immediately open the create form.
  final String? initialBarcodeToCreate;

  /// Callback invoked once [initialBarcodeToCreate] has been consumed.
  final VoidCallback? onInitialBarcodeHandled;

  @override
  ConsumerState<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends ConsumerState<StockScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isFormOpen = false;
  bool _isLookingUpBarcode = false;
  String? _lastScheduledInitialBarcode;

  @override
  void initState() {
    super.initState();
    _scheduleInitialBarcodeIfNeeded(widget.initialBarcodeToCreate);
  }

  @override
  void didUpdateWidget(covariant StockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialBarcodeToCreate != oldWidget.initialBarcodeToCreate) {
      if (widget.initialBarcodeToCreate == null) {
        _lastScheduledInitialBarcode = null;
      } else {
        _scheduleInitialBarcodeIfNeeded(widget.initialBarcodeToCreate);
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _scheduleInitialBarcodeIfNeeded(String? rawBarcode) {
    final trimmed = rawBarcode?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == _lastScheduledInitialBarcode) {
      return;
    }
    _lastScheduledInitialBarcode = trimmed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      widget.onInitialBarcodeHandled?.call();
      _openFormForBarcode(trimmed);
    });
  }

  Future<void> _openFormForBarcode(String rawBarcode) async {
    final code = rawBarcode.trim();
    if (code.isEmpty || _isFormOpen || _isLookingUpBarcode) {
      return;
    }

    _isLookingUpBarcode = true;
    try {
      Product? existing;
      final cachedProducts = ref.read(productsStreamProvider).asData?.value;
      if (cachedProducts != null) {
        for (final product in cachedProducts) {
          if (product.barcode == code) {
            existing = product;
            break;
          }
        }
      }

      if (existing == null) {
        final businessId = ref.read(activeBusinessIdProvider);
        if (businessId.isNotEmpty) {
          try {
            final repo = ref.read(productRepositoryProvider);
            existing = await repo.getByBarcode(businessId, code);
          } on Object catch (error) {
            if (!mounted) {
              return;
            }
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text('Barkod sorgulanırken hata oluştu: $error'),
                ),
              );
            return;
          }
        }
      }

      if (!mounted) {
        return;
      }
      _isLookingUpBarcode = false;
      if (existing != null) {
        await _openForm(initialProduct: existing);
      } else {
        await _openForm(initialBarcode: code);
      }
    } finally {
      _isLookingUpBarcode = false;
    }
  }

  Future<void> _openForm({
    Product? initialProduct,
    String? initialBarcode,
  }) async {
    if (_isFormOpen || !mounted) {
      return;
    }
    setState(() {
      _isFormOpen = true;
    });
    try {
      await ProductFormSheet.show(
        context,
        initialProduct: initialProduct,
        initialBarcode: initialBarcode,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isFormOpen = false;
        });
      } else {
        _isFormOpen = false;
      }
    }
  }

  List<Product> _filterProducts(List<Product> products) {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return products;
    }
    return products.where((product) {
      return product.name.toLowerCase().contains(query) ||
          product.barcode.toLowerCase().contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(productsStreamProvider);
    final lowStockProducts = ref.watch(lowStockProductsProvider);
    final lowStockCount = ref.watch(lowStockCountProvider);
    final isAndroid = ref.watch(devicePlatformProvider) == 'android';

    return HardwareBarcodeListener(
      enabled: !_isFormOpen,
      onBarcodeScanned: _openFormForBarcode,
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StockHeader(
                    onAddProduct: () => _openForm(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _searchController,
                    onChanged: (value) {
                      setState(() {
                        _searchQuery = value;
                      });
                    },
                    decoration: InputDecoration(
                      hintText: 'Ürün adı veya barkod ara...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchQuery.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Temizle',
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _searchQuery = '';
                                });
                              },
                            ),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  if (isAndroid) ...[
                    const SizedBox(height: 8),
                    CollapsibleCameraScanner(
                      onBarcodeScanned: _openFormForBarcode,
                    ),
                  ],
                  const SizedBox(height: 8),
                  TabBar(
                    tabs: [
                      const Tab(text: 'Tüm Ürünler'),
                      Tab(
                        child: _LowStockTabLabel(count: lowStockCount),
                      ),
                    ],
                  ),
                  Expanded(
                    child: productsAsync.when(
                      loading: () => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      error: (error, _) => Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'Ürünler yüklenemedi: $error',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      data: (allProducts) {
                        final filteredAll = _filterProducts(allProducts);
                        final filteredLow = _filterProducts(lowStockProducts);
                        final hasQuery = _searchQuery.trim().isNotEmpty;

                        return TabBarView(
                          children: [
                            _ProductListView(
                              products: filteredAll,
                              emptyMessage: hasQuery
                                  ? 'Arama sonucu bulunamadı.'
                                  : 'Henüz kayıtlı ürün yok. Yeni ürün ekleyin.',
                              onTapProduct: (p) => _openForm(initialProduct: p),
                            ),
                            _ProductListView(
                              products: filteredLow,
                              emptyMessage: hasQuery
                                  ? 'Arama sonucu bulunamadı.'
                                  : 'Kritik stok seviyesinde ürün yok.',
                              onTapProduct: (p) => _openForm(initialProduct: p),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StockHeader extends StatelessWidget {
  const _StockHeader({required this.onAddProduct});

  final VoidCallback onAddProduct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            'Stok Modu',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: onAddProduct,
          icon: const Icon(Icons.add),
          label: const Text('Yeni Ürün'),
        ),
      ],
    );
  }
}

class _LowStockTabLabel extends StatelessWidget {
  const _LowStockTabLabel({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Flexible(
          child: Text(
            'Azalan Stoklar',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (count > 0) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.error,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '$count',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onError,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ProductListView extends StatelessWidget {
  const _ProductListView({
    required this.products,
    required this.emptyMessage,
    required this.onTapProduct,
  });

  final List<Product> products;
  final String emptyMessage;
  final ValueChanged<Product> onTapProduct;

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            emptyMessage,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: products.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final product = products[index];
        return _ProductCard(
          product: product,
          onTap: () => onTapProduct(product),
        );
      },
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.onTap,
  });

  final Product product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOut = product.isOutOfStock;
    final isLow = !isOut && product.isLowStock;

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Barkod: ${product.barcode}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Satış: ${formatTry(product.salePrice)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Alış: ${formatTry(product.purchasePrice)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    if (product.note.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        product.note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _StockStatusBadge(
                stockQuantity: product.stockQuantity,
                isOutOfStock: isOut,
                isLowStock: isLow,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockStatusBadge extends StatelessWidget {
  const _StockStatusBadge({
    required this.stockQuantity,
    required this.isOutOfStock,
    required this.isLowStock,
  });

  final int stockQuantity;
  final bool isOutOfStock;
  final bool isLowStock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Color bgColor;
    final Color fgColor;
    final Color borderColor;
    final String statusText;

    if (isOutOfStock) {
      bgColor = Colors.red.shade50;
      fgColor = Colors.red.shade900;
      borderColor = Colors.red.shade300;
      statusText = 'Tükendi';
    } else if (isLowStock) {
      bgColor = Colors.amber.shade50;
      fgColor = Colors.amber.shade900;
      borderColor = Colors.amber.shade400;
      statusText = 'Kritik';
    } else {
      bgColor = theme.colorScheme.surfaceContainerHighest;
      fgColor = theme.colorScheme.onSurfaceVariant;
      borderColor = theme.colorScheme.outlineVariant;
      statusText = 'Stok';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$stockQuantity',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: fgColor,
            ),
          ),
          Text(
            statusText,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fgColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
