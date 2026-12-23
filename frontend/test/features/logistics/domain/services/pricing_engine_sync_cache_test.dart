import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/local/local_database_helper.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/services/pricing_engine_service.dart';

void main() {
  sqfliteFfiInit();

  late Database db;
  late PricingEngineService engine;

  setUp(() async {
    PricingEngineService.clearCache();
    engine = PricingEngineService();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);

    await db.execute('''
      CREATE TABLE ${LocalDatabaseHelper.tablePriceLists} (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        pliCode TEXT,
        priority INTEGER,
        ruleType INTEGER,
        fld0 TEXT,
        fld1 TEXT,
        matchKey1 TEXT,
        matchKey2 TEXT,
        basePrice REAL,
        discountPct REAL,
        discountAmt REAL,
        reasonType INTEGER DEFAULT 0,
        isQtyBased INTEGER DEFAULT 1,
        minQty REAL DEFAULT 0,
        maxQty REAL DEFAULT 999999,
        validFrom TEXT,
        validTo TEXT,
        focType INTEGER DEFAULT 1,
        focQtyMin REAL DEFAULT 0,
        focQtyBkt REAL DEFAULT 1,
        focAmtMin REAL DEFAULT 0,
        focAmtBkt REAL DEFAULT 0,
        focQty REAL DEFAULT 0,
        focItmRef TEXT
      )
    ''');
    await db.execute('CREATE INDEX idx_pl_mk1 ON ${LocalDatabaseHelper.tablePriceLists}(matchKey1)');
    await db.execute('CREATE INDEX idx_pl_mk2 ON ${LocalDatabaseHelper.tablePriceLists}(matchKey2)');
    await db.execute(
      "CREATE INDEX idx_pl_no_fld1 ON ${LocalDatabaseHelper.tablePriceLists}(fld0, matchKey1) WHERE fld1 IS NULL OR fld1 = ''",
    );

    // Commercial base price (qty 1-9 = 100.0, qty 10+ = 90.0)
    await db.insert(LocalDatabaseHelper.tablePriceLists, {
      'pliCode': 'P10',
      'priority': 20,
      'ruleType': 2,
      'fld0': 'BCGCOD',
      'fld1': 'ITMREF',
      'matchKey1': 'RET',
      'matchKey2': 'SKU100',
      'basePrice': 100.0,
      'discountPct': 0.0,
      'discountAmt': 0.0,
      'isQtyBased': 2,
      'minQty': 1.0,
      'maxQty': 9.0,
      'validFrom': '2025-01-01',
      'validTo': '2099-12-31',
      'focType': 1,
    });
    await db.insert(LocalDatabaseHelper.tablePriceLists, {
      'pliCode': 'P10',
      'priority': 20,
      'ruleType': 2,
      'fld0': 'BCGCOD',
      'fld1': 'ITMREF',
      'matchKey1': 'RET',
      'matchKey2': 'SKU100',
      'basePrice': 90.0,
      'discountPct': 0.0,
      'discountAmt': 0.0,
      'isQtyBased': 2,
      'minQty': 10.0,
      'maxQty': 999999.0,
      'validFrom': '2025-01-01',
      'validTo': '2099-12-31',
      'focType': 2,
      'focQtyMin': 12.0,
      'focQtyBkt': 12.0,
      'focQty': 1.0,
      'focItmRef': 'GIFT1',
    });

    // Customer-level discount (fld1 = '', uses partial index idx_pl_no_fld1)
    await db.insert(LocalDatabaseHelper.tablePriceLists, {
      'pliCode': 'D05',
      'priority': 10,
      'ruleType': 1,
      'fld0': 'BPCNUM',
      'fld1': '',
      'matchKey1': 'CUST01',
      'matchKey2': '',
      'basePrice': 0.0,
      'discountPct': 5.0,
      'discountAmt': 0.0,
      'isQtyBased': 1,
      'validFrom': '2025-01-01',
      'validTo': '2099-12-31',
      'focType': 1,
    });

    // Facility T40 price rule
    await db.insert(LocalDatabaseHelper.tablePriceLists, {
      'pliCode': 'T40',
      'priority': 5,
      'ruleType': 2,
      'fld0': 'ITMREF',
      'fld1': '',
      'matchKey1': 'SKU100',
      'matchKey2': '',
      'basePrice': 75.0,
      'discountPct': 0.0,
      'discountAmt': 0.0,
      'isQtyBased': 1,
      'validFrom': '2025-01-01',
      'validTo': '2099-12-31',
      'focType': 1,
    });
  });

  tearDown(() async {
    await db.close();
  });

  test('resolvePriceSyncFromCache matches async resolvePrice across qty tiers & FOC', () async {
    // Cold cache miss returns null
    expect(
      engine.resolvePriceSyncFromCache(
        customerCode: 'CUST01',
        bcgcod: 'RET',
        tsccod: '',
        sku: 'SKU100',
        qty: 1,
        siteCode: 'POD',
      ),
      isNull,
    );

    // Populate cache via indexed async query
    final asyncQ1 = await engine.resolvePrice(
      customerCode: 'CUST01',
      bcgcod: 'RET',
      tsccod: '',
      sku: 'SKU100',
      qty: 1,
      siteCode: 'POD',
      database: db,
    );
    expect(asyncQ1.basePrice, 100.0);
    expect(asyncQ1.discountPct, 5.0);
    expect(asyncQ1.hasFoc, isFalse);

    // Subsequent quantity updates evaluate synchronously with exact parity
    final syncQ10 = engine.resolvePriceSyncFromCache(
      customerCode: 'CUST01',
      bcgcod: 'RET',
      tsccod: '',
      sku: 'SKU100',
      qty: 10,
      siteCode: 'POD',
    );
    expect(syncQ10, isNotNull);
    expect(syncQ10!.basePrice, 90.0);
    expect(syncQ10.discountPct, 5.0);
    expect(syncQ10.hasFoc, isFalse);

    final syncQ24 = engine.resolvePriceSyncFromCache(
      customerCode: 'CUST01',
      bcgcod: 'RET',
      tsccod: '',
      sku: 'SKU100',
      qty: 24,
      siteCode: 'POD',
    );
    expect(syncQ24, isNotNull);
    expect(syncQ24!.basePrice, 90.0);
    expect(syncQ24.hasFoc, isTrue);
    expect(syncQ24.focQuantity, 2.0);
    expect(syncQ24.focItemSku, 'GIFT1');
  });

  test('facility T40 pricing resolves via indexed query and sync cache', () async {
    final asyncT40 = await engine.resolvePrice(
      customerCode: 'INTER01',
      bcgcod: 'INTER',
      tsccod: '',
      facilityFlag: 2,
      sku: 'SKU100',
      qty: 5,
      siteCode: 'POD',
      database: db,
    );
    expect(asyncT40.basePrice, 75.0);
    expect(asyncT40.priceListCode, 'T40');

    final syncT40 = engine.resolvePriceSyncFromCache(
      customerCode: 'INTER01',
      bcgcod: 'INTER',
      tsccod: '',
      facilityFlag: 2,
      sku: 'SKU100',
      qty: 20,
      siteCode: 'POD',
    );
    expect(syncT40, isNotNull);
    expect(syncT40!.basePrice, 75.0);
    expect(syncT40.priceListCode, 'T40');
  });
}
