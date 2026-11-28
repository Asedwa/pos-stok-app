import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_stok_app/core/barcode/hardware_barcode_buffer.dart';
import 'package:pos_stok_app/core/sound/barcode_beep_service.dart';

/// Enforces a minimum cooldown per barcode so holding a barcode in front of a
/// camera does not trigger duplicate scans every frame.
class BarcodeScanCooldown {
  BarcodeScanCooldown({
    this.cooldown = const Duration(milliseconds: 1500),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Minimum interval required before emitting the same barcode again.
  final Duration cooldown;
  final DateTime Function() _now;
  final Map<String, DateTime> _lastScannedAt = {};

  /// Returns `true` and records the scan time if [barcode] may be emitted now.
  bool shouldEmit(String barcode) {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final current = _now();
    final previous = _lastScannedAt[trimmed];
    if (previous != null && current.difference(previous) < cooldown) {
      return false;
    }
    _lastScannedAt[trimmed] = current;
    return true;
  }

  /// Clears all recorded scan timestamps.
  void reset() => _lastScannedAt.clear();
}

/// Listens to global [HardwareKeyboard] key-down events and forwards rapid
/// HID barcode scanner bursts to [onBarcodeScanned].
///
/// Keystrokes while an [EditableText] (such as a [TextField]) holds focus are
/// ignored so normal manual typing and Enter submission do not double-fire.
class HardwareBarcodeListener extends StatefulWidget {
  const HardwareBarcodeListener({
    super.key,
    required this.onBarcodeScanned,
    required this.child,
    this.enabled = true,
    this.buffer,
    this.now,
  });

  /// Invoked when a complete rapid barcode burst ends with Enter.
  final ValueChanged<String> onBarcodeScanned;

  /// Descendant subtree wrapped by this listener.
  final Widget child;

  /// Whether keyboard-wedge listening is active.
  final bool enabled;

  /// Optional custom [HardwareBarcodeBuffer] (useful for testing).
  final HardwareBarcodeBuffer? buffer;

  /// Optional clock override for deterministic tests.
  final DateTime Function()? now;

  @override
  State<HardwareBarcodeListener> createState() =>
      _HardwareBarcodeListenerState();
}

class _HardwareBarcodeListenerState extends State<HardwareBarcodeListener> {
  late HardwareBarcodeBuffer _buffer;
  KeyEvent? _consumedEnterDownEvent;
  LogicalKeyboardKey? _consumedEnterKey;

  DateTime Function() get _now => widget.now ?? DateTime.now;

  @override
  void initState() {
    super.initState();
    _buffer = widget.buffer ?? HardwareBarcodeBuffer();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyFocusKeyEvent);
  }

  @override
  void didUpdateWidget(covariant HardwareBarcodeListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.buffer != oldWidget.buffer) {
      _buffer = widget.buffer ?? HardwareBarcodeBuffer();
    }
    if (!widget.enabled && oldWidget.enabled) {
      _buffer.reset();
      _consumedEnterDownEvent = null;
      _consumedEnterKey = null;
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyFocusKeyEvent);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _hasEditableTextFocus() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) {
      return false;
    }
    if (context.widget is EditableText) {
      return true;
    }
    return context.findAncestorStateOfType<EditableTextState>() != null ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _isEnterKey(KeyDownEvent event) {
    return event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.character == '\n' ||
        event.character == '\r';
  }

  String? _printableCharacter(KeyDownEvent event) {
    final char = event.character;
    if (char == null || char.isEmpty) {
      return null;
    }
    if (char.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f)) {
      return null;
    }
    return char;
  }

  KeyEventResult _handleEarlyFocusKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent && identical(event, _consumedEnterDownEvent)) {
      _consumedEnterDownEvent = null;
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent &&
        _consumedEnterKey != null &&
        event.logicalKey == _consumedEnterKey) {
      _consumedEnterKey = null;
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!widget.enabled) {
      return false;
    }
    if (event is KeyUpEvent &&
        _consumedEnterKey != null &&
        event.logicalKey == _consumedEnterKey) {
      return true;
    }
    if (event is! KeyDownEvent) {
      return false;
    }
    _consumedEnterDownEvent = null;
    _consumedEnterKey = null;
    if (_hasEditableTextFocus()) {
      return false;
    }

    final isEnter = _isEnterKey(event);
    final character = isEnter ? null : _printableCharacter(event);
    if (!isEnter && character == null) {
      return false;
    }

    final scanned = _buffer.handleKey(
      character: character,
      isEnter: isEnter,
      timestamp: _now(),
    );
    if (scanned != null) {
      if (FocusManager.instance.primaryFocus != null) {
        _consumedEnterDownEvent = event;
        _consumedEnterKey = event.logicalKey;
      }
      unawaited(BarcodeBeepService.instance.playBeep());
      widget.onBarcodeScanned(scanned);
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}

/// Collapsible camera barcode scanner panel for Android devices, enforcing a
/// 1.5-second per-barcode cooldown to prevent rapid duplicate additions.
class CollapsibleCameraScanner extends StatefulWidget {
  const CollapsibleCameraScanner({
    super.key,
    required this.onBarcodeScanned,
    this.initiallyExpanded = false,
    this.cooldown,
    this.scannerBuilder,
  });

  /// Called when a barcode is detected and passes the cooldown check.
  final ValueChanged<String> onBarcodeScanned;

  /// Whether the camera preview starts expanded.
  final bool initiallyExpanded;

  /// Optional custom [BarcodeScanCooldown] (defaults to 1.5 seconds).
  final BarcodeScanCooldown? cooldown;

  /// Optional builder override to substitute the live [MobileScanner] in tests.
  final Widget Function(BuildContext context, ValueChanged<String> onRawValue)?
      scannerBuilder;

  @override
  State<CollapsibleCameraScanner> createState() =>
      _CollapsibleCameraScannerState();
}

class _CollapsibleCameraScannerState extends State<CollapsibleCameraScanner> {
  late bool _isExpanded;
  late BarcodeScanCooldown _cooldown;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.initiallyExpanded;
    _cooldown = widget.cooldown ?? BarcodeScanCooldown();
  }

  @override
  void didUpdateWidget(covariant CollapsibleCameraScanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cooldown != oldWidget.cooldown) {
      _cooldown = widget.cooldown ?? BarcodeScanCooldown();
    }
  }

  void _handleRawBarcode(String? rawValue) {
    final trimmed = rawValue?.trim() ?? '';
    if (trimmed.isEmpty) {
      return;
    }
    if (_cooldown.shouldEmit(trimmed)) {
      unawaited(BarcodeBeepService.instance.playBeep());
      widget.onBarcodeScanned(trimmed);
    }
  }

  void _handleCapture(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      _handleRawBarcode(barcode.rawValue);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () {
              setState(() {
                _isExpanded = !_isExpanded;
              });
            },
            icon: Icon(
              _isExpanded ? Icons.videocam_off_outlined : Icons.qr_code_scanner,
            ),
            label: Text(
              _isExpanded ? 'Kamerayı Kapat' : 'Kamerayla Barkod Tara',
            ),
          ),
        ),
        if (_isExpanded) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 200,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black,
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: widget.scannerBuilder != null
                    ? widget.scannerBuilder!(
                        context,
                        (raw) => _handleRawBarcode(raw),
                      )
                    : MobileScanner(
                        onDetect: _handleCapture,
                        errorBuilder: (context, error) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                'Kamera açılamadı (${error.errorCode.name}). '
                                'Lütfen kamera iznini kontrol edin.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: theme.colorScheme.onError,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Modal camera barcode scanner dialog that captures a single barcode,
/// plays the POS beep sound, and pops with the scanned barcode string.
class CameraBarcodeScanDialog extends StatefulWidget {
  const CameraBarcodeScanDialog({
    super.key,
    this.scannerBuilder,
  });

  /// Optional test seam to substitute the live [MobileScanner].
  final Widget Function(BuildContext context, ValueChanged<String> onRawValue)?
      scannerBuilder;

  @override
  State<CameraBarcodeScanDialog> createState() =>
      _CameraBarcodeScanDialogState();
}

class _CameraBarcodeScanDialogState extends State<CameraBarcodeScanDialog> {
  bool _hasCaptured = false;

  void _handleRawValue(String? rawValue) {
    if (_hasCaptured || !mounted) return;
    final trimmed = rawValue?.trim() ?? '';
    if (trimmed.isEmpty) return;
    _hasCaptured = true;
    unawaited(BarcodeBeepService.instance.playBeep());
    Navigator.of(context).pop(trimmed);
  }

  void _handleCapture(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      _handleRawValue(barcode.rawValue);
      if (_hasCaptured) return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_scanner),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Barkod Okut',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Kapat',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 260,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black,
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: widget.scannerBuilder != null
                        ? widget.scannerBuilder!(
                            context,
                            (raw) => _handleRawValue(raw),
                          )
                        : MobileScanner(
                            onDetect: _handleCapture,
                            errorBuilder: (context, error) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Text(
                                    'Kamera açılamadı (${error.errorCode.name}). '
                                    'Lütfen kamera iznini kontrol edin.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('İptal'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
