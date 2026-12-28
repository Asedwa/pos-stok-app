import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/barcode/barcode_scanner_service.dart';
import 'package:pos_stok_app/core/formatting/currency_formatter.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';

/// Modal dialog form for creating, editing, and quick-restocking a [Product].
class ProductFormSheet extends ConsumerStatefulWidget {
  const ProductFormSheet({
    super.key,
    this.initialProduct,
    this.initialBarcode,
    this.onSaved,
  });

  /// Existing product when editing; `null` when creating a new product.
  final Product? initialProduct;

  /// Optional pre-filled barcode when creating a new product from a scan.
  final String? initialBarcode;

  /// Optional callback invoked after a product is successfully saved.
  final VoidCallback? onSaved;

  /// Opens [ProductFormSheet] inside a responsive modal [Dialog].
  static Future<bool?> show(
    BuildContext context, {
    Product? initialProduct,
    String? initialBarcode,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (_) => ProductFormSheet(
        initialProduct: initialProduct,
        initialBarcode: initialBarcode,
      ),
    );
  }

  @override
  ConsumerState<ProductFormSheet> createState() => _ProductFormSheetState();
}

class _ProductFormSheetState extends ConsumerState<ProductFormSheet> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _barcodeController;
  late final TextEditingController _nameController;
  late final TextEditingController _purchasePriceController;
  late final TextEditingController _salePriceController;
  late final TextEditingController _stockController;
  late final TextEditingController _thresholdController;
  late final TextEditingController _noteController;

  late int _baselineStock;
  bool _isSaving = false;
  bool _isRestocking = false;
  String? _submitError;

  bool get _isEditing => widget.initialProduct != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.initialProduct;
    final defaultThreshold = ref.read(defaultLowStockThresholdProvider);
    _baselineStock = existing?.stockQuantity ?? 0;

    _barcodeController = TextEditingController(
      text: existing?.barcode ?? widget.initialBarcode ?? '',
    );
    _nameController = TextEditingController(text: existing?.name ?? '');
    _purchasePriceController = TextEditingController(
      text: existing == null ? '' : _formatDecimalInput(existing.purchasePrice),
    );
    _salePriceController = TextEditingController(
      text: existing == null ? '' : _formatDecimalInput(existing.salePrice),
    );
    _stockController = TextEditingController(
      text: existing == null ? '0' : '${existing.stockQuantity}',
    );
    _thresholdController = TextEditingController(
      text: '${existing?.lowStockThreshold ?? defaultThreshold}',
    );
    _noteController = TextEditingController(text: existing?.note ?? '');
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _nameController.dispose();
    _purchasePriceController.dispose();
    _salePriceController.dispose();
    _stockController.dispose();
    _thresholdController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String _formatDecimalInput(double value) {
    return roundMoney(value).toStringAsFixed(2).replaceAll('.', ',');
  }

  double? _parseDecimal(String raw) {
    final normalized = raw.trim().replaceAll(',', '.');
    if (normalized.isEmpty) {
      return null;
    }
    final parsed = double.tryParse(normalized);
    if (parsed == null || !parsed.isFinite) {
      return null;
    }
    return roundMoney(parsed);
  }

  int? _parseInt(String raw) {
    return int.tryParse(raw.trim());
  }

  String? _validateStockField(String? value) {
    final parsed = _parseInt(value ?? '');
    if (parsed == null) {
      return 'Geçerli bir stok adedi girin.';
    }
    if (parsed < 0) {
      final allowsExistingNegative =
          _isEditing && _baselineStock < 0 && parsed >= _baselineStock;
      if (!allowsExistingNegative) {
        return 'Stok adedi negatif olamaz.';
      }
    }
    return null;
  }

  Future<void> _quickRestock(int delta) async {
    final existing = widget.initialProduct;
    if (existing == null || _isSaving || _isRestocking) {
      return;
    }

    setState(() {
      _isRestocking = true;
      _submitError = null;
    });

    try {
      final repo = ref.read(productRepositoryProvider);
      final businessId = ref.read(activeBusinessIdProvider);
      await repo.adjustStock(businessId, existing.barcode, delta);

      if (!mounted) {
        return;
      }
      final currentFieldValue = _parseInt(_stockController.text) ?? _baselineStock;
      final nextValue = currentFieldValue + delta;
      _baselineStock += delta;
      _stockController.text = '$nextValue';
      setState(() {
        _isRestocking = false;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isRestocking = false;
        _submitError = 'Stok güncellenemedi: $error';
      });
    }
  }

  Future<void> _save() async {
    if (_isSaving || _isRestocking) {
      return;
    }

    setState(() {
      _submitError = null;
    });

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final barcode = _barcodeController.text.trim();
    final name = _nameController.text.trim();
    final purchasePrice = _parseDecimal(_purchasePriceController.text)!;
    final salePrice = _parseDecimal(_salePriceController.text)!;
    final stockQuantity = _parseInt(_stockController.text)!;
    final lowStockThreshold = _parseInt(_thresholdController.text)!;
    final note = _noteController.text.trim();

    final now = DateTime.now();
    var product = Product(
      barcode: barcode,
      name: name,
      purchasePrice: purchasePrice,
      salePrice: salePrice,
      stockQuantity: stockQuantity,
      lowStockThreshold: lowStockThreshold,
      note: note,
      createdAt: widget.initialProduct?.createdAt ?? now,
      updatedAt: now,
    );

    final domainError = product.validate();
    if (domainError != null) {
      setState(() {
        _submitError = domainError;
      });
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final repo = ref.read(productRepositoryProvider);
      final businessId = ref.read(activeBusinessIdProvider);
      if (_isEditing) {
        // Sales and syncs may have changed the stock while the form was open;
        // apply only what the user changed instead of the number they saw.
        final latest = await repo.getByBarcode(businessId, barcode);
        if (latest != null) {
          product = product.copyWith(
            stockQuantity:
                latest.stockQuantity + stockQuantity - _baselineStock,
          );
        }
      }
      await repo.upsertProduct(businessId, product);
      if (!mounted) {
        return;
      }
      widget.onSaved?.call();
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _submitError = 'Ürün kaydedilemedi: $error';
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.initialProduct;
    if (existing == null || _isSaving || _isRestocking) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ürün silinsin mi?'),
        content: Text(
          '"${existing.name}" stok listesinden ve eşitlenen diğer '
          'cihazlardan silinir. Geçmiş satışları korunur.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Ürünü Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _isSaving = true;
      _submitError = null;
    });
    try {
      await ref.read(productRepositoryProvider).deleteProduct(
            ref.read(activeBusinessIdProvider),
            existing.barcode,
          );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _submitError = 'Ürün silinemedi: $error';
      });
    }
  }

  Future<void> _scanBarcodeWithCamera() async {
    final scanned = await showDialog<String>(
      context: context,
      builder: (context) => const CameraBarcodeScanDialog(),
    );
    if (!mounted || scanned == null || scanned.trim().isEmpty) {
      return;
    }
    setState(() {
      _barcodeController.text = scanned.trim();
      _submitError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _isSaving || _isRestocking;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _isEditing ? 'Ürünü Düzenle' : 'Yeni Ürün Ekle',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _barcodeController,
                          readOnly: _isEditing,
                          enabled: !_isEditing && !busy,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: 'Barkod',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: !_isEditing
                                ? IconButton(
                                    tooltip: 'Kamera ile Barkod Okut',
                                    onPressed:
                                        busy ? null : _scanBarcodeWithCamera,
                                    icon: const Icon(Icons.camera_alt_outlined),
                                  )
                                : null,
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Barkod boş olamaz.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _nameController,
                          enabled: !busy,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Ürün Adı',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Ürün adı boş olamaz.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _purchasePriceController,
                                enabled: !busy,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'Alış Fiyatı',
                                  hintText: '0,00',
                                  suffixText: '₺',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (value) {
                                  final parsed = _parseDecimal(value ?? '');
                                  if (parsed == null) {
                                    return 'Geçerli fiyat girin.';
                                  }
                                  if (parsed < 0) {
                                    return 'Alış fiyatı negatif olamaz.';
                                  }
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _salePriceController,
                                enabled: !busy,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'Satış Fiyatı',
                                  hintText: '0,00',
                                  suffixText: '₺',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (value) {
                                  final parsed = _parseDecimal(value ?? '');
                                  if (parsed == null) {
                                    return 'Geçerli fiyat girin.';
                                  }
                                  if (parsed < 0) {
                                    return 'Satış fiyatı negatif olamaz.';
                                  }
                                  return null;
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _stockController,
                                enabled: !busy,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  signed: true,
                                ),
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'Stok Adedi',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: _validateStockField,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _thresholdController,
                                enabled: !busy,
                                keyboardType: TextInputType.number,
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'Kritik Stok Eşiği',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (value) {
                                  final parsed = _parseInt(value ?? '');
                                  if (parsed == null) {
                                    return 'Geçerli bir eşik girin.';
                                  }
                                  if (parsed < 0) {
                                    return 'Düşük stok eşiği negatif olamaz.';
                                  }
                                  return null;
                                },
                              ),
                            ),
                          ],
                        ),
                        if (_isEditing) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Hızlı Stok Ekle:',
                                style: theme.textTheme.labelLarge,
                              ),
                              OutlinedButton(
                                onPressed: busy ? null : () => _quickRestock(1),
                                child: const Text('+1'),
                              ),
                              OutlinedButton(
                                onPressed: busy ? null : () => _quickRestock(5),
                                child: const Text('+5'),
                              ),
                              OutlinedButton(
                                onPressed:
                                    busy ? null : () => _quickRestock(10),
                                child: const Text('+10'),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _noteController,
                          enabled: !busy,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Not',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        if (_submitError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _submitError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (_isEditing) ...[
                      TextButton(
                        onPressed: busy ? null : _delete,
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                        ),
                        child: const Text('Sil'),
                      ),
                      const Spacer(),
                    ],
                    TextButton(
                      onPressed:
                          busy ? null : () => Navigator.of(context).pop(false),
                      child: const Text('İptal'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: busy ? null : _save,
                      child: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Kaydet'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
