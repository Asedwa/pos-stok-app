import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';

/// Settings screen showing active business account details, device platform,
/// offline-first Cloud Firestore sync status, default low-stock threshold,
/// and sign-out action.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.currentUser,
  });

  /// Signed-in business user summary when provided by the app shell.
  final AuthUser? currentUser;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _thresholdController = TextEditingController();
  String? _thresholdError;
  String? _thresholdSuccess;
  String? _signOutError;
  bool _isSigningOut = false;

  @override
  void initState() {
    super.initState();
    _thresholdController.text =
        ref.read(defaultLowStockThresholdProvider).toString();
  }

  @override
  void dispose() {
    _thresholdController.dispose();
    super.dispose();
  }

  String _formatPlatformLabel(String rawPlatform) {
    return switch (rawPlatform) {
      'windows' => 'Windows',
      'android' => 'Android',
      _ => 'Diğer',
    };
  }

  void _applyThresholdValue(int next) {
    final clamped = next < 0 ? 0 : next;
    ref.read(defaultLowStockThresholdProvider.notifier).state = clamped;
    _thresholdController.text = clamped.toString();
    setState(() {
      _thresholdError = null;
      _thresholdSuccess = 'Varsayılan kritik stok eşiği $clamped olarak güncellendi.';
    });
  }

  void _saveThresholdFromInput() {
    final parsed = int.tryParse(_thresholdController.text.trim());
    if (parsed == null || parsed < 0) {
      setState(() {
        _thresholdSuccess = null;
        _thresholdError = 'Geçerli bir tam sayı girin (0 veya üzeri).';
      });
      return;
    }
    _applyThresholdValue(parsed);
  }

  Future<void> _signOut() async {
    if (_isSigningOut) {
      return;
    }
    setState(() {
      _isSigningOut = true;
      _signOutError = null;
    });
    try {
      await ref.read(authRepositoryProvider).signOut();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _signOutError = 'Çıkış yapılamadı: $error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSigningOut = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final watchedBusinessId = ref.watch(activeBusinessIdProvider);
    final businessId = widget.currentUser?.uid ?? watchedBusinessId;
    final email = widget.currentUser?.email ?? '';
    final platform = ref.watch(devicePlatformProvider);
    final threshold = ref.watch(defaultLowStockThresholdProvider);

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Ayarlar',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: 'İşletme Hesabı',
                    icon: Icons.storefront_outlined,
                    children: [
                      _InfoRow(
                        label: 'E-posta',
                        value: email.isEmpty ? 'Belirtilmedi' : email,
                      ),
                      const Divider(height: 20),
                      _InfoRow(
                        label: 'İşletme ID (UID)',
                        value: businessId.isEmpty ? '-' : businessId,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    title: 'Cihaz ve Senkronizasyon',
                    icon: Icons.sync_outlined,
                    children: [
                      _InfoRow(
                        label: 'Aktif Platform',
                        value: _formatPlatformLabel(platform),
                      ),
                      const Divider(height: 20),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 360),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Cloud Firestore Senkronizasyonu',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Değişiklikler cihazda saklanır ve bağlantı olduğunda otomatik eşitlenir.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.offline_pin_outlined,
                                  size: 16,
                                  color: colors.onPrimaryContainer,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Çevrimdışı Öncelikli Aktif',
                                    style: theme.textTheme.labelMedium?.copyWith(
                                      color: colors.onPrimaryContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    title: 'Stok Tercihleri',
                    icon: Icons.inventory_2_outlined,
                    children: [
                      Text(
                        'Yeni eklenen ürünler için varsayılan kritik stok eşiği (mevcut: $threshold).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 220,
                            child: TextFormField(
                              controller: _thresholdController,
                              keyboardType: TextInputType.number,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) => _saveThresholdFromInput(),
                              decoration: InputDecoration(
                                labelText: 'Varsayılan Kritik Stok Eşiği',
                                errorText: _thresholdError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          IconButton.outlined(
                            tooltip: 'Eşiği Azalt',
                            onPressed: threshold > 0
                                ? () => _applyThresholdValue(threshold - 1)
                                : null,
                            icon: const Icon(Icons.remove),
                          ),
                          IconButton.outlined(
                            tooltip: 'Eşiği Artır',
                            onPressed: () =>
                                _applyThresholdValue(threshold + 1),
                            icon: const Icon(Icons.add),
                          ),
                          FilledButton(
                            onPressed: _saveThresholdFromInput,
                            child: const Text('Güncelle'),
                          ),
                        ],
                      ),
                      if (_thresholdSuccess != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _thresholdSuccess!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_signOutError != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        _signOutError!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: _isSigningOut ? null : _signOut,
                    icon: _isSigningOut
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.logout),
                    label: const Text('Çıkış Yap'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(color: colors.error),
                      padding: const EdgeInsets.symmetric(vertical: 14),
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

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 3,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
