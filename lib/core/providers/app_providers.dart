import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pos_stok_app/features/auth/data/firebase_auth_repository.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/sales/data/firestore_sale_repository.dart';
import 'package:pos_stok_app/features/sales/domain/sale_repository.dart';
import 'package:pos_stok_app/features/stock/data/firestore_product_repository.dart';
import 'package:pos_stok_app/features/stock/domain/product_repository.dart';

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

/// Provides the signed-in business ID (defaults to empty until overridden on login).
final activeBusinessIdProvider = Provider<String>((ref) => '');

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
