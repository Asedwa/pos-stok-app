import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/app/app_shell.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/features/auth/domain/auth_repository.dart';
import 'package:pos_stok_app/features/auth/presentation/login_screen.dart';
import 'package:pos_stok_app/main.dart';

import 'fakes/fake_repositories.dart';

void main() {
  testWidgets('PosStokApp renders LoginScreen when signed out and AppShell when signed in', (tester) async {
    final authRepo = FakeAuthRepository(initialUser: null);
    final productRepo = FakeProductRepository();
    final saleRepo = FakeSaleRepository(productRepo);
    addTearDown(() {
      authRepo.dispose();
      productRepo.dispose();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          productRepositoryProvider.overrideWithValue(productRepo),
          saleRepositoryProvider.overrideWithValue(saleRepo),
          devicePlatformProvider.overrideWithValue('windows'),
        ],
        child: const PosStokApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);

    await authRepo.signIn('isletme@ornek.com', 'sifre123');
    await tester.pumpAndSettle();

    expect(find.byType(AppShell), findsOneWidget);
    expect(authRepo.currentUser, const AuthUser(uid: 'fake-uid-1', email: 'isletme@ornek.com'));
  });
}
