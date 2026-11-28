/// Buffers rapid keyboard-wedge (HID) barcode scanner keystrokes and emits a
/// complete barcode when terminated by Enter within [maxInterKeyDelay].
class HardwareBarcodeBuffer {
  HardwareBarcodeBuffer({
    this.maxInterKeyDelay = const Duration(milliseconds: 80),
    this.minLength = 4,
  });

  /// Maximum allowed delay between consecutive scanner keystrokes.
  final Duration maxInterKeyDelay;

  /// Minimum trimmed barcode length required to emit on Enter.
  final int minLength;

  final StringBuffer _buffer = StringBuffer();
  DateTime? _lastKeyTime;

  /// Processes a single key event and returns the scanned barcode if [isEnter]
  /// completes a valid rapid burst, or `null` otherwise.
  String? handleKey({
    required String? character,
    required bool isEnter,
    required DateTime timestamp,
  }) {
    if (_lastKeyTime != null &&
        timestamp.difference(_lastKeyTime!) > maxInterKeyDelay) {
      reset();
    }

    if (isEnter) {
      final result = _buffer.toString().trim();
      reset();
      if (result.isNotEmpty && result.length >= minLength) {
        return result;
      }
      return null;
    }

    if (character == null || character.isEmpty) {
      return null;
    }

    _buffer.write(character);
    _lastKeyTime = timestamp;
    return null;
  }

  /// Clears any buffered characters and resets the inter-key timestamp.
  void reset() {
    _buffer.clear();
    _lastKeyTime = null;
  }
}
