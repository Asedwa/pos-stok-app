import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/sync/google_drive_sync_service.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';
import 'package:pos_stok_app/core/update/update_dialog.dart';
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
  final _repoController = TextEditingController();
  final _driveClientIdController = TextEditingController();
  final _driveClientSecretController = TextEditingController();
  String? _thresholdError;
  String? _thresholdSuccess;
  String? _signOutError;
  bool _isSigningOut = false;
  bool _isTransferring = false;
  String? _transferSuccess;
  String? _transferError;
  late final GoogleDriveAuthService _driveAuth;
  late final ValueNotifier<GoogleDriveSyncStatus> _driveStatus;
  bool _isDriveBusy = false;
  String? _driveEmail;
  String? _driveSuccess;
  String? _driveError;
  bool _isCheckingUpdate = false;
  String? _updateMessage;
  String? _updateError;

  Future<void> _connectGoogleDrive() async {
    if (_isDriveBusy) return;
    setState(() {
      _isDriveBusy = true;
      _driveSuccess = null;
      _driveError = null;
    });
    try {
      final authService = ref.read(googleDriveAuthServiceProvider);
      if (!authService.embeddedConfig.isConfigured &&
          _driveClientIdController.text.trim().isNotEmpty) {
        await authService.saveDesktopConfig(
          GoogleDriveDesktopConfig(
            clientId: _driveClientIdController.text.trim(),
            clientSecret: _driveClientSecretController.text.trim(),
          ),
        );
      }
      final session = await authService.signIn();
      if (!mounted) return;
      setState(() {
        _driveEmail = session.email;
        _driveSuccess = 'Google Drive bağlandı (${session.email}).';
      });
      // Immediately run an initial sync after connecting.
      await _syncGoogleDriveNow();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _driveError = '$error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isDriveBusy = false;
        });
      }
    }
  }

  /// Shows the result of syncs that ran in the background.
  void _onDriveStatusChanged() {
    if (!mounted || _isDriveBusy) return;
    setState(() {
      _driveEmail = _driveAuth.currentSession?.email;
      _driveSuccess = null;
      _driveError = _driveStatus.value.error;
    });
  }

  String _formatSyncTime(DateTime time) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.day)}.${two(time.month)}.${time.year} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  Future<void> _syncGoogleDriveNow() async {
    final engine = ref.read(localStorageEngineProvider);
    if (engine == null) return;
    setState(() {
      _isDriveBusy = true;
      _driveSuccess = null;
      _driveError = null;
    });
    try {
      final result = await ref.read(googleDriveSyncServiceProvider).syncNow(
            engine: engine,
            devicePlatform: ref.read(devicePlatformProvider),
          );
      if (!mounted) return;
      setState(() {
        _driveEmail =
            ref.read(googleDriveAuthServiceProvider).currentSession?.email ??
                _driveEmail;
        _driveSuccess = result.summaryMessage;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _driveEmail = _driveAuth.currentSession?.email;
        _driveError = _driveStatus.value.error ?? '$error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isDriveBusy = false;
        });
      }
    }
  }

  Future<void> _disconnectGoogleDrive() async {
    if (_isDriveBusy) return;
    setState(() {
      _isDriveBusy = true;
      _driveSuccess = null;
      _driveError = null;
    });
    try {
      await ref.read(googleDriveAuthServiceProvider).signOut();
      if (!mounted) return;
      setState(() {
        _driveEmail = null;
        _driveSuccess = 'Google Drive bağlantısı kesildi.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isDriveBusy = false;
        });
      }
    }
  }

  Future<void> _saveGitHubRepo() async {
    final slug = normalizeGitHubRepoSlug(_repoController.text);
    if (slug.isNotEmpty && !isValidGitHubRepoSlug(slug)) {
      setState(() {
        _updateMessage = null;
        _updateError =
            'Geçersiz format. Örnek: kullanici-adi/pos-stok-app';
      });
      return;
    }
    _repoController.text = slug;
    ref.read(githubUpdateRepoProvider.notifier).state = slug;
    final store = ref.read(updateRepoConfigStoreProvider);
    if (store != null) {
      await store.save(slug);
    }
    if (!mounted) return;
    setState(() {
      _updateError = null;
      _updateMessage = slug.isEmpty
          ? 'GitHub deposu temizlendi.'
          : 'GitHub deposu kaydedildi: $slug';
    });
  }

  Future<void> _checkForUpdatesManually() async {
    if (_isCheckingUpdate) return;
    final slug = _repoController.text.trim();
    if (slug != ref.read(githubUpdateRepoProvider)) {
      await _saveGitHubRepo();
      if (_updateError != null) return;
    }
    setState(() {
      _isCheckingUpdate = true;
      _updateMessage = null;
      _updateError = null;
    });
    try {
      final updateService = ref.read(appUpdateServiceProvider);
      final platform = ref.read(devicePlatformProvider);
      final result = await updateService.checkForUpdate(
        repoSlug: slug,
        devicePlatform: platform,
      );
      if (!mounted) return;
      switch (result.status) {
        case UpdateStatus.upToDate:
          setState(() {
            _updateMessage =
                'Uygulamanız güncel (v${result.currentVersion}).';
          });
        case UpdateStatus.updateAvailable:
          if (result.release != null) {
            setState(() {
              _updateMessage =
                  'Yeni sürüm bulundu: v${result.release!.version}';
            });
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
        case UpdateStatus.notConfigured:
        case UpdateStatus.error:
          setState(() {
            _updateError =
                result.errorMessage ?? 'Güncelleme kontrol edilemedi.';
          });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
        });
      }
    }
  }

  Future<void> _exportSyncFile() async {
    final engine = ref.read(localStorageEngineProvider);
    if (engine == null || _isTransferring) return;
    setState(() {
      _isTransferring = true;
      _transferSuccess = null;
      _transferError = null;
    });
    try {
      final path = await ref.read(syncFileTransferServiceProvider).exportLocalData(
            engine: engine,
            devicePlatform: ref.read(devicePlatformProvider),
          );
      if (!mounted) return;
      setState(() {
        if (path != null) {
          _transferSuccess =
              'Aktarım dosyası hazırlandı (${engine.currentProducts().length} ürün, ${engine.currentSales().length} satış).';
        }
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _transferError = 'Dışa aktarma başarısız: $error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isTransferring = false;
        });
      }
    }
  }

  Future<void> _importSyncFile() async {
    final engine = ref.read(localStorageEngineProvider);
    if (engine == null || _isTransferring) return;
    setState(() {
      _isTransferring = true;
      _transferSuccess = null;
      _transferError = null;
    });
    try {
      final result = await ref
          .read(syncFileTransferServiceProvider)
          .importIntoLocal(engine: engine);
      if (!mounted) return;
      setState(() {
        if (result != null) {
          _transferSuccess = result.summaryMessage;
        }
      });
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() {
        _transferError = error.message;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _transferError = 'İçe aktarma başarısız: $error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isTransferring = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _thresholdController.text =
        ref.read(defaultLowStockThresholdProvider).toString();
    _repoController.text = ref.read(githubUpdateRepoProvider);
    _driveAuth = ref.read(googleDriveAuthServiceProvider);
    _driveStatus = ref.read(googleDriveSyncServiceProvider).status
      ..addListener(_onDriveStatusChanged);
    _driveEmail = _driveAuth.currentSession?.email;
    _driveError = _driveStatus.value.error;
    _driveClientIdController.text = _driveAuth.desktopConfig.clientId;
    _driveClientSecretController.text = _driveAuth.desktopConfig.clientSecret;
  }

  @override
  void dispose() {
    _driveStatus.removeListener(_onDriveStatusChanged);
    _thresholdController.dispose();
    _repoController.dispose();
    _driveClientIdController.dispose();
    _driveClientSecretController.dispose();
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
    final isLocalMode = ref.watch(isLocalModeProvider);
    final localEngine = ref.watch(localStorageEngineProvider);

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
                                  isLocalMode
                                      ? 'Yerel Depolama (Bulut Gerekmez)'
                                      : 'Cloud Firestore Senkronizasyonu',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  isLocalMode
                                      ? 'Ürünler ve satışlar bu cihazda kalıcı olarak saklanır. Aşağıdaki dosya aktarımı ile telefon ve PC arasında eşitleyebilirsiniz.'
                                      : 'Değişiklikler cihazda saklanır ve bağlantı olduğunda otomatik eşitlenir.',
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
                                    isLocalMode
                                        ? 'Yerel Mod Aktif'
                                        : 'Çevrimdışı Öncelikli Aktif',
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
                  if (localEngine != null) ...[
                    const SizedBox(height: 12),
                    _SectionCard(
                      title: 'Dosya ile Aktarım (Telefon ↔ PC)',
                      icon: Icons.swap_horiz_outlined,
                      children: [
                        Text(
                          'Telefonunuzda eklediğiniz ürünleri ve satışları tek bir .json dosyası olarak dışa aktarın; PC veya başka cihazda içe aktardığınızda yeni ürünler eklenir ve yeni satışlar stoktan otomatik düşülür.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed:
                                  _isTransferring ? null : _exportSyncFile,
                              icon: const Icon(Icons.upload_file_outlined),
                              label: const Text('Dosya Oluştur / Paylaş'),
                            ),
                            OutlinedButton.icon(
                              onPressed:
                                  _isTransferring ? null : _importSyncFile,
                              icon: const Icon(Icons.download_outlined),
                              label: const Text('Dosyadan İçe Aktar'),
                            ),
                          ],
                        ),
                        if (_transferSuccess != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _transferSuccess!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (_transferError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _transferError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    _SectionCard(
                      title: 'Google Drive Otomatik Eşitleme',
                      icon: Icons.add_to_drive_outlined,
                      children: [
                        Text(
                          'Telefonda ve PC\'de aynı Google hesabını bağlayın. Ürün, stok ve satışlar uygulama açıkken otomatik olarak yedeklenir ve eşitlenir.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (_driveEmail != null) ...[
                          _InfoRow(
                            label: 'Bağlı Google Hesabı',
                            value: _driveEmail!,
                          ),
                          if (_driveStatus.value.lastSyncedAt
                              case final syncedAt?)
                            _InfoRow(
                              label: 'Son Eşitleme',
                              value: _formatSyncTime(syncedAt),
                            ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed:
                                    _isDriveBusy ? null : _syncGoogleDriveNow,
                                icon: _isDriveBusy
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.sync),
                                label: const Text('Şimdi Eşitle'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isDriveBusy
                                    ? null
                                    : _disconnectGoogleDrive,
                                icon: const Icon(Icons.link_off),
                                label: const Text('Bağlantıyı Kes'),
                              ),
                            ],
                          ),
                        ] else ...[
                          if (!_driveAuth.embeddedConfig.isConfigured) ...[
                            TextField(
                              controller: _driveClientIdController,
                              decoration: const InputDecoration(
                                labelText: 'Google OAuth Client ID (Desktop App)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _driveClientSecretController,
                              obscureText: true,
                              decoration: const InputDecoration(
                                labelText: 'Google OAuth Client Secret',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          FilledButton.icon(
                            onPressed:
                                _isDriveBusy ? null : _connectGoogleDrive,
                            icon: _isDriveBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.login),
                            label: const Text('Google Hesabı ile Bağlan'),
                          ),
                        ],
                        if (_driveSuccess != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _driveSuccess!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (_driveError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _driveError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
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
                  const SizedBox(height: 12),
                  _SectionCard(
                    title: 'Uygulama Güncellemesi (GitHub Releases)',
                    icon: Icons.system_update_outlined,
                    children: [
                      _InfoRow(
                        label: 'Mevcut Sürüm',
                        value:
                            'v${ref.watch(appVersionProvider).asData?.value ?? '1.0.0'}',
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _repoController,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _saveGitHubRepo(),
                        decoration: const InputDecoration(
                          labelText: 'GitHub Deposu (kullanici/repo)',
                          hintText: 'ornek: kullanici-adi/pos-stok-app',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed:
                                _isCheckingUpdate ? null : _saveGitHubRepo,
                            child: const Text('Depoyu Kaydet'),
                          ),
                          FilledButton.icon(
                            onPressed: _isCheckingUpdate
                                ? null
                                : _checkForUpdatesManually,
                            icon: _isCheckingUpdate
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.refresh),
                            label: const Text('Güncellemeleri Kontrol Et'),
                          ),
                        ],
                      ),
                      if (_updateMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _updateMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (_updateError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _updateError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (!isLocalMode) ...[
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
