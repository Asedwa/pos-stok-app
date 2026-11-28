import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pos_stok_app/app/app_shell.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';
import 'package:pos_stok_app/features/auth/presentation/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final docsDir = await getApplicationDocumentsDirectory();
  final localEngine = LocalStorageEngine(
    storageFile: File('${docsDir.path}/pos_stok_local_data.json'),
  );
  await localEngine.load();

  final updateRepoStore = UpdateRepoConfigStore(
    File('${docsDir.path}/update_repo.txt'),
  );
  final savedRepoSlug = await updateRepoStore.load();

  final googleDriveAuth = GoogleDriveAuthService(
    tokenFile: File('${docsDir.path}/google_drive_tokens.json'),
    desktopConfigFile: File('${docsDir.path}/google_drive_desktop_config.json'),
  );
  await googleDriveAuth.loadDesktopConfig();

  var firebaseReady = false;
  try {
    await Firebase.initializeApp();
    FirebaseFirestore.instance.settings =
        const Settings(persistenceEnabled: true);
    firebaseReady = true;
  } on Object {
    firebaseReady = false;
  }

  if (firebaseReady) {
    runApp(
      ProviderScope(
        overrides: [
          localStorageEngineProvider.overrideWithValue(localEngine),
          updateRepoConfigStoreProvider.overrideWithValue(updateRepoStore),
          githubUpdateRepoProvider.overrideWith((ref) => savedRepoSlug),
          googleDriveAuthServiceProvider.overrideWithValue(googleDriveAuth),
        ],
        child: const PosStokApp(),
      ),
    );
  } else {
    runApp(
      ProviderScope(
        overrides: [
          isLocalModeProvider.overrideWithValue(true),
          localStorageEngineProvider.overrideWithValue(localEngine),
          updateRepoConfigStoreProvider.overrideWithValue(updateRepoStore),
          githubUpdateRepoProvider.overrideWith((ref) => savedRepoSlug),
          googleDriveAuthServiceProvider.overrideWithValue(googleDriveAuth),
          productRepositoryProvider.overrideWithValue(
            LocalProductRepository(localEngine),
          ),
          saleRepositoryProvider.overrideWithValue(
            LocalSaleRepository(localEngine),
          ),
          authRepositoryProvider.overrideWithValue(LocalAuthRepository()),
        ],
        child: const PosStokApp(),
      ),
    );
  }
}

/// Root application widget observing authentication state and routing between
/// [LoginScreen] and the authenticated [AppShell].
class PosStokApp extends ConsumerWidget {
  const PosStokApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authAsync = ref.watch(authStateProvider);

    return MaterialApp(
      title: 'POS & Stok Takip',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: authAsync.when(
        loading: () => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
        error: (error, _) => Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    'Oturum durumu okunamadı: $error',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => ref.invalidate(authStateProvider),
                    child: const Text('Tekrar Dene'),
                  ),
                ],
              ),
            ),
          ),
        ),
        data: (user) {
          if (user == null) {
            return const LoginScreen();
          }
          return AppShell(
            key: ValueKey(user.uid),
            currentUser: user,
          );
        },
      ),
    );
  }
}

/// Fallback guidance screen displayed when Firebase has not been configured yet.
class FirebaseSetupApp extends StatelessWidget {
  const FirebaseSetupApp({
    super.key,
    required this.errorMessage,
  });

  final String errorMessage;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'POS & Stok Takip - Kurulum',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.cloud_off, size: 48),
                        const SizedBox(height: 12),
                        const Text(
                          'Firebase Yapılandırması Gerekli',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Uygulamanın başlatılabilmesi için Firebase projenizin '
                          'bağlanması gerekiyor. Proje kök dizininde aşağıdaki '
                          'komutu çalıştırarak yapılandırma dosyalarını oluşturun:',
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const SelectableText(
                            'flutterfire configure',
                            style: TextStyle(
                              color: Colors.white,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Detay: $errorMessage',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
