import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/barcode/barcode_scanner_service.dart';

void main() {
  group('BarcodeScanCooldown', () {
    test('blocks duplicate barcode within 1.5s and allows after cooldown or different barcode', () {
      var currentTime = DateTime(2026, 11, 28, 12, 0, 0);
      final cooldown = BarcodeScanCooldown(now: () => currentTime);

      expect(cooldown.shouldEmit('8690001'), isTrue);
      expect(cooldown.shouldEmit('8690001'), isFalse);

      // Different barcode is allowed immediately.
      expect(cooldown.shouldEmit('8690002'), isTrue);

      currentTime = currentTime.add(const Duration(milliseconds: 1499));
      expect(cooldown.shouldEmit('8690001'), isFalse);

      currentTime = currentTime.add(const Duration(milliseconds: 1));
      expect(cooldown.shouldEmit('8690001'), isTrue);

      // Empty or whitespace-only barcode is ignored.
      expect(cooldown.shouldEmit('   '), isFalse);
    });
  });

  group('HardwareBarcodeListener', () {
    testWidgets('emits barcode on rapid hardware keyboard burst when no TextField is focused', (tester) async {
      final scanned = <String>[];
      var time = DateTime(2026, 11, 28, 12, 0, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: HardwareBarcodeListener(
            onBarcodeScanned: scanned.add,
            now: () {
              final current = time;
              time = time.add(const Duration(milliseconds: 10));
              return current;
            },
            child: const Scaffold(
              body: Center(child: Text('Dinleniyor')),
            ),
          ),
        ),
      );

      final keys = [
        LogicalKeyboardKey.digit8,
        LogicalKeyboardKey.digit6,
        LogicalKeyboardKey.digit9,
        LogicalKeyboardKey.digit0,
      ];
      for (final key in keys) {
        await tester.sendKeyDownEvent(key);
        await tester.sendKeyUpEvent(key);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(scanned, ['8690']);
    });

    testWidgets('ignores hardware keys while TextField has focus', (tester) async {
      final scanned = <String>[];
      var time = DateTime(2026, 11, 28, 12, 0, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: HardwareBarcodeListener(
            onBarcodeScanned: scanned.add,
            now: () {
              final current = time;
              time = time.add(const Duration(milliseconds: 10));
              return current;
            },
            child: const Scaffold(
              body: TextField(),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();

      final keys = [
        LogicalKeyboardKey.digit8,
        LogicalKeyboardKey.digit6,
        LogicalKeyboardKey.digit9,
        LogicalKeyboardKey.digit0,
      ];
      for (final key in keys) {
        await tester.sendKeyDownEvent(key);
        await tester.sendKeyUpEvent(key);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(scanned, isEmpty);
    });

    testWidgets('consumes Enter key on valid HID scan so focused button is not activated', (tester) async {
      final scanned = <String>[];
      var buttonPressedCount = 0;
      var time = DateTime(2026, 11, 28, 12, 0, 0);
      final buttonFocusNode = FocusNode();
      addTearDown(buttonFocusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HardwareBarcodeListener(
            onBarcodeScanned: scanned.add,
            now: () {
              final current = time;
              time = time.add(const Duration(milliseconds: 10));
              return current;
            },
            child: Scaffold(
              body: Center(
                child: FilledButton(
                  focusNode: buttonFocusNode,
                  onPressed: () => buttonPressedCount++,
                  child: const Text('Satışı Tamamla'),
                ),
              ),
            ),
          ),
        ),
      );

      buttonFocusNode.requestFocus();
      await tester.pump();

      final keys = [
        LogicalKeyboardKey.digit8,
        LogicalKeyboardKey.digit6,
        LogicalKeyboardKey.digit9,
        LogicalKeyboardKey.digit1,
      ];
      for (final key in keys) {
        await tester.sendKeyDownEvent(key, character: String.fromCharCode(key.keyId));
        await tester.sendKeyUpEvent(key);
      }
      final enterHandled = await tester.sendKeyDownEvent(
        LogicalKeyboardKey.enter,
        character: '\n',
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(scanned, ['8691']);
      expect(enterHandled, isTrue);
      expect(buttonPressedCount, 0);
    });
  });

  group('CollapsibleCameraScanner', () {
    testWidgets('toggles viewfinder and enforces 1.5s duplicate cooldown', (tester) async {
      final scanned = <String>[];
      var now = DateTime(2026, 11, 28, 12, 0, 0);
      late ValueChanged<String> emitFromCamera;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollapsibleCameraScanner(
              onBarcodeScanned: scanned.add,
              cooldown: BarcodeScanCooldown(now: () => now),
              scannerBuilder: (context, onRawValue) {
                emitFromCamera = onRawValue;
                return const Center(child: Text('MockCamera'));
              },
            ),
          ),
        ),
      );

      expect(find.text('Kamerayla Barkod Tara'), findsOneWidget);
      expect(find.text('MockCamera'), findsNothing);

      await tester.tap(find.text('Kamerayla Barkod Tara'));
      await tester.pump();

      expect(find.text('Kamerayı Kapat'), findsOneWidget);
      expect(find.text('MockCamera'), findsOneWidget);

      emitFromCamera('86901234');
      emitFromCamera('86901234');
      expect(scanned, ['86901234']);

      now = now.add(const Duration(milliseconds: 1600));
      emitFromCamera('86901234');
      expect(scanned, ['86901234', '86901234']);

      await tester.tap(find.text('Kamerayı Kapat'));
      await tester.pump();
      expect(find.text('MockCamera'), findsNothing);
    });

    testWidgets('triggers haptic and click sound feedback only when scan passes cooldown', (tester) async {
      final platformCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final scanned = <String>[];
      var now = DateTime(2026, 11, 28, 12, 0, 0);
      late ValueChanged<String> emitFromCamera;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollapsibleCameraScanner(
              initiallyExpanded: true,
              onBarcodeScanned: scanned.add,
              cooldown: BarcodeScanCooldown(now: () => now),
              scannerBuilder: (context, onRawValue) {
                emitFromCamera = onRawValue;
                return const Center(child: Text('MockCamera'));
              },
            ),
          ),
        ),
      );

      emitFromCamera('86901234');
      await tester.pump();

      expect(scanned, ['86901234']);
      expect(
        platformCalls.where((c) => c.method == 'HapticFeedback.vibrate'),
        hasLength(1),
      );
      expect(
        platformCalls.where((c) => c.method == 'SystemSound.play'),
        hasLength(1),
      );

      // Cooldown-suppressed duplicate should not emit extra feedback.
      emitFromCamera('86901234');
      await tester.pump();

      expect(scanned, ['86901234']);
      expect(
        platformCalls.where((c) => c.method == 'HapticFeedback.vibrate'),
        hasLength(1),
      );
      expect(
        platformCalls.where((c) => c.method == 'SystemSound.play'),
        hasLength(1),
      );
    });
  });
}
