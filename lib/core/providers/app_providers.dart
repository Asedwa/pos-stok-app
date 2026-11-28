import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/sync/google_drive_sync_service.dart';
import 'package:pos_stok_app/core/sync/sync_file_io.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';
import 'package:pos_stok_app/features/auth/data/firebase_auth_repository.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/sales/data/firestore_sale_repository.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/stock/data/firestore_product_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

/// Indicates whether the app is running in local-only storage mode (no Firebase required).
final isLocalModeProvider = Provider<bool>((ref) => false);

/// Provides the initialized [LocalStorageEngine] when local storage is active.
final localStorageEngineProvider = Provider<LocalStorageEngine?>((ref) => null);

/// Provides the platform file export/import transfer service.
final syncFileTransferServiceProvider = Provider<SyncFileTransferService>(
  (ref) => const SyncFileTransferService(),
);

/// Provides the cross-platform Google Drive authentication service.
final googleDriveAuthServiceProvider = Provider<GoogleDriveAuthService>(
  (ref) => GoogleDriveAuthService(),
);

/// Provides the two-way Google Drive sync service.
final googleDriveSyncServiceProvider = Provider<GoogleDriveSyncService>(
  (ref) => GoogleDriveSyncService(
    authService: ref.watch(googleDriveAuthServiceProvider),
  ),
);

/// Provides the GitHub Releases auto-update service.
final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(),
);

/// Provides the local persistence store for the GitHub `owner/repo` slug.
final updateRepoConfigStoreProvider =
    Provider<UpdateRepoConfigStore?>((ref) => null);

/// Currently configured GitHub `owner/repo` slug for auto-updates.
final githubUpdateRepoProvider = StateProvider<String>(
  (ref) => kDefaultGitHubRepo,
);

/// Current running application version string (e.g. `1.0.0`).
final appVersionProvider = FutureProvider<String>((ref) {
  return ref.watch(appUpdateServiceProvider).getCurrentVersion();
});

/// Provides the active [ProductRepository] implementation.
final productRepositoryProvider = Provider<ProductRepository>((ref) {
  return FirestoreProductRepository();
});

/// Provides the active [SaleRepository] implementation.
final saleRepositoryProvider = Provider<SaleRepository>((ref) {
  return FirestoreSaleRepository();
});

/// Provides the active [AuthRepository] implementation.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return FirebaseAuthRepository();
});

/// Live stream of the authenticated business user from [authRepositoryProvider].
final authStateProvider = StreamProvider<AuthUser?>((ref) {
  return ref.watch(authRepositoryProvider).authStateChanges();
});

/// Provides the signed-in business ID derived from [authStateProvider] (empty when signed out).
final activeBusinessIdProvider = Provider<String>((ref) {
  return ref.watch(authStateProvider).asData?.value?.uid ?? '';
});

/// Provides the normalized device platform identifier (`'windows'`, `'android'`, or `'other'`).
final devicePlatformProvider = Provider<String>((ref) {
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
      return 'windows';
    case TargetPlatform.android:
      return 'android';
    case TargetPlatform.fuchsia:
    case TargetPlatform.iOS:
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
      return 'other';
  }
});
