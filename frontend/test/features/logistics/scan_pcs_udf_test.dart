import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:enterprise_auth_mobile/core/network_service.dart';
import 'package:enterprise_auth_mobile/core/secure_storage_service.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/local/local_database_helper.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/repositories/delivery_repository.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/widgets/scan_item_card.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/widgets/scan_pcs_udf_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

/// In-memory fake sqflite [Database] for testing schema migrations,
/// inserts, queries, and sync payload generation without requiring native FFI.
class FakeSqfliteDatabase implements Database {
  final List<String> executedSql = [];
  final List<Map<String, dynamic>> tblScansRows = [];
  final List<Map<String, dynamic>> tblOfflineAuditRows = [];
  bool hasPcsColumnInPragma = false;
  int _nextId = 1;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    executedSql.add(sql);
    if (sql.contains('ALTER TABLE ${LocalDatabaseHelper.tableScans}') &&
        sql.contains('ADD COLUMN ${LocalDatabaseHelper.columnPcs}')) {
      hasPcsColumnInPragma = true;
    }
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql == 'PRAGMA table_info(${LocalDatabaseHelper.tableScans})') {
      return [
        {'name': LocalDatabaseHelper.columnId},
        {'name': LocalDatabaseHelper.columnSoNumber},
        {'name': LocalDatabaseHelper.columnProductCode},
        {'name': LocalDatabaseHelper.columnQuantity},
        if (hasPcsColumnInPragma) {'name': LocalDatabaseHelper.columnPcs},
      ];
    }
    return [];
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final id = _nextId++;
    final row = Map<String, dynamic>.from(values)..['id'] = id;
    if (table == LocalDatabaseHelper.tableScans) {
      tblScansRows.add(row);
    } else if (table == LocalDatabaseHelper.tableOfflineAuditLogs) {
      tblOfflineAuditRows.add(row);
    }
    return id;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table == LocalDatabaseHelper.tableScans) {
      if (where != null &&
          where.contains(LocalDatabaseHelper.columnSoNumber) &&
          whereArgs != null &&
          whereArgs.length >= 2) {
        return tblScansRows
            .where((r) =>
                r[LocalDatabaseHelper.columnSoNumber] == whereArgs[0] &&
                r[LocalDatabaseHelper.columnProductCode] == whereArgs[1])
            .map((r) => Map<String, Object?>.from(r))
            .toList();
      }
      if (where != null &&
          where.contains('${LocalDatabaseHelper.columnIsSynced} = ?') &&
          whereArgs != null &&
          whereArgs.isNotEmpty) {
        return tblScansRows
            .where((r) => r[LocalDatabaseHelper.columnIsSynced] == whereArgs[0])
            .map((r) => Map<String, Object?>.from(r))
            .toList();
      }
      return tblScansRows.map((r) => Map<String, Object?>.from(r)).toList();
    }
    return [];
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CapturingHttpAdapter implements HttpClientAdapter {
  RequestOptions? lastRequest;
  dynamic lastData;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    lastData = options.data;
    if (options.path.contains('Logistics/production-scans')) {
      return ResponseBody.fromString(
        jsonEncode([]),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(1),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubSecureStorageService extends SecureStorageService {
  @override
  Future<String?> getToken() async => 'OFFLINE_SESSION_test';

  @override
  Future<String?> getSchema() async => 'INLDRYRUN';
}

void main() {
  group('Option A: Multiple Scans (Multiplier Mode) auto-pcs expansion', () {
    test('expands x = 5 into 5 independent rows with pcs = 1 each (SUM = 5)', () {
      int seq = 0;
      final template = {
        'barcode': '2100123005001',
        'productCode': 'ITEM-001',
        'scannedQty': 1.5,
        'manufacturedQty': 1.5,
        'weight': 1.5,
        'unit': 'KG',
        'lot': 'LOT-261217',
        'locationCode': 'IPLCH',
      };

      final expanded = expandMultipliedScansWithPcs(
        template,
        5,
        syncIdGenerator: () => 'sync-${++seq}',
      );

      expect(expanded.length, 5);
      final totalPcs = expanded.fold<int>(0, (sum, r) => sum + (r['pcs'] as int));
      expect(totalPcs, 5);

      final syncIds = expanded.map((r) => r['syncId']).toSet();
      expect(syncIds.length, 5);

      for (final row in expanded) {
        expect(row['pcs'], 1);
        expect(row['barcode'], '2100123005001');
        expect(row['manufacturedQty'], 1.5);
        expect(row['lot'], 'LOT-261217');
      }

      // Original template must not be mutated
      expect(template.containsKey('pcs'), isFalse);
      expect(template.containsKey('syncId'), isFalse);
    });

    test('returns empty list for zero or negative multiplier counts', () {
      final template = {'barcode': '123', 'productCode': 'ITEM-001'};
      expect(
        expandMultipliedScansWithPcs(template, 0, syncIdGenerator: () => 'id'),
        isEmpty,
      );
      expect(
        expandMultipliedScansWithPcs(template, -4, syncIdGenerator: () => 'id'),
        isEmpty,
      );
    });
  });

  group('SQLite tbl_scans v66 schema & migration', () {
    late FakeSqfliteDatabase fakeDb;

    setUp(() {
      fakeDb = FakeSqfliteDatabase();
      LocalDatabaseHelper.setTestDatabase(fakeDb);
    });

    tearDown(() {
      LocalDatabaseHelper.setTestDatabase(null);
    });

    test('fresh v66 CREATE TABLE tbl_scans includes pcs INTEGER NOT NULL DEFAULT 0', () async {
      await LocalDatabaseHelper.instance.runOnCreateForTest(fakeDb, 66);

      final createScansSql = fakeDb.executedSql.firstWhere(
        (sql) => sql.contains('CREATE TABLE IF NOT EXISTS ${LocalDatabaseHelper.tableScans}'),
      );
      expect(createScansSql, contains('${LocalDatabaseHelper.columnPcs} INTEGER NOT NULL DEFAULT 0'));
    });

    test('upgrade v65 -> v66 adds pcs column once and is idempotent', () async {
      fakeDb.hasPcsColumnInPragma = false;
      await LocalDatabaseHelper.instance.runOnUpgradeForTest(fakeDb, 65, 66);

      final alterCalls = fakeDb.executedSql
          .where((s) => s.contains('ALTER TABLE ${LocalDatabaseHelper.tableScans} ADD COLUMN ${LocalDatabaseHelper.columnPcs}'))
          .toList();
      expect(alterCalls.length, 1);

      // Re-running upgrade when pcs already exists should not issue a second ALTER TABLE
      await LocalDatabaseHelper.instance.runOnUpgradeForTest(fakeDb, 65, 66);
      final alterCallsAfterRetry = fakeDb.executedSql
          .where((s) => s.contains('ALTER TABLE ${LocalDatabaseHelper.tableScans} ADD COLUMN ${LocalDatabaseHelper.columnPcs}'))
          .toList();
      expect(alterCallsAfterRetry.length, 1);
    });

    test('insertScan persists pcs in tbl_scans and offline audit payload', () async {
      await LocalDatabaseHelper.instance.insertScan({
        LocalDatabaseHelper.columnSoNumber: 'SO-100',
        LocalDatabaseHelper.columnProductCode: 'SKU-42',
        LocalDatabaseHelper.columnQuantity: 2.5,
        LocalDatabaseHelper.columnManufacturedQuantity: 2.5,
        LocalDatabaseHelper.columnEaQuantity: 0.0,
        LocalDatabaseHelper.columnPcs: 6,
        LocalDatabaseHelper.columnBarcode: 'BAR-001',
        LocalDatabaseHelper.columnSyncId: 'sync-abc',
        LocalDatabaseHelper.columnTimestamp: '2026-12-17T10:00:00Z',
        LocalDatabaseHelper.columnIsSynced: 0,
      });

      expect(fakeDb.tblScansRows.length, 1);
      expect(fakeDb.tblScansRows.first[LocalDatabaseHelper.columnPcs], 6);

      expect(fakeDb.tblOfflineAuditRows.length, 1);
      final auditPayload = jsonDecode(
        fakeDb.tblOfflineAuditRows.first['payload'] as String,
      ) as Map<String, dynamic>;
      expect(auditPayload['pcs'], 6);
    });
  });

  group('DeliveryRepository pcs persistence, history merge & Sync/push payload', () {
    late FakeSqfliteDatabase fakeDb;
    late _CapturingHttpAdapter httpAdapter;
    late DeliveryRepository repo;

    setUp(() {
      fakeDb = FakeSqfliteDatabase();
      LocalDatabaseHelper.setTestDatabase(fakeDb);
      httpAdapter = _CapturingHttpAdapter();
      final storage = _StubSecureStorageService();
      final network = NetworkService(storageService: storage);
      network.dio.httpClientAdapter = httpAdapter;
      repo = DeliveryRepository(
        networkService: network,
        storageService: storage,
      );
    });

    tearDown(() {
      LocalDatabaseHelper.setTestDatabase(null);
    });

    test('saveProductionScansBatch writes pcs for single and multiplied scans and merges in history', () async {
      int multSeq = 0;
      final multiplied = expandMultipliedScansWithPcs(
        {
          'soNumber': 'SO-200',
          'productCode': 'SKU-99',
          'scannedQty': 1.25,
          'manufacturedQty': 1.25,
          'weight': 1.25,
          'unit': 'KG',
          'status': 'A',
          'locationCode': 'IPLCH',
          'siteId': 'IPL',
          'lot': 'LOT-1',
          'barcode': 'BC-99',
          'timestamp': '2026-12-17T10:05:00Z',
        },
        3,
        syncIdGenerator: () => 'mult-${++multSeq}',
      );

      final singleWithCustomPcs = {
        'soNumber': 'SO-200',
        'productCode': 'SKU-99',
        'scannedQty': 3.0,
        'manufacturedQty': 3.0,
        'weight': 3.0,
        'pcs': 8,
        'unit': 'KG',
        'status': 'A',
        'locationCode': 'IPLCH',
        'siteId': 'IPL',
        'lot': 'LOT-1',
        'barcode': 'BC-100',
        'syncId': 'single-1',
        'timestamp': '2026-12-17T10:06:00Z',
      };

      await repo.saveProductionScansBatch([...multiplied, singleWithCustomPcs]);

      expect(fakeDb.tblScansRows.length, 4);
      final totalSavedPcs = fakeDb.tblScansRows.fold<int>(
        0,
        (sum, r) => sum + ((r[LocalDatabaseHelper.columnPcs] as num?)?.toInt() ?? 0),
      );
      expect(totalSavedPcs, 11); // 3 * 1 + 8 = 11

      final history = await repo.getProductionScans('SO-200', 'SKU-99');
      expect(history.length, 4);
      final singleHistory = history.firstWhere((h) => h['syncId'] == 'single-1');
      expect(singleHistory['pcs'], 8);
    });

    test('syncScans forwards pcs in outgoing JSON payload', () async {
      await repo.syncScans([
        {
          'soNumber': 'SO-300',
          'productCode': 'SKU-50',
          'quantity': 4.0,
          'manufactured_quantity': 4.0,
          'ea_quantity': 0.0,
          'pcs': 10,
          'timestamp': '2026-12-17T10:10:00Z',
          'site': 'IPL',
          'lot': 'LOT-X',
        },
      ]);

      expect(httpAdapter.lastRequest?.path, 'Logistics/sync-scans');
      final sentList = httpAdapter.lastData as List;
      expect(sentList.length, 1);
      expect((sentList.first as Map)['pcs'], 10);
    });
  });

  group('Widget tests: ScanPcsUdfDialog & ScanItemCard', () {
    testWidgets('showScanPcsUdfDialog returns default 1 on immediate CONFIRM', (tester) async {
      int? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showScanPcsUdfDialog(
                    context: context,
                    barcode: '2100123005001',
                    productCode: 'ITEM-001',
                    weightKg: 2.350,
                    focusDelay: Duration.zero,
                  );
                },
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      expect(find.text('Enter Pieces (PCS)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('scan_pcs_udf_confirm')));
      await tester.pumpAndSettle();

      expect(dialogResult, 1);
    });

    testWidgets('showScanPcsUdfDialog validates invalid/zero input and returns entered pcs', (tester) async {
      int? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showScanPcsUdfDialog(
                    context: context,
                    barcode: '2100123005001',
                    productCode: 'ITEM-001',
                    weightKg: 5.0,
                    focusDelay: Duration.zero,
                  );
                },
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      // Invalid value '0' keeps dialog open with inline validation error
      await tester.enterText(find.byKey(const Key('scan_pcs_udf_input')), '0');
      await tester.tap(find.byKey(const Key('scan_pcs_udf_confirm')));
      await tester.pumpAndSettle();

      expect(find.text('Please enter a valid number of pcs (> 0)'), findsOneWidget);
      expect(dialogResult, isNull);

      // Valid value '12' closes dialog and returns 12
      await tester.enterText(find.byKey(const Key('scan_pcs_udf_input')), '12');
      await tester.tap(find.byKey(const Key('scan_pcs_udf_confirm')));
      await tester.pumpAndSettle();

      expect(dialogResult, 12);
    });

    testWidgets('showScanPcsUdfDialog returns null on CANCEL', (tester) async {
      int? dialogResult = -1;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showScanPcsUdfDialog(
                    context: context,
                    barcode: '2100123005001',
                    productCode: 'ITEM-001',
                    weightKg: 1.0,
                    focusDelay: Duration.zero,
                  );
                },
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('scan_pcs_udf_cancel')));
      await tester.pumpAndSettle();

      expect(dialogResult, isNull);
    });

    testWidgets('ScanItemCard renders PCS badge only when pcs != 0', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ScanItemCard(
                  lineNumber: 1,
                  unit: 'KG',
                  scan: const {
                    'barcode': 'BC-WITH-PCS',
                    'timestamp': '2026-12-17T10:00:00Z',
                    'manufacturedQty': 2.5,
                    'pcs': 6,
                    'status': 'A',
                  },
                ),
                ScanItemCard(
                  lineNumber: 2,
                  unit: 'KG',
                  scan: const {
                    'barcode': 'BC-NO-PCS',
                    'timestamp': '2026-12-17T10:01:00Z',
                    'manufacturedQty': 1.5,
                    'pcs': 0,
                    'status': 'A',
                  },
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('PCS: 6'), findsOneWidget);
      expect(find.text('PCS: 0'), findsNothing);
    });
  });
}
