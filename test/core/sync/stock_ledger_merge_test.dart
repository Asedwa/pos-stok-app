import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/storage/local_storage_repositories.dart';
import 'package:pos_stok_app/core/sync/sync_package.dart';
import 'package:pos_stok_app/features/sales/domain/sale.dart';
import 'package:pos_stok_app/features/stock/domain/product.dart';

void main() {
  late Directory dir;
  late DateTime now;
  late LocalStorageEngine pc;
  late LocalStorageEngine phone;

  LocalStorageEngine engine(String name) => LocalStorageEngine(
        storageFile: File('${dir.path}/$name.json'),
        now: () => now,
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos_ledger_');
    now = DateTime(2026, 12, 1);
    pc = engine('pc');
    phone = engine('phone');
  });
  tearDown(() => dir.delete(recursive: true));

  Product product({String barcode = '1', int stock = 10, double price = 10}) =>
      Product(
        barcode: barcode,
        name: 'Su',
        purchasePrice: 5,
        salePrice: price,
        stockQuantity: stock,
        createdAt: now,
        updatedAt: now,
      );

  Future<void> sell(LocalStorageEngine e, int qty, {String barcode = '1'}) =>
      e.recordSale(
        items: [
          CartItem(barcode: barcode, name: 'Su', unitPrice: 10, quantity: qty),
        ],
        devicePlatform: 'test',
      );

  Future<SyncMergeResult> pull(LocalStorageEngine to, LocalStorageEngine from) =>
      mergeSyncPackageIntoLocal(
        engine: to,
        incoming: SyncPackage.fromJsonString(
          SyncPackage.fromEngine(
            from,
            exportedAt: now,
            devicePlatform: 'test',
          ).toJsonString(),
        ),
      );

  Future<void> syncBoth() async {
    await pull(pc, phone);
    await pull(phone, pc);
  }

  int? stock(LocalStorageEngine e, [String b = '1']) =>
      e.getProduct(b)?.stockQuantity;

  void tick() => now = now.add(const Duration(hours: 1));

  test('restock on PC followed by a phone sale reaches the same stock',
      () async {
    await pc.upsertProduct(product());
    await syncBoth();
    tick();
    await pc.upsertProduct(product(stock: 30));
    tick();
    await sell(phone, 1);
    await syncBoth();
    expect((stock(pc), stock(phone)), (29, 29));
    expect((await pull(pc, phone)).hasChanges, isFalse);
  });

  test('restocks on both devices are both counted', () async {
    await pc.upsertProduct(product());
    await syncBoth();
    tick();
    await pc.adjustStock('1', 5);
    await phone.adjustStock('1', 10);
    await syncBoth();
    expect((stock(pc), stock(phone)), (25, 25));
  });

  test('simultaneous sales on two devices are both counted', () async {
    await pc.upsertProduct(product());
    await syncBoth();
    await sell(pc, 1);
    await sell(phone, 2);
    await syncBoth();
    expect((stock(pc), stock(phone)), (7, 7));
    expect(pc.currentSales(), hasLength(2));
  });

  test('deleted product stays deleted on both devices', () async {
    await pc.upsertProduct(product());
    await syncBoth();
    tick();
    await pc.deleteProduct('1');
    await pull(pc, phone);
    expect(stock(pc), isNull);
    final result = await pull(phone, pc);
    expect(stock(phone), isNull);
    expect(result.removedProducts, 1);
  });

  test('re-created product starts from the entered stock', () async {
    await pc.upsertProduct(product());
    await sell(pc, 3);
    await syncBoth();
    tick();
    await pc.deleteProduct('1');
    tick();
    await pc.upsertProduct(product(stock: 50));
    await syncBoth();
    expect((stock(pc), stock(phone)), (50, 50));
  });

  test('price edit does not undo a sale made elsewhere', () async {
    await pc.upsertProduct(product());
    await syncBoth();
    tick();
    await sell(phone, 4);
    tick();
    await pc.upsertProduct(product(price: 12));
    await syncBoth();
    expect((stock(pc), stock(phone)), (6, 6));
    expect(phone.getProduct('1')?.salePrice, 12);
  });

  test('devices whose version 1 stocks drifted apart agree after migration',
      () async {
    String v1(int stock, String updated, {bool sale = false}) => jsonEncode({
          'schemaVersion': 1,
          'products': [
            {
              ...product().toMap(),
              'stockQuantity': stock,
              'updatedAt': updated,
            },
          ],
          'sales': [
            if (sale)
              {
                'id': 'phone-sale',
                'items': [
                  {'barcode': '1', 'name': 'Su', 'unitPrice': 10, 'quantity': 1},
                ],
                'totalAmount': 10,
                'devicePlatform': 'android',
                'createdAt': '2026-12-03T00:00:00.000',
              },
          ],
        });
    await pc.storageFile.writeAsString(v1(30, '2026-12-02T00:00:00.000'));
    await phone.storageFile
        .writeAsString(v1(9, '2026-12-03T00:00:00.000', sale: true));
    await pc.load();
    await phone.load();
    await syncBoth();
    expect((stock(pc), stock(phone)), (29, 29));
  });

  test('random activity always converges, in any merge order', () async {
    final random = Random(7);
    final third = engine('third');
    final all = [pc, phone, third];
    for (var step = 0; step < 300; step++) {
      now = now.add(Duration(minutes: random.nextInt(3)));
      final e = all[random.nextInt(3)];
      final b = '${random.nextInt(4)}';
      switch (random.nextInt(6)) {
        case 0:
          await e.upsertProduct(
            product(
              barcode: b,
              stock: random.nextInt(50),
              price: random.nextInt(9) + 1,
            ),
          );
        case 1:
          await e.adjustStock(b, random.nextInt(9) - 2);
        case 2:
          await e.deleteProduct(b);
        case 3:
          await pull(e, all[random.nextInt(3)]);
        default:
          await sell(e, 1 + random.nextInt(3), barcode: b);
      }
    }
    for (var round = 0; round < 2; round++) {
      for (final a in all) {
        for (final b in all) {
          if (!identical(a, b)) await pull(a, b);
        }
      }
    }
    final expected = {
      for (final p in pc.currentProducts()) p.barcode: p.toMap(),
    };
    for (final e in [phone, third]) {
      expect(
        {for (final p in e.currentProducts()) p.barcode: p.toMap()},
        expected,
      );
      expect(e.currentSales().length, pc.currentSales().length);
    }
  });
}
