import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/barcode/barcode_scanner_service.dart';
import 'package:pos_stok_app/core/providers/app_providers.dart';
import 'package:pos_stok_app/core/sound/barcode_beep_service.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';
import 'package:pos_stok_app/features/stock/presentation/product_form_sheet.dart';

import '../../fakes/fake_repositories.dart';

class _SpyBeepService extends BarcodeBeepService {
  int beepCount = 0;

  @override
  Future<void> playBeep() async {
    beepCount += 1;
  }
}

void main() {
  testWidgets('CameraBarcodeScanDialog captures barcode, plays beep, and pops',
      (tester) async {
    final spyBeep = _SpyBeepService();
    final previousBeep = BarcodeBeepService.instance;
    BarcodeBeepService.instance = spyBeep;
    addTearDown(() => BarcodeBeepService.instance = previousBeep);

    String? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  captured = await showDialog<String>(
                    context: context,
                    builder: (_) => CameraBarcodeScanDialog(
                      scannerBuilder: (context, onRawValue) => ElevatedButton(
                        onPressed: () => onRawValue('8691234567890'),
                        child: const Text('Simulate Scan'),
                      ),
                    ),
                  );
                },
                child: const Text('Open Scanner'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Scanner'));
    await tester.pumpAndSettle();
    expect(find.text('Barkod Okut'), findsOneWidget);

    await tester.tap(find.text('Simulate Scan'));
    await tester.pumpAndSettle();

    expect(captured, '8691234567890');
    expect(spyBeep.beepCount, 1);
  });

  testWidgets('ProductFormSheet shows camera icon on Barkod field for new product',
      (tester) async {
    final fakeRepo = FakeProductRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRepositoryProvider.overrideWithValue(fakeRepo),
          activeBusinessIdProvider.overrideWithValue('biz-1'),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: ProductFormSheet(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.camera_alt_outlined), findsOneWidget);
    expect(find.byTooltip('Kamera ile Barkod Okut'), findsOneWidget);
  });

  test('normalizeGitHubRepoSlug accepts full GitHub URLs and plain slugs', () {
    expect(
      normalizeGitHubRepoSlug('https://github.com/Asedwa/pos-stok-app'),
      'Asedwa/pos-stok-app',
    );
    expect(
      normalizeGitHubRepoSlug('https://github.com/Asedwa/pos-stok-app.git/'),
      'Asedwa/pos-stok-app',
    );
    expect(
      normalizeGitHubRepoSlug('Asedwa/pos-stok-app'),
      'Asedwa/pos-stok-app',
    );
  });
}
