import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_auto_sync.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';
import 'package:pos_stok_app/core/update/update_dialog.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/sales/presentation/sales_screen.dart';
import 'package:pos_stok_app/features/settings/presentation/settings_screen.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_providers.dart';
import 'package:pos_stok_app/features/stock/presentation/stock_screen.dart';

/// Responsive application shell providing navigation across Satış, Stok, and Ayarlar.
///
/// Uses a [NavigationRail] on screens `>= 800px` wide (Windows/desktop) and a
/// bottom [NavigationBar] on narrower screens (Android/mobile). Only the active
/// tab is mounted at a time so only one [HardwareBarcodeListener] is active.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    super.key,
    this.currentUser,
  });

  /// Signed-in business user summary forwarded to [SettingsScreen].
  final AuthUser? currentUser;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const double _wideBreakpoint = 800;

  int _selectedIndex = 0;
  String? _pendingBarcodeToCreate;
  bool _hasCheckedStartupUpdate = false;
  GoogleDriveAutoSync? _autoSync;
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startAutoSync();
      unawaited(
        _warnAboutDamagedData().then((_) => _checkStartupUpdateSilently()),
      );
    });
  }

  void _startAutoSync() {
    final engine = ref.read(localStorageEngineProvider);
    if (engine == null || !mounted) return;
    final autoSync = GoogleDriveAutoSync(
      engine: engine,
      service: ref.read(googleDriveSyncServiceProvider),
      devicePlatform: ref.read(devicePlatformProvider),
    )..start();
    _autoSync = autoSync;
    _lifecycleListener = AppLifecycleListener(
      onResume: () => unawaited(autoSync.syncIfConnected()),
    );
  }

  Future<void> _warnAboutDamagedData() async {
    final outcome = ref.read(localStorageEngineProvider)?.loadOutcome;
    if (outcome == null || outcome == LocalLoadOutcome.ok || !mounted) return;
    final recovered = outcome == LocalLoadOutcome.recoveredFromBackup;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.warning_amber_outlined, size: 32),
        title: Text(
          recovered ? 'Veriler yedekten açıldı' : 'Kayıtlı veriler okunamadı',
        ),
        content: Text(
          recovered
              ? 'Kayıt dosyası bozulmuştu. Bir önceki kayıt açıldı; en son '
                  'yaptığınız işlem eksik olabilir, lütfen kontrol edin.'
              : 'Kayıt dosyası ve yedeği bozulmuş, bu yüzden liste boş açıldı. '
                  'Bozuk dosyalar silinmedi. Ayarlar bölümünden Google Drive\'a '
                  'bağlanarak veya bir aktarım dosyası seçerek verilerinizi '
                  'geri yükleyebilirsiniz.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    _autoSync?.dispose();
    super.dispose();
  }

  Future<void> _checkStartupUpdateSilently() async {
    if (_hasCheckedStartupUpdate || !mounted) return;
    _hasCheckedStartupUpdate = true;
    final repoSlug = ref.read(githubUpdateRepoProvider).trim();
    if (repoSlug.isEmpty) return;

    final updateService = ref.read(appUpdateServiceProvider);
    final platform = ref.read(devicePlatformProvider);
    final result = await updateService.checkForUpdate(
      repoSlug: repoSlug,
      devicePlatform: platform,
    );
    if (!mounted) return;
    if (result.status == UpdateStatus.updateAvailable &&
        result.release != null) {
      await showDialog<void>(
        context: context,
        builder: (context) => UpdateDialog(
          currentVersion: result.currentVersion,
          release: result.release!,
          devicePlatform: platform,
          updateService: updateService,
        ),
      );
    }
  }

  void _handleAddUnknownBarcode(String barcode) {
    setState(() {
      _pendingBarcodeToCreate = barcode;
      _selectedIndex = 1;
    });
  }

  void _clearPendingBarcode() {
    if (_pendingBarcodeToCreate == null) {
      return;
    }
    setState(() {
      _pendingBarcodeToCreate = null;
    });
  }

  Widget _buildActiveScreen() {
    return switch (_selectedIndex) {
      0 => SalesScreen(onAddUnknownBarcode: _handleAddUnknownBarcode),
      1 => StockScreen(
          initialBarcodeToCreate: _pendingBarcodeToCreate,
          onInitialBarcodeHandled: _clearPendingBarcode,
        ),
      _ => SettingsScreen(currentUser: widget.currentUser),
    };
  }

  Widget _buildStockIcon(int lowStockCount, {required bool selected}) {
    final icon = Icon(selected ? Icons.inventory_2 : Icons.inventory_2_outlined);
    return Badge(
      isLabelVisible: lowStockCount > 0,
      label: Text('$lowStockCount'),
      child: icon,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowStockCount = ref.watch(lowStockCountProvider);
    final activeScreen = _buildActiveScreen();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= _wideBreakpoint;
        if (isWide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  labelType: NavigationRailLabelType.all,
                  onDestinationSelected: (index) {
                    setState(() {
                      _selectedIndex = index;
                    });
                  },
                  destinations: [
                    const NavigationRailDestination(
                      icon: Icon(Icons.point_of_sale_outlined),
                      selectedIcon: Icon(Icons.point_of_sale),
                      label: Text('Satış'),
                    ),
                    NavigationRailDestination(
                      icon: _buildStockIcon(lowStockCount, selected: false),
                      selectedIcon: _buildStockIcon(lowStockCount, selected: true),
                      label: const Text('Stok'),
                    ),
                    const NavigationRailDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings),
                      label: Text('Ayarlar'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: activeScreen),
              ],
            ),
          );
        }

        return Scaffold(
          body: activeScreen,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (index) {
              setState(() {
                _selectedIndex = index;
              });
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.point_of_sale_outlined),
                selectedIcon: Icon(Icons.point_of_sale),
                label: 'Satış',
              ),
              NavigationDestination(
                icon: _buildStockIcon(lowStockCount, selected: false),
                selectedIcon: _buildStockIcon(lowStockCount, selected: true),
                label: 'Stok',
              ),
              const NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Ayarlar',
              ),
            ],
          ),
        );
      },
    );
  }
}
