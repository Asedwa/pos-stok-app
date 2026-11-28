import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/sync_package.dart';
import 'package:share_plus/share_plus.dart';

/// Platform file export & import helper for transferring [SyncPackage] JSON
/// files between Android and Windows devices.
class SyncFileTransferService {
  const SyncFileTransferService();

  /// Exports all products and sales from [engine] into a `.json` file.
  ///
  /// On Windows/desktop opens a native Save As dialog; on Android writes to
  /// temporary storage and invokes the system Share sheet so the user can send
  /// the file to their PC (WhatsApp, Bluetooth, Drive, Downloads, etc.).
  ///
  /// Returns the exported file path/URI, or `null` if the user cancelled saving.
  Future<String?> exportLocalData({
    required LocalStorageEngine engine,
    required String devicePlatform,
  }) async {
    final now = DateTime.now();
    final package = SyncPackage(
      exportedAt: now,
      devicePlatform: devicePlatform,
      products: engine.currentProducts(),
      sales: engine.currentSales(),
    );
    final jsonContent = package.toJsonString();
    final bytes = Uint8List.fromList(utf8.encode(jsonContent));
    final fileName = _buildFileName(now);

    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Senkronizasyon Dosyasını Kaydet',
        fileName: fileName,
        bytes: bytes,
      );
      return savedUri?.toString();
    }

    // Android / mobile: write to temp dir and open system share sheet.
    final tempDir = await getTemporaryDirectory();
    final exportFile = File('${tempDir.path}/$fileName');
    await exportFile.writeAsBytes(bytes, flush: true);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(exportFile.path, mimeType: 'application/json')],
        subject: 'POS & Stok Aktarım Dosyası',
        text:
            'POS & Stok Uygulaması aktarım dosyası (${package.products.length} ürün, ${package.sales.length} satış).',
      ),
    );
    return exportFile.path;
  }

  /// Opens a `.json` file picker and merges the selected [SyncPackage] into
  /// [engine]. Returns `null` if the user cancelled file selection.
  Future<SyncMergeResult?> importIntoLocal({
    required LocalStorageEngine engine,
  }) async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Senkronizasyon Dosyası Seç (.json)',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (files.isEmpty) {
      return null;
    }

    final file = files.first;
    final bytes = await file.readAsBytes();
    final rawJson = utf8.decode(bytes);

    final package = SyncPackage.fromJsonString(rawJson);
    return mergeSyncPackageIntoLocal(engine: engine, incoming: package);
  }

  static String _buildFileName(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'pos_stok_aktarim_${dt.year}${two(dt.month)}${two(dt.day)}_${two(dt.hour)}${two(dt.minute)}.json';
  }
}
