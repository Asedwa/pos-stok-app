import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

/// Plays a crisp POS-style beep sound and haptic feedback whenever a barcode
/// is scanned (camera or USB/Bluetooth hardware scanner) on Android & Windows.
class BarcodeBeepService {
  BarcodeBeepService({AudioPlayer? player}) : _injectedPlayer = player;

  static BarcodeBeepService instance = BarcodeBeepService();

  final AudioPlayer? _injectedPlayer;
  AudioPlayer? _lazyPlayer;
  bool _audioUnavailable = false;

  AudioPlayer? _getPlayer() {
    if (_audioUnavailable) return null;
    if (_injectedPlayer != null) return _injectedPlayer;
    try {
      _lazyPlayer ??= AudioPlayer(playerId: 'pos_barcode_beep');
      return _lazyPlayer;
    } on Object {
      _audioUnavailable = true;
      return null;
    }
  }

  /// Plays the bundled `assets/sounds/beep.wav` tone along with haptic feedback.
  ///
  /// Safe to call in headless/test environments where audio channels are absent.
  Future<void> playBeep() async {
    unawaited(HapticFeedback.mediumImpact().catchError((_) {}));
    unawaited(SystemSound.play(SystemSoundType.click).catchError((_) {}));

    final player = _getPlayer();
    if (player == null) return;
    try {
      await player.stop();
      await player.play(
        AssetSource('sounds/beep.wav'),
        mode: PlayerMode.lowLatency,
      );
    } on MissingPluginException {
      _audioUnavailable = true;
    } on Object {
      // Never disrupt barcode scanning if audio playback fails on a device.
    }
  }
}
