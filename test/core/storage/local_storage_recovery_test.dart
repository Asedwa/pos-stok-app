import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

void main() {
  late Directory dir;
  late File file;
  final t = DateTime(2026, 12, 1);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos_recovery_');
    file = File('${dir.path}/data.json');
  });
  tearDown(() => dir.delete(recursive: true));

  Product product(String barcode, {int stock = 10}) => Product(
        barcode: barcode,
        name: 'Ürün $barcode',
        purchasePrice: 5,
        salePrice: 10,
        stockQuantity: stock,
        createdAt: t,
        updatedAt: t,
      );

  Future<LocalStorageEngine> open() async {
    final engine = LocalStorageEngine(storageFile: file, now: () => t);
    await engine.load();
    return engine;
  }

  List<File> quarantined() => dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains('.bozuk-'))
      .toList();

  test('first launch without any file is a clean start', () async {
    final engine = await open();
    expect(engine.loadOutcome, LocalLoadOutcome.ok);
    expect(engine.currentProducts(), isEmpty);
  });

  for (final (label, damage) in <(String, String Function(String))>[
    ('truncated', (s) => s.substring(0, s.length ~/ 2)),
    ('zero-length', (_) => ''),
  ]) {
    test('$label file is recovered from the backup and kept aside', () async {
      final first = await open();
      await first.upsertProduct(product('1'));
      await first.upsertProduct(product('2'));
      final damaged = damage(await file.readAsString());
      await file.writeAsString(damaged);

      final second = await open();
      expect(second.loadOutcome, LocalLoadOutcome.recoveredFromBackup);
      expect(second.getProduct('1')?.stockQuantity, 10);
      expect(await quarantined().single.readAsString(), damaged);

      await second.upsertProduct(product('3'));
      final third = await open();
      expect(third.loadOutcome, LocalLoadOutcome.ok);
      expect(third.getProduct('1'), isNotNull);
      expect(third.getProduct('3'), isNotNull);
    });
  }

  test('when backup is damaged too, nothing is overwritten and loss is reported',
      () async {
    final first = await open();
    await first.upsertProduct(product('1'));
    await first.upsertProduct(product('2'));
    await file.writeAsString('{bozuk-ana');
    await File('${file.path}.bak').writeAsString('{bozuk-yedek');

    final second = await open();
    expect(second.loadOutcome, LocalLoadOutcome.dataUnreadable);
    await second.upsertProduct(product('3'));
    await second.upsertProduct(product('4'));
    expect(
      quarantined().map((f) => f.readAsStringSync()).toSet(),
      {'{bozuk-ana', '{bozuk-yedek'},
    );
  });

  test('interrupted save (main file missing) loads the finished temp file',
      () async {
    final first = await open();
    await first.upsertProduct(product('1'));
    await first.upsertProduct(product('2'));
    await file.rename('${file.path}.tmp');

    final second = await open();
    expect(second.loadOutcome, LocalLoadOutcome.ok);
    expect(second.getProduct('2'), isNotNull);
  });

  test('overlapping saves never corrupt the file', () async {
    final engine = await open();
    await Future.wait([
      for (var i = 0; i < 40; i++) engine.upsertProduct(product('$i')),
    ]);
    final again = await open();
    expect(again.loadOutcome, LocalLoadOutcome.ok);
    expect(again.currentProducts(), hasLength(40));
  });

  test('version 1 file keeps its stock and sales after migration', () async {
    await file.writeAsString('''
{"schemaVersion":1,
 "products":[${_v1Product(8)}],
 "sales":[{"id":"s1","items":[{"barcode":"1","name":"Su","unitPrice":10,"quantity":2}],
   "totalAmount":20,"devicePlatform":"android","createdAt":"2026-12-02T00:00:00.000"}]}''');
    final engine = await open();
    expect(engine.getProduct('1')?.stockQuantity, 8);
    await engine.recordSale(
      items: const [
        CartItem(barcode: '1', name: 'Su', unitPrice: 10, quantity: 1),
      ],
      devicePlatform: 'windows',
    );
    final again = await open();
    expect(again.getProduct('1')?.stockQuantity, 7);
    expect(again.currentSales(), hasLength(2));
  });
}

String _v1Product(int stock) =>
    '{"barcode":"1","name":"Su","purchasePrice":5,"salePrice":10,'
    '"stockQuantity":$stock,"lowStockThreshold":5,"note":"",'
    '"createdAt":"2026-12-01T00:00:00.000","updatedAt":"2026-12-02T00:00:00.000"}';
