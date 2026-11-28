import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/barcode/hardware_barcode_buffer.dart';

void main() {
  group('HardwareBarcodeBuffer', () {
    test('rapid HID burst followed by Enter emits barcode and clears buffer', () {
      final buffer = HardwareBarcodeBuffer();
      var time = DateTime(2026, 11, 28, 12, 0, 0);
      const code = '8690123456789';

      for (final char in code.split('')) {
        final result = buffer.handleKey(
          character: char,
          isEnter: false,
          timestamp: time,
        );
        expect(result, isNull);
        time = time.add(const Duration(milliseconds: 10));
      }

      final emitted = buffer.handleKey(
        character: null,
        isEnter: true,
        timestamp: time,
      );
      expect(emitted, code);

      // Buffer must be cleared after emission.
      final afterClear = buffer.handleKey(
        character: null,
        isEnter: true,
        timestamp: time.add(const Duration(milliseconds: 10)),
      );
      expect(afterClear, isNull);
    });

    test('slow human typing (200ms apart) resets buffer so Enter returns null', () {
      final buffer = HardwareBarcodeBuffer();
      var time = DateTime(2026, 11, 28, 12, 0, 0);

      for (final char in '86901234'.split('')) {
        expect(
          buffer.handleKey(
            character: char,
            isEnter: false,
            timestamp: time,
          ),
          isNull,
        );
        time = time.add(const Duration(milliseconds: 200));
      }

      final emitted = buffer.handleKey(
        character: null,
        isEnter: true,
        timestamp: time,
      );
      expect(emitted, isNull);
    });

    test('stale delay before Enter discards buffered partial barcode', () {
      final buffer = HardwareBarcodeBuffer();
      var time = DateTime(2026, 11, 28, 12, 0, 0);

      for (final char in '869012'.split('')) {
        buffer.handleKey(
          character: char,
          isEnter: false,
          timestamp: time,
        );
        time = time.add(const Duration(milliseconds: 10));
      }

      // Delay exceeds default maxInterKeyDelay (80ms) before Enter arrives.
      final emitted = buffer.handleKey(
        character: null,
        isEnter: true,
        timestamp: time.add(const Duration(milliseconds: 150)),
      );
      expect(emitted, isNull);
    });

    test('empty Enter or burst shorter than minLength returns null', () {
      final buffer = HardwareBarcodeBuffer();
      final base = DateTime(2026, 11, 28, 12, 0, 0);

      expect(
        buffer.handleKey(character: null, isEnter: true, timestamp: base),
        isNull,
      );

      buffer.handleKey(
        character: '1',
        isEnter: false,
        timestamp: base.add(const Duration(milliseconds: 200)),
      );
      buffer.handleKey(
        character: '2',
        isEnter: false,
        timestamp: base.add(const Duration(milliseconds: 210)),
      );
      expect(
        buffer.handleKey(
          character: null,
          isEnter: true,
          timestamp: base.add(const Duration(milliseconds: 220)),
        ),
        isNull,
      );
    });

    test('two consecutive rapid scans emit both barcodes independently', () {
      final buffer = HardwareBarcodeBuffer();
      var time = DateTime(2026, 11, 28, 12, 0, 0);

      String? scan(String code) {
        for (final char in code.split('')) {
          expect(
            buffer.handleKey(
              character: char,
              isEnter: false,
              timestamp: time,
            ),
            isNull,
          );
          time = time.add(const Duration(milliseconds: 10));
        }
        final emitted = buffer.handleKey(
          character: null,
          isEnter: true,
          timestamp: time,
        );
        time = time.add(const Duration(milliseconds: 10));
        return emitted;
      }

      expect(scan('8690123456789'), '8690123456789');
      expect(scan('12345678'), '12345678');
    });

    test('ignores null/empty non-enter keys, trims whitespace, and supports reset', () {
      final buffer = HardwareBarcodeBuffer();
      var time = DateTime(2026, 11, 28, 12, 0, 0);

      buffer.handleKey(character: null, isEnter: false, timestamp: time);
      time = time.add(const Duration(milliseconds: 5));
      buffer.handleKey(character: '', isEnter: false, timestamp: time);
      time = time.add(const Duration(milliseconds: 5));
      for (final char in ' 8690 '.split('')) {
        buffer.handleKey(character: char, isEnter: false, timestamp: time);
        time = time.add(const Duration(milliseconds: 10));
      }
      expect(
        buffer.handleKey(character: '\n', isEnter: true, timestamp: time),
        '8690',
      );

      // Verify explicit reset discards in-progress scan.
      time = time.add(const Duration(milliseconds: 10));
      for (final char in '9988'.split('')) {
        buffer.handleKey(character: char, isEnter: false, timestamp: time);
        time = time.add(const Duration(milliseconds: 10));
      }
      buffer.reset();
      expect(
        buffer.handleKey(character: null, isEnter: true, timestamp: time),
        isNull,
      );
    });
  });
}
