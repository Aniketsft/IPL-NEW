import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:enterprise_auth_mobile/core/secure_storage_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:enterprise_auth_mobile/core/services/device_info_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:enterprise_auth_mobile/core/models/site_context.dart';

class UnsyncedSummary {
  final int invoices;
  final int payments;
  final int creditNotes;
  final int creditRefunds;
  final int openInvoicePayments;
  final int scans;
  final int stagingEod;
  final int orders;
  final int settings;

  const UnsyncedSummary({
    this.invoices = 0,
    this.payments = 0,
    this.creditNotes = 0,
    this.creditRefunds = 0,
    this.openInvoicePayments = 0,
    this.scans = 0,
    this.stagingEod = 0,
    this.orders = 0,
    this.settings = 0,
  });

  int get salesCount => invoices + payments + creditNotes + creditRefunds + openInvoicePayments;
  int get logisticsCount => scans + stagingEod + orders;
  int get totalCount => salesCount + logisticsCount + settings;
  bool get hasUnsynced => totalCount > 0;
}

class LocalDatabaseHelper {
  static const _databaseName = "InnodisApp.db";
  static const _databaseVersion = 110;
  static const _schemaHealedPrefsKey = 'db_schema_healed_version';

  static const tableScans = 'tbl_scans';
  static const tableOrders = 'tbl_sales_orders';
  static const tableDetails = 'tbl_sales_order_details';
  static const tableCustomers = 'tbl_customers';
  static const tableReps = 'tbl_sales_reps';
  static const tableUserSelectedReps = 'tbl_user_selected_sales_reps';
  static const tableLocations = 'tbl_locations';
  static const tableCachedUsers = 'tbl_cached_users';
  static const tableSyncHistory = 'tbl_sync_history';
  static const tableProducts = 'tbl_products';
  static const tableSites = 'tbl_sites';
  static const tableLots = 'tbl_lots';
  static const tableLabelAudits = 'tbl_label_audits';
  static const tableGlobalSettings = 'tbl_global_settings';
  static const tableDeliveryScans = 'tbl_delivery_scans';
  static const tableWorkOrders = 'tbl_work_orders';
  static const tableStagingEod = 'tbl_staging_eod';
  static const tableEodStatus = 'tbl_eod_status';
  static const tableOfflineAuditLogs = 'tbl_offline_audit_logs';
  static const tableX3SoapAudits = 'tbl_x3_soap_audits';
  static const tableEodProcessAudits = 'tbl_eod_process_audits';
  static const tableSalesInvoiceCustomers = 'tbl_si_customers';
  static const tableSalesInvoiceProducts = 'tbl_si_products';
  static const tableSalesInvoiceItemStockDetails = 'tbl_si_item_stock_details';
  static const tableTaxMatrix = 'tbl_tax_matrix';
  static const tableTaxRates = 'tbl_tax_rates';
  static const tableSiInvoices = 'tbl_si_invoices';
  static const tableSiInvoiceLines = 'tbl_si_invoice_lines';
  static const colSiLineIsFoc = 'isFoc';
  static const tableSiPayments = 'tbl_si_payments';
  static const tableSiCreditNotes = 'tbl_si_credit_notes';
  static const tableSiCreditNoteLines = 'tbl_si_credit_note_lines';
  static const tableSiCreditNoteRefunds = 'tbl_si_credit_note_refunds';
  static const tablePriceLists = 'tbl_price_lists';
  static const tableSiSalesOrders = 'tbl_si_sales_orders';
  static const tableSiSalesOrderDetails = 'tbl_si_sales_order_details';
  /// Tracks per-line reversal history for partial invoice reversals.
  static const tableSiInvoiceLineReversals = 'tbl_si_invoice_line_reversals';
  static const tableSiOpenInvoices = 'tbl_si_open_invoices';
  static const tableSiOpenInvoicePayments = 'tbl_si_open_invoice_payments';
  static const tableX3HistoryHeader = 'tbl_x3_history_header';
  static const tableX3HistoryLines = 'tbl_x3_history_lines';
  static const tableDeviceLocations = 'tbl_device_locations';
  static const tableDevicePermissions = 'tbl_device_permissions';
  static const tableSiCreditNoteReasons = 'tbl_si_credit_note_reasons';
  static const tableSiBanks = 'tbl_si_banks';

  static const defaultBanks = [
    {'bankCode': 'MCB92', 'bankName': 'MCB-010318992-MUR', 'company': 'INL', 'currency': 'MUR', 'siteCode': 'POD'},
    {'bankCode': 'SBM33', 'bankName': 'SBM-02710100010333-MUR', 'company': 'INL', 'currency': 'MUR', 'siteCode': 'POD'},
    {'bankCode': 'MMU74', 'bankName': 'MAUBANK-01000000074-MUR', 'company': 'INL', 'currency': 'MUR', 'siteCode': 'POD'},
    {'bankCode': 'BMU47', 'bankName': 'BANK ONE-0000301047-MUR', 'company': 'INL', 'currency': 'MUR', 'siteCode': 'POD'},
    {'bankCode': 'MCB76', 'bankName': 'MCB-444039376-MUR', 'company': 'IPLTD', 'currency': 'MUR', 'siteCode': 'IPL'},
  ];

  static const defaultCreditNoteReasons = [
    {'code': 'RET', 'description': 'Delivery return'},
    {'code': 'DEF', 'description': 'Defective / Damaged'},
    {'code': 'EXP', 'description': 'Expired'},
    {'code': 'MIS', 'description': 'Miscellaneous'},
    {'code': 'DNC', 'description': 'Not Compliant with shipment'},
    {'code': 'PRI', 'description': 'Incorrect price'},
    {'code': 'QTY', 'description': 'Quantity error'},
    {'code': 'LTE', 'description': 'Late delivery'},
    {'code': 'NOD', 'description': 'Not ordered'},
    {'code': 'DSC', 'description': 'Discount'},
  ];

  static const tableFacilities = 'tbl_facilities';
  static const tableDocumentSequences = 'tbl_document_sequences';
  static const tableDocumentPrintLog = 'tbl_document_print_log';

  static const defaultFacilities = [
    {
      'salesSiteCode': 'POD',
      'salesSiteName': 'Port Louis Cold Store',
      'salesFlag': 1,
      'financialSiteCode': 'POD',
      'financialSiteName': 'Port Louis Cold Store',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
    {
      'salesSiteCode': 'IPL',
      'salesSiteName': 'Innodis Poulet Ltée',
      'salesFlag': 1,
      'financialSiteCode': 'IPL',
      'financialSiteName': 'Innodis Poulet Ltée',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
    {
      'salesSiteCode': 'SCG',
      'salesSiteName': 'Consumer Shop To Shop',
      'salesFlag': 1,
      'financialSiteCode': 'CGD',
      'financialSiteName': 'Commercial Cold Store Grand Distribution',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
    {
      'salesSiteCode': 'CGD',
      'salesSiteName': 'Commercial Cold Store Grand Distribution',
      'salesFlag': 1,
      'financialSiteCode': 'CGD',
      'financialSiteName': 'Commercial Cold Store Grand Distribution',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
    {
      'salesSiteCode': 'SCP',
      'salesSiteName': 'Chilled Shop To Shop',
      'salesFlag': 1,
      'financialSiteCode': 'SCP',
      'financialSiteName': 'Chilled Shop To Shop',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
    {
      'salesSiteCode': 'SDA',
      'salesSiteName': 'Dairy Shop To Shop',
      'salesFlag': 1,
      'financialSiteCode': 'DPD',
      'financialSiteName': 'Dairy Distribution',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
    {
      'salesSiteCode': 'SFF',
      'salesSiteName': 'Frozen Shop To Shop',
      'salesFlag': 1,
      'financialSiteCode': 'FFD',
      'financialSiteName': 'Frozen Food Distribution',
      'legalCompany': 'INL',
      'updatedAt': '2026-10-31T00:00:00.000Z',
    },
  ];

  // tbl_tax_matrix columns
  static const colTaxMatrixCustomerRule = 'customerTaxRule';
  static const colTaxMatrixItemLevel = 'itemTaxLevel';
  static const colTaxMatrixTaxCode = 'taxCode';

  // tbl_tax_rates columns
  static const colTaxRateTaxCode = 'taxCode';
  static const colTaxRateDescription = 'description';
  static const colTaxRatePercent = 'taxRatePercent';

  // tbl_si_products columns
  static const colSiProdSku = 'sku';
  static const colSiProdName = 'name';
  static const colSiProdStockQty = 'stockQty';
  static const colSiProdWarehouse = 'warehouse';
  static const colSiProdSalesUnit = 'salesUnit';
  static const colSiProdIsSynced = 'isSynced';

  // tbl_work_orders columns
  static const colWoWorkOrder = 'workOrder';
  static const colWoProduct = 'product';
  static const colWoReleasedQty = 'releasedQty';
  static const colWoUnit = 'unit';
  static const colWoTrackingNum = 'trackingNum';
  static const colWoDate = 'date';
  static const colWoCachedAt = 'cachedAt';

  // tbl_scans columns
  static const columnId = 'id';
  static const columnSoNumber = 'soNumber';
  static const columnProductCode = 'productCode';
  static const columnQuantity = 'quantity';
  static const columnTimestamp = 'timestamp';
  static const columnItemStatus = 'itemStatus';
  static const columnLocationCode = 'location';
  static const columnIsSynced = 'isSynced';
  static const columnIsReflected = 'is_reflected';
  static const columnSyncId = 'sync_id';
  static const columnSite = 'site';
  static const columnManufacturedQuantity = 'manufactured_quantity';
  static const columnLot = 'lot';
  static const columnEaQuantity = 'ea_quantity';
  static const columnBarcode = 'barcode';

  // tbl_sales_orders columns
  static const colOrderNum = 'sohNum';
  static const colPoNum = 'poNo';
  static const colOrderDate = 'orderDate';
  static const colDeliveryDate = 'deliveryDate';
  static const colCustomerCode = 'customerCode';
  static const colCustomerName = 'customerName';
  static const colRep0 = 'rep0';
  static const colRep1 = 'rep1';
  static const colSalesman = 'salesman';
  static const colSite = 'site';
  static const colStatus = 'status';
  static const colSource = 'source';
  static const colStatusLabel = 'statusLabel';
  static const colIsPreparedForShipment = 'is_prepared_for_shipment';
  static const colIsProcessed = 'is_processed';

  // tbl_sales_order_details columns

  // tbl_sales_order_details columns
  static const colDetSoNum = 'soNumber';
  static const colDetItemCode = 'itemCode';
  static const colDetDescription = 'description';
  static const colDetBarcodeType = 'barcodeType';
  static const colDetQuantity = 'quantity';
  static const colDetSite = 'site';
  static const colDetLocation = 'location';
  static const colDetLot = 'lot';
  static const colDetWarehouse = 'warehouse';
  static const colDetWarehouseName = 'warehouseName';
  static const colDetLocationType = 'locationType';
  static const colDetLocationTypeName = 'locationTypeName';
  static const colDetIsPrepared = 'is_prepared';
  static const colDetIsValidated = 'is_validated';
  static const colDetUnit = 'unit';
  static const colDetScanned = 'scanned';
  static const colDetCustomerCode = 'customerCode';
  static const colDetCustomerName = 'customerName';
  static const colDetEaScanned = 'ea_scanned';
  static const colDetCreatedAt = 'createdAt';

  // Common Code/Name columns
  static const colCode = 'code';
  static const colName = 'name';

  // tbl_locations columns
  static const colLocSite = 'site';
  static const colLocCode = 'location';
  static const colLocWrh = 'warehouse';
  static const colLocWrhName = 'warehouseName';
  static const colLocType = 'locationType';
  static const colLocTypeName = 'locationTypeName';

  static const defaultLocations = [
    {colLocCode: '57', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '2818 JL 09', colLocSite: 'POD'},
    {colLocCode: '81', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '9389 OC 18', colLocSite: 'POD'},
    {colLocCode: '83', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '1618 MR 16', colLocSite: 'POD'},
    {colLocCode: '85', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '1958 MR 11', colLocSite: 'POD'},
    {colLocCode: 'E2', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '4408 JL 11', colLocSite: 'POD'},
    {colLocCode: 'E3', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '3098 AP 22', colLocSite: 'POD'},
    {colLocCode: 'E4', colLocWrh: 'POD', colLocWrhName: 'Port Louis Cold Store', colLocType: 'LORRY', colLocTypeName: '5459 DC 09', colLocSite: 'POD'},
    {colLocCode: '82', colLocWrh: 'IPL', colLocWrhName: 'IPL Warehouse', colLocType: 'LORRY', colLocTypeName: '5873 DC 09', colLocSite: 'IPL'},
    {colLocCode: 'E1', colLocWrh: 'IPL', colLocWrhName: 'IPL Warehouse', colLocType: 'LORRY', colLocTypeName: '8465 DC 11', colLocSite: 'IPL'},
  ];

  // tbl_products columns
  static const colProdCode = 'productCode';
  static const colProdDesc = 'productDescription';
  static const colProdStu = 'stockUnit';
  static const colProdSau = 'salesUnit';
  static const colProdStandardWeight = 'standardWeight';
  static const colProdBarcode = 'barcode';

  // tbl_lots columns
  static const colLotItemCode = 'itemCode';
  static const colLotSiteCode = 'siteCode';
  static const colLotNumber = 'lot';

  // tbl_cached_users columns
  static const colUserUsername = 'username';
  static const colUserPassHash = 'passwordHash';
  static const colUserPermissions = 'permissionsJson';
  static const colUserEmail = 'email';
  static const colUserId = 'userId';
  static const colUserSiteCode = 'siteCode';
  static const colLastSyncTime = 'last_sync_time';

  // tbl_sync_history columns
  static const colSyncTimestamp = 'timestamp';
  static const colSyncStatus = 'status'; // 'Success', 'Failed'
  static const colSyncMessage = 'message';
  static const colSyncCounts = 'recordCounts'; // JSON string of counts
  static const colSyncSite = 'site';

  static const colLabelId = 'labelId';
  static const colReferenceNumber = 'referenceNumber';
  static const colLabelType = 'labelType';
  static const colProductCode = 'productCode';
  static const colManifestJson = 'manifestJson';
  static const colPrintedBy = 'printedBy';
  static const colCreatedAt = 'createdAt';
  static const colDeviceId = 'deviceId';

  // tbl_global_settings columns
  static const colSettingKey = 'key';
  static const colSettingValue = 'value';
  static const colSettingIsSynced = 'isSynced';
  static const colSettingLastUpdated = 'lastUpdated';
  static const colSettingUpdatedBy = 'updatedBy';
  static const colSettingAction = 'action';

  // tbl_delivery_scans columns
  static const colDelScanPayload = 'qrPayload';
  static const colDelScanSoNumber = 'soNumber';
  static const colDelScanTimestamp = 'timestamp';

  LocalDatabaseHelper._privateConstructor();
  static final LocalDatabaseHelper instance =
      LocalDatabaseHelper._privateConstructor();
  static Database? _database;
  static Future<Database>? _dbInitFuture;

  @visibleForTesting
  static void setTestDatabase(Database? db) {
    _database = db;
    _dbInitFuture = null;
  }

  Future<Database> get database {
    if (_database != null) return Future.value(_database!);
    return _dbInitFuture ??= _initDatabase().catchError((Object e) {
      _dbInitFuture = null;
      throw e;
    });
  }

  Future<void> _safeAddColumn(Database db, String table, String column, String type) async {
    try {
      final info = await db.rawQuery('PRAGMA table_info($table)');
      final exists = info.any((row) => (row['name'] as String?)?.toLowerCase() == column.toLowerCase());
      if (!exists) {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      }
    } catch (_) {}
  }

  static const List<int> _sqlitePlaintextHeader = <int>[
    0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
    0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
  ];

  bool _isPlaintextSqliteFile(File file) {
    if (!file.existsSync()) return false;
    final length = file.lengthSync();
    if (length < _sqlitePlaintextHeader.length) return false;
    final raf = file.openSync(mode: FileMode.read);
    try {
      final header = raf.readSync(_sqlitePlaintextHeader.length);
      if (header.length < _sqlitePlaintextHeader.length) return false;
      for (var i = 0; i < _sqlitePlaintextHeader.length; i++) {
        if (header[i] != _sqlitePlaintextHeader[i]) return false;
      }
      return true;
    } finally {
      raf.closeSync();
    }
  }

  /// Transparently migrates an existing unencrypted SQLite database to
  /// AES-256 SQLCipher in place, preserving all tables, rows, and PRAGMA user_version.
  /// Returns the backup file if a migration occurred so the caller can delete it
  /// only after verifying the encrypted database opens cleanly.
  Future<File?> _migratePlaintextToEncrypted(String path, String dbKey) async {
    final dbFile = File(path);
    final backupFile = File('$path.bak');

    // Crash recovery: if a previous migration failed mid-swap, restore backup first.
    if (!dbFile.existsSync() && backupFile.existsSync()) {
      backupFile.renameSync(path);
    }

    if (!_isPlaintextSqliteFile(dbFile)) {
      return null;
    }

    debugPrint('LocalDatabaseHelper: Detected unencrypted InnodisApp.db — migrating to AES-256 (SQLCipher)...');
    final encryptedTempPath = '$path.encrypted_tmp';
    final tempFile = File(encryptedTempPath);
    if (tempFile.existsSync()) {
      tempFile.deleteSync();
    }
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final tf = File('$encryptedTempPath$suffix');
      if (tf.existsSync()) tf.deleteSync();
    }

    Database? plainDb;
    try {
      final db = await openDatabase(path);
      plainDb = db;
      try {
        await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      } catch (_) {}

      final versionRows = await db.rawQuery('PRAGMA user_version');
      final existingVersion = (versionRows.isNotEmpty
              ? (versionRows.first.values.first as num?)?.toInt()
              : null) ??
          0;

      final escapedTempPath = encryptedTempPath.replaceAll("'", "''");
      final escapedKey = dbKey.replaceAll("'", "''");

      await db.execute("ATTACH DATABASE '$escapedTempPath' AS encrypted KEY '$escapedKey'");
      await db.rawQuery("SELECT sqlcipher_export('encrypted')");
      if (existingVersion > 0) {
        await db.execute('PRAGMA encrypted.user_version = $existingVersion');
      }
      await db.execute('DETACH DATABASE encrypted');
      await db.close();
      plainDb = null;

      // Remove stale plaintext WAL/SHM/journal files before swapping
      for (final suffix in ['-wal', '-shm', '-journal']) {
        final f = File('$path$suffix');
        if (f.existsSync()) f.deleteSync();
        final tf = File('$encryptedTempPath$suffix');
        if (tf.existsSync()) tf.deleteSync();
      }

      if (backupFile.existsSync()) {
        backupFile.deleteSync();
      }
      dbFile.renameSync(backupFile.path);
      tempFile.renameSync(path);

      debugPrint('LocalDatabaseHelper: Plaintext-to-AES-256 SQLCipher migration complete (schema v$existingVersion).');
      return backupFile;
    } catch (e) {
      debugPrint('LocalDatabaseHelper: Plaintext-to-SQLCipher migration error: $e');
      try {
        await plainDb?.close();
      } catch (_) {}
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> _ensurePriceListPerformanceIndexes(Database db) async {
    try {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_pricelist_lookup ON $tablePriceLists(pliCode, matchKey1, matchKey2)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_pl_mk1 ON $tablePriceLists(matchKey1)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_pl_mk2 ON $tablePriceLists(matchKey2)');
      await db.execute("CREATE INDEX IF NOT EXISTS idx_pl_no_fld1 ON $tablePriceLists(fld0, matchKey1) WHERE fld1 IS NULL OR fld1 = ''");
    } catch (e) {
      debugPrint('LocalDatabaseHelper: price list index creation warning: $e');
    }
  }

  Future<Database> _initDatabase() async {
    final documentsDirectory = await getApplicationDocumentsDirectory();
    final path = join(documentsDirectory.path, _databaseName);
    final dbKey = await SecureStorageService().getOrCreateDatabaseKey();
    final migrationBackup = await _migratePlaintextToEncrypted(path, dbKey);

    try {
      _database = await openDatabase(
        path,
        password: dbKey,
        version: _databaseVersion,
        onConfigure: (db) async {
          try {
            await db.rawQuery('PRAGMA journal_mode = WAL');
            await db.rawQuery('PRAGMA synchronous = NORMAL');
            await db.rawQuery('PRAGMA temp_store = MEMORY');
            await db.rawQuery('PRAGMA cache_size = -4000');
          } catch (e) {
            debugPrint('LocalDatabaseHelper: SQLite WAL/PRAGMA config warning: $e');
          }
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      );
    } catch (e) {
      // Roll back swap if encrypted DB failed to verify right after migration
      if (migrationBackup != null && migrationBackup.existsSync()) {
        try {
          final broken = File(path);
          if (broken.existsSync()) broken.deleteSync();
          migrationBackup.renameSync(path);
        } catch (_) {}
      }
      rethrow;
    }

    // Encrypted DB verified open — securely remove temporary plaintext backup
    if (migrationBackup != null && migrationBackup.existsSync()) {
      try {
        migrationBackup.deleteSync();
      } catch (_) {}
    }

    if (kDebugMode) {
      debugPrint('LocalDatabaseHelper: Opened InnodisApp.db with AES-256 (SQLCipher).');
    }

    // Run one-time schema healing & seed checks only when DB version changes
    // instead of executing ~90 sequential PRAGMA/DDL/UPDATE round-trips on every cold launch.
    SharedPreferences? prefs;
    int healedVersion = 0;
    try {
      prefs = await SharedPreferences.getInstance();
      healedVersion = prefs.getInt(_schemaHealedPrefsKey) ?? 0;
    } catch (_) {}

    if (healedVersion == _databaseVersion) {
      // Ensure price list lookup indexes exist on already-healed databases (one-time)
      if (prefs != null && prefs.getBool('price_list_perf_idx_v1') != true) {
        await _ensurePriceListPerformanceIndexes(_database!);
        try {
          await prefs.setBool('price_list_perf_idx_v1', true);
        } catch (_) {}
      }
      return _database!;
    }

    // Schema updates and healing
    await _safeAddColumn(_database!, tableSiInvoices, 'paymentTerm', 'TEXT');
    await _safeAddColumn(_database!, tableSiInvoiceLines, 'discount3', 'REAL DEFAULT 0');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'reason', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'salesRep', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'transactionMode', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'stockTransaction', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'x3DocumentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'x3StockReceiptId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'x3RefundPaymentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteLines, 'stockStatus', "TEXT DEFAULT 'A'");
    await _safeAddColumn(_database!, tableSiCreditNoteLines, 'returnCondition', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteLines, 'expiryDate', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteLines, 'location', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'x3StockReceiptId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'x3RefundPaymentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'stockTransaction', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiInvoices, 'x3DocumentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiInvoices, 'isPartiallyReversed', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiInvoices, 'isFiscalised', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiInvoices, 'fiscalQrBase64', 'TEXT');
    await _safeAddColumn(_database!, tableSiInvoices, 'fiscalIrn', 'TEXT');
    await _safeAddColumn(_database!, tableSiInvoices, 'fiscalAt', 'TEXT');
    await _safeAddColumn(_database!, tableSiInvoices, 'fiscalHepId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'isFiscalised', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'fiscalQrBase64', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'fiscalIrn', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'fiscalAt', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNotes, 'fiscalHepId', 'TEXT');
    await _safeAddColumn(_database!, tableSalesInvoiceCustomers, 'transactionType', 'TEXT');
    await _safeAddColumn(_database!, tableSalesInvoiceCustomers, 'tan', 'TEXT');
    await _safeAddColumn(_database!, tableSalesInvoiceCustomers, 'brn', 'TEXT');
    await _safeAddColumn(_database!, tableSalesInvoiceCustomers, 'nic', 'TEXT');
    await _safeAddColumn(_database!, tableSalesInvoiceCustomers, 'address', 'TEXT');
    await _safeAddColumn(_database!, tableSiSalesOrders, 'deliveryDate', 'TEXT');
    await _safeAddColumn(_database!, tableSiSalesOrders, 'orderNumber', 'TEXT');
    await _safeAddColumn(_database!, tableCachedUsers, colUserSiteCode, 'TEXT');
    await _safeAddColumn(_database!, tableSalesInvoiceItemStockDetails, 'siteCode', "TEXT DEFAULT ''");
    await _safeAddColumn(_database!, tableSalesInvoiceItemStockDetails, 'salesUnit', "TEXT DEFAULT ''");
    await _safeAddColumn(_database!, tableSalesInvoiceItemStockDetails, 'stockStatus', "TEXT DEFAULT 'A'");
    await _safeAddColumn(_database!, tableReps, 'assignedSite', 'TEXT');
    await _safeAddColumn(_database!, tableUserSelectedReps, 'username', "TEXT DEFAULT ''");
    await _safeAddColumn(_database!, tablePriceLists, 'reasonType', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tablePriceLists, 'focAmtMin', 'REAL DEFAULT 0');
    await _safeAddColumn(_database!, tablePriceLists, 'focAmtBkt', 'REAL DEFAULT 0');
    await _safeAddColumn(_database!, tableDetails, 'isFoc', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableDetails, 'netPrice', 'REAL DEFAULT 0.0');
    await _safeAddColumn(_database!, tableDetails, 'hasSpecialDiscount', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableDetails, 'lineNum', 'INTEGER DEFAULT 0');

    // Payment and refund sync healing
    await _safeAddColumn(_database!, tableSiPayments, 'isSynced', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiPayments, 'x3PaymentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'x3InvoiceDocumentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'isPostedToX3', 'INTEGER NOT NULL DEFAULT 0');
    await _safeAddColumn(_database!, tableSiPayments, 'x3JournalDocId', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'syncError', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'createdAt', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'deviceId', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'userName', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'salesSite', 'TEXT');
    await _safeAddColumn(_database!, tableSiPayments, 'customerCode', 'TEXT');

    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'isSynced', 'INTEGER DEFAULT 0');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'x3PaymentId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'isPostedToX3', 'INTEGER NOT NULL DEFAULT 0');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'x3JournalDocId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'syncError', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'createdAt', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'deviceId', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'userName', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'salesSite', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'customerCode', 'TEXT');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'cashInHandBefore', 'REAL DEFAULT 0.0');
    await _safeAddColumn(_database!, tableSiCreditNoteRefunds, 'cashShortfallAmount', 'REAL DEFAULT 0.0');

    // Device fleet management & licensing healing
    await _safeAddColumn(_database!, tableDeviceLocations, 'hardwareModel', 'TEXT');
    await _safeAddColumn(_database!, tableDeviceLocations, 'hardwareIdentifier', 'TEXT');
    await _safeAddColumn(_database!, tableDeviceLocations, 'hepProfileId', 'TEXT');
    await _safeAddColumn(_database!, tableDeviceLocations, 'hepApiKey', 'TEXT');
    await _safeAddColumn(_database!, tableDeviceLocations, 'ebsCounterNo', "TEXT DEFAULT '1'");
    await _safeAddColumn(_database!, tableSalesInvoiceItemStockDetails, 'expiryDate', 'TEXT');
    try {
      await _database!.execute('''
        CREATE INDEX IF NOT EXISTS idx_si_stock_loc_status
        ON $tableSalesInvoiceItemStockDetails (location, stockStatus, itemCode)
      ''');
      await _database!.execute('''
        CREATE INDEX IF NOT EXISTS idx_si_stock_wrh_status
        ON $tableSalesInvoiceItemStockDetails (warehouse, stockStatus, itemCode)
      ''');
    } catch (_) {}
    await _safeAddColumn(_database!, tableDeviceLocations, 'isLocked', 'INTEGER DEFAULT 1');
      await _safeAddColumn(_database!, tableDeviceLocations, 'isLicensed', 'INTEGER DEFAULT 1');
      await _safeAddColumn(_database!, tableDeviceLocations, 'isFiscalisationEnabled', 'INTEGER NOT NULL DEFAULT 1');
      await _safeAddColumn(_database!, tableDeviceLocations, 'licenseStatus', "TEXT DEFAULT 'VALID'");
    await _safeAddColumn(_database!, tableDeviceLocations, 'licenseUpdatedAt', 'TEXT');
    await _safeAddColumn(_database!, tableDeviceLocations, 'licenseUpdatedBy', 'TEXT');

    try {
      await _database!.execute('''
        UPDATE $tableSiInvoices
        SET isReversed = 1, isPartiallyReversed = 0, status = 'REVERSED'
        WHERE invoiceId IN (
          SELECT originalInvoiceId FROM $tableSiCreditNotes
          WHERE originalInvoiceId IS NOT NULL AND originalInvoiceId != ''
          GROUP BY originalInvoiceId
          HAVING SUM(grandTotal) >= (
            SELECT grandTotal FROM $tableSiInvoices WHERE $tableSiInvoices.invoiceId = $tableSiCreditNotes.originalInvoiceId
          ) - 0.01
        ) AND (isReversed = 0 OR isReversed IS NULL)
      ''');
    } catch (_) {}

    await _ensurePriceListPerformanceIndexes(_database!);
    try {
      await prefs?.setBool('price_list_perf_idx_v1', true);
    } catch (_) {}

    // v81: partial reversal tracking
    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiInvoiceLineReversals (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          invoiceId TEXT NOT NULL,
          lineId TEXT NOT NULL,
          reversedQty REAL NOT NULL,
          reversalCreditNoteId TEXT,
          createdAt TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableUserSelectedReps (
          code TEXT,
          name TEXT,
          assignedSite TEXT,
          username TEXT DEFAULT "",
          selectedAt TEXT,
          PRIMARY KEY (code, username)
        )
      ''');
    } catch (_) {}
    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiOpenInvoices (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          documentNo TEXT NOT NULL,
          customerNo TEXT NOT NULL,
          customerName TEXT,
          dueDate TEXT NOT NULL,
          site TEXT NOT NULL,
          company TEXT NOT NULL,
          docType TEXT NOT NULL,
          remainingAmtLCY REAL NOT NULL,
          allocatedAmount REAL DEFAULT 0.0,
          isPaid INTEGER DEFAULT 0,
          lastSyncAt TEXT,
          UNIQUE(documentNo, dueDate)
        )
      ''');
    } catch (_) {}
    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiOpenInvoicePayments (
          paymentId TEXT PRIMARY KEY,
          documentNo TEXT NOT NULL,
          customerNo TEXT NOT NULL,
          amount REAL NOT NULL,
          paymentMethod TEXT NOT NULL,
          bankCode TEXT,
          bankName TEXT,
          chequeNumber TEXT,
          chequeDate TEXT,
          qrTransactionRef TEXT,
          siteCode TEXT,
          company TEXT,
          createdAt TEXT,
          userName TEXT,
          deviceId TEXT,
          isSynced INTEGER DEFAULT 0,
          syncedAt TEXT,
          receiptRef TEXT,
          isPostedToX3 INTEGER DEFAULT 0,
          x3JournalDocId TEXT
        )
      ''');
      await _safeAddColumn(_database!, tableSiOpenInvoicePayments, 'receiptRef', 'TEXT');
      await _safeAddColumn(_database!, tableSiOpenInvoicePayments, 'isPostedToX3', 'INTEGER NOT NULL DEFAULT 0');
      await _safeAddColumn(_database!, tableSiOpenInvoicePayments, 'x3JournalDocId', 'TEXT');
      await _safeAddColumn(_database!, tableSalesInvoiceCustomers, 'x3OutstandingBalance', 'REAL');
      await _database!.execute('UPDATE $tableSalesInvoiceCustomers SET x3OutstandingBalance = outstandingBalance WHERE x3OutstandingBalance IS NULL');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_open_inv_pay_receipt_ref ON $tableSiOpenInvoicePayments(receiptRef)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_open_inv_pay_post_state ON $tableSiOpenInvoicePayments(customerNo, isPostedToX3)');
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableX3HistoryHeader (
          invoiceNumber TEXT PRIMARY KEY,
          company TEXT,
          salesSite TEXT NOT NULL,
          invoiceTypeFlag INTEGER NOT NULL,
          billToCustomer TEXT NOT NULL,
          customerCode TEXT,
          customerName TEXT,
          soNumber TEXT,
          deliveryNumber TEXT,
          invoiceDate TEXT NOT NULL,
          creationUser TEXT,
          totalAmountNotTax REAL DEFAULT 0.0,
          totalAmountIncTax REAL DEFAULT 0.0,
          lastSyncAt TEXT
        )
      ''');
      await _database!.execute('CREATE INDEX IF NOT EXISTS ix_x3h_customer ON $tableX3HistoryHeader(billToCustomer, invoiceDate DESC)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS ix_x3h_custcode ON $tableX3HistoryHeader(customerCode, invoiceDate DESC)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS ix_x3h_site ON $tableX3HistoryHeader(salesSite)');

      // Safe column additions for existing local DBs
      await _safeAddColumn(_database!, tableX3HistoryHeader, 'customerCode', 'TEXT');
      await _safeAddColumn(_database!, tableX3HistoryHeader, 'customerName', 'TEXT');
      await _safeAddColumn(_database!, tableX3HistoryHeader, 'soNumber', 'TEXT');
      await _safeAddColumn(_database!, tableX3HistoryHeader, 'deliveryNumber', 'TEXT');
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableDeviceLocations (
          deviceId TEXT PRIMARY KEY,
          deviceName TEXT NOT NULL,
          hardwareModel TEXT,
          hardwareIdentifier TEXT,
          siteCode TEXT NOT NULL,
          warehouseCode TEXT,
          locationCode TEXT NOT NULL,
          hepProfileId TEXT,
          hepApiKey TEXT,
          ebsCounterNo TEXT DEFAULT '1',
          isLocked INTEGER NOT NULL DEFAULT 1,
          isLicensed INTEGER NOT NULL DEFAULT 1,
          licenseStatus TEXT NOT NULL DEFAULT 'VALID',
          licenseUpdatedAt TEXT,
          licenseUpdatedBy TEXT,
          assignedUserId TEXT,
          assignedUserName TEXT,
          isActive INTEGER NOT NULL DEFAULT 1,
          updatedAt TEXT,
          updatedBy TEXT
        )
      ''');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_devloc_site ON $tableDeviceLocations(siteCode)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_devloc_hwid ON $tableDeviceLocations(hardwareIdentifier)');
      await _ensureDeviceLocationColumns(_database!);
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableX3HistoryLines (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          invoiceNumber TEXT NOT NULL,
          lineNumber INTEGER NOT NULL,
          productCode TEXT,
          productDescription TEXT,
          quantity REAL DEFAULT 0.0,
          salesUOM TEXT,
          grossPrice REAL DEFAULT 0.0,
          netPrice REAL DEFAULT 0.0,
          lineAmountNotTax REAL DEFAULT 0.0,
          lineAmountIncTax REAL DEFAULT 0.0,
          discountValue1 REAL DEFAULT 0.0,
          discountValue2 REAL DEFAULT 0.0,
          UNIQUE(invoiceNumber, lineNumber)
        )
      ''');
      await _database!.execute('CREATE INDEX IF NOT EXISTS ix_x3l_invoice ON $tableX3HistoryLines(invoiceNumber)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS ix_x3l_product ON $tableX3HistoryLines(productCode)');
      await _safeAddColumn(_database!, tableX3HistoryLines, 'lotNumber', "TEXT DEFAULT ''");
      await _safeAddColumn(_database!, tableX3HistoryLines, 'warehouse', "TEXT DEFAULT ''");
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiCreditNoteReasons (
          code TEXT PRIMARY KEY,
          description TEXT NOT NULL
        )
      ''');
      final count = Sqflite.firstIntValue(
        await _database!.rawQuery('SELECT COUNT(*) FROM $tableSiCreditNoteReasons'),
      ) ?? 0;
      if (count == 0) {
        final batch = _database!.batch();
        for (final r in defaultCreditNoteReasons) {
          batch.insert(
            tableSiCreditNoteReasons,
            r,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      } else {
        await _database!.insert(
          tableSiCreditNoteReasons,
          {'code': 'EXP', 'description': 'Expired'},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiBanks (
          bankCode TEXT PRIMARY KEY,
          bankName TEXT NOT NULL,
          company TEXT NOT NULL,
          currency TEXT NOT NULL,
          siteCode TEXT
        )
      ''');
      final bankCount = Sqflite.firstIntValue(
        await _database!.rawQuery('SELECT COUNT(*) FROM $tableSiBanks'),
      ) ?? 0;
      if (bankCount == 0) {
        final batch = _database!.batch();
        for (final b in defaultBanks) {
          batch.insert(
            tableSiBanks,
            b,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }
    } catch (_) {}

    try {
      final locCount = Sqflite.firstIntValue(
        await _database!.rawQuery('SELECT COUNT(*) FROM $tableLocations'),
      ) ?? 0;
      if (locCount == 0) {
        final batch = _database!.batch();
        for (final l in defaultLocations) {
          batch.insert(
            tableLocations,
            l,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableFacilities (
          salesSiteCode TEXT PRIMARY KEY,
          salesSiteName TEXT NOT NULL,
          salesFlag INTEGER NOT NULL DEFAULT 1,
          financialSiteCode TEXT NOT NULL,
          financialSiteName TEXT,
          legalCompany TEXT NOT NULL DEFAULT 'INL',
          updatedAt TEXT NOT NULL
        )
      ''');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_facilities_fin ON $tableFacilities(financialSiteCode)');

      final facCount = Sqflite.firstIntValue(
        await _database!.rawQuery('SELECT COUNT(*) FROM $tableFacilities'),
      ) ?? 0;
      if (facCount == 0) {
        final batch = _database!.batch();
        for (final f in defaultFacilities) {
          batch.insert(
            tableFacilities,
            f,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }
    } catch (_) {}

    try {
      await _database!.execute('''
        CREATE TABLE IF NOT EXISTS $tableDocumentSequences (
          docType TEXT NOT NULL,
          financialSite TEXT NOT NULL,
          lorryCode TEXT NOT NULL,
          deviceTag TEXT NOT NULL,
          yearMonth TEXT NOT NULL,
          lastSequence INTEGER NOT NULL DEFAULT 0,
          updatedAt TEXT NOT NULL,
          PRIMARY KEY (docType, financialSite, lorryCode, deviceTag, yearMonth)
        )
      ''');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_docseq_lookup ON $tableDocumentSequences(docType, financialSite, lorryCode, deviceTag, yearMonth)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_pricelist_keys ON $tablePriceLists(matchKey1, matchKey2)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_pricelist_key2 ON $tablePriceLists(matchKey2)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_pricelist_pli ON $tablePriceLists(pliCode)');
      await _database!.execute('CREATE INDEX IF NOT EXISTS idx_si_customers_name ON $tableSalesInvoiceCustomers($colName COLLATE NOCASE)');
    } catch (_) {}

    try {
      await prefs?.setInt(_schemaHealedPrefsKey, _databaseVersion);
    } catch (_) {}

    return _database!;
  }

  Future _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 99) {
      debugPrint('DB Upgrade: Synchronizing tbl_device_locations schema & columns (v99)');
      await _ensureDeviceLocationColumns(db);
    }

    if (oldVersion < 98) {
      debugPrint('DB Upgrade: Adding hardwareIdentifier and fleet management columns (v98)');
      await _ensureDeviceLocationColumns(db);
    }

    if (oldVersion < 97) {
      debugPrint('DB Upgrade: Adding missing FOC columns and reasonType to tbl_price_lists (v97)');
      await _safeAddColumn(db, tablePriceLists, 'reasonType', 'INTEGER DEFAULT 0');
      await _safeAddColumn(db, tablePriceLists, 'focAmtMin', 'REAL DEFAULT 0');
      await _safeAddColumn(db, tablePriceLists, 'focAmtBkt', 'REAL DEFAULT 0');
    }

    if (oldVersion < 94) {
      debugPrint('DB Upgrade: Creating Banks table (v94)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiBanks (
            bankCode TEXT PRIMARY KEY,
            bankName TEXT NOT NULL,
            company TEXT NOT NULL,
            currency TEXT NOT NULL,
            siteCode TEXT
          )
        ''');
      } catch (e) {
        debugPrint('Migration error v94 ($tableSiBanks): $e');
      }
    }

    if (oldVersion < 91) {
      debugPrint('DB Upgrade: Adding paymentTerm to tableSiInvoices (v91)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN paymentTerm TEXT');
      } catch (e) {
        debugPrint('Migration error v91 ($tableSiInvoices): $e');
      }
    }

    if (oldVersion < 90) {
      debugPrint('DB Upgrade: Creating Device Locations table (v90)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableDeviceLocations (
            deviceId TEXT PRIMARY KEY,
            macAddress TEXT,
            deviceName TEXT NOT NULL,
            siteCode TEXT NOT NULL,
            warehouseCode TEXT,
            locationCode TEXT NOT NULL,
            assignedUserId TEXT,
            assignedUserName TEXT,
            isActive INTEGER NOT NULL DEFAULT 1,
            updatedAt TEXT,
            updatedBy TEXT
          )
        ''');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_devloc_site ON $tableDeviceLocations(siteCode)');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_devloc_mac ON $tableDeviceLocations(macAddress)');
      } catch (e) {
        debugPrint('Migration error v90 ($tableDeviceLocations): $e');
      }
    }

    if (oldVersion < 89) {
      debugPrint('DB Upgrade: Creating X3 History tables (v89)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableX3HistoryHeader (
            invoiceNumber TEXT PRIMARY KEY,
            company TEXT,
            salesSite TEXT NOT NULL,
            invoiceTypeFlag INTEGER NOT NULL,
            billToCustomer TEXT NOT NULL,
            customerCode TEXT,
            customerName TEXT,
            soNumber TEXT,
            deliveryNumber TEXT,
            invoiceDate TEXT NOT NULL,
            creationUser TEXT,
            totalAmountNotTax REAL DEFAULT 0.0,
            totalAmountIncTax REAL DEFAULT 0.0,
            lastSyncAt TEXT
          )
        ''');
        await db.execute('CREATE INDEX IF NOT EXISTS ix_x3h_customer ON $tableX3HistoryHeader(billToCustomer, invoiceDate DESC)');
        await db.execute('CREATE INDEX IF NOT EXISTS ix_x3h_custcode ON $tableX3HistoryHeader(customerCode, invoiceDate DESC)');
        await db.execute('CREATE INDEX IF NOT EXISTS ix_x3h_site ON $tableX3HistoryHeader(salesSite)');

        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableX3HistoryLines (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            invoiceNumber TEXT NOT NULL,
            lineNumber INTEGER NOT NULL,
            productCode TEXT,
            productDescription TEXT,
            quantity REAL DEFAULT 0.0,
            salesUOM TEXT,
            grossPrice REAL DEFAULT 0.0,
            netPrice REAL DEFAULT 0.0,
            lineAmountNotTax REAL DEFAULT 0.0,
            lineAmountIncTax REAL DEFAULT 0.0,
            discountValue1 REAL DEFAULT 0.0,
            discountValue2 REAL DEFAULT 0.0,
            UNIQUE(invoiceNumber, lineNumber)
          )
        ''');
        await db.execute('CREATE INDEX IF NOT EXISTS ix_x3l_invoice ON $tableX3HistoryLines(invoiceNumber)');
      } catch (e) {
        debugPrint('Migration error v89 ($tableX3HistoryHeader): $e');
      }
    }

    if (oldVersion < 88) {
      debugPrint('DB Upgrade: Creating Open Invoice tables (v88)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiOpenInvoices (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            documentNo TEXT NOT NULL,
            customerNo TEXT NOT NULL,
            customerName TEXT,
            dueDate TEXT NOT NULL,
            site TEXT NOT NULL,
            company TEXT NOT NULL,
            docType TEXT NOT NULL,
            remainingAmtLCY REAL NOT NULL,
            allocatedAmount REAL DEFAULT 0.0,
            isPaid INTEGER DEFAULT 0,
            lastSyncAt TEXT,
            UNIQUE(documentNo, dueDate)
          )
        ''');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_open_inv_cust ON $tableSiOpenInvoices(customerNo)');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_open_inv_site ON $tableSiOpenInvoices(site)');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_open_inv_type ON $tableSiOpenInvoices(docType)');
      } catch (e) {
        debugPrint('Migration error v88 ($tableSiOpenInvoices): $e');
      }

      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiOpenInvoicePayments (
            paymentId TEXT PRIMARY KEY,
            documentNo TEXT NOT NULL,
            customerNo TEXT NOT NULL,
            amount REAL NOT NULL,
            paymentMethod TEXT NOT NULL,
            bankCode TEXT,
            bankName TEXT,
            chequeNumber TEXT,
            chequeDate TEXT,
            qrTransactionRef TEXT,
            siteCode TEXT,
            company TEXT,
            createdAt TEXT,
            userName TEXT,
            deviceId TEXT,
            isSynced INTEGER DEFAULT 0,
            syncedAt TEXT
          )
        ''');
      } catch (e) {
        debugPrint('Migration error v88 ($tableSiOpenInvoicePayments): $e');
      }
    }

    if (oldVersion < 87) {
      debugPrint('DB Upgrade: Adding assignedSite to tbl_sales_reps and creating tbl_user_selected_sales_reps (v87)');
      try {
        await db.execute('ALTER TABLE $tableReps ADD COLUMN assignedSite TEXT');
      } catch (e) {
        debugPrint('Migration error v87 (assignedSite): $e');
      }
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableUserSelectedReps (
            code TEXT,
            name TEXT,
            assignedSite TEXT,
            username TEXT DEFAULT "",
            selectedAt TEXT,
            PRIMARY KEY (code, username)
          )
        ''');
      } catch (e) {
        debugPrint('Migration error v87 (user_selected_sales_reps): $e');
      }
      try {
        await db.execute('ALTER TABLE $tableUserSelectedReps ADD COLUMN username TEXT DEFAULT ""');
      } catch (_) {}
    }

    if (oldVersion < 86) {
      debugPrint('DB Upgrade: Adding siteCode to tbl_cached_users (v86)');
      try {
        await db.execute('ALTER TABLE $tableCachedUsers ADD COLUMN $colUserSiteCode TEXT');
      } catch (e) {
        debugPrint('Migration error v86 (siteCode): $e');
      }
    }

    if (oldVersion < 84) {
      debugPrint('DB Upgrade: Adding barcode to tbl_si_item_stock_details (v84)');
      try {
        await db.execute('ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN barcode TEXT DEFAULT ""');
      } catch (e) {
        debugPrint('Migration error v84 (barcode): $e');
      }
    }

    if (oldVersion < 83) {
      debugPrint('DB Upgrade: Adding orderNumber to tbl_si_sales_orders (v83)');
      try {
        await db.execute('ALTER TABLE $tableSiSalesOrders ADD COLUMN orderNumber TEXT');
      } catch (e) {
        debugPrint('Migration error v83 (orderNumber): $e');
      }
    }

    if (oldVersion < 82) {
      debugPrint('DB Upgrade: Adding deliveryDate to tbl_si_sales_orders (v82)');
      try {
        await db.execute('ALTER TABLE $tableSiSalesOrders ADD COLUMN deliveryDate TEXT');
      } catch (e) {
        debugPrint('Migration error v82 (deliveryDate): $e');
      }
    }

    if (oldVersion < 81) {
      debugPrint('DB Upgrade: Adding invoice line reversals table and isPartiallyReversed column (v81)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiInvoiceLineReversals (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            invoiceId TEXT NOT NULL,
            lineId TEXT NOT NULL,
            reversedQty REAL NOT NULL,
            reversalCreditNoteId TEXT,
            createdAt TEXT NOT NULL
          )
        ''');
      } catch (e) {
        debugPrint('Migration error v81 (line_reversals table): $e');
      }
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN isPartiallyReversed INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint('Migration error v81 (isPartiallyReversed): $e');
      }
    }

    if (oldVersion < 80) {
      debugPrint('DB Upgrade: Adding salesUnit to tbl_si_item_stock_details (v80)');
      try {
        await db.execute('ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN salesUnit TEXT DEFAULT ""');
      } catch (e) {
        debugPrint("Migration error v80 salesUnit: $e");
      }
    }

    if (oldVersion < 77) {
      debugPrint('DB Upgrade: Ensuring reasonType and foc fields exist on tbl_price_lists (v77)');
      try {
        await db.execute('ALTER TABLE $tablePriceLists ADD COLUMN reasonType INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v77 reasonType: $e");
      }
      try {
        await db.execute('ALTER TABLE $tablePriceLists ADD COLUMN focAmtMin REAL DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v77 focAmtMin: $e");
      }
      try {
        await db.execute('ALTER TABLE $tablePriceLists ADD COLUMN focAmtBkt REAL DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v77 focAmtBkt: $e");
      }
      try {
        await db.execute('CREATE INDEX IF NOT EXISTS idx_pricelist_lookup ON $tablePriceLists(pliCode, matchKey1, matchKey2)');
      } catch (e) {}
    }

    if (oldVersion < 76) {
      debugPrint('DB Upgrade: Adding pricing and audit fields to tbl_si_invoice_lines (v76)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN pricingSource TEXT DEFAULT ""');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN discountAmountFlat REAL DEFAULT 0');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN priceListCode TEXT DEFAULT ""');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN reasonType INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v76: $e");
      }
    }

    if (oldVersion < 75) {
      debugPrint('DB Upgrade: Adding reasonType, focAmtMin, focAmtBkt to tbl_price_lists (v75)');
      try {
        await db.execute('ALTER TABLE $tablePriceLists ADD COLUMN reasonType INTEGER DEFAULT 0');
        await db.execute('ALTER TABLE $tablePriceLists ADD COLUMN focAmtMin REAL DEFAULT 0');
        await db.execute('ALTER TABLE $tablePriceLists ADD COLUMN focAmtBkt REAL DEFAULT 0');
        
        // Composite index for fast lookup
        await db.execute('CREATE INDEX IF NOT EXISTS idx_pricelist_lookup ON $tablePriceLists(pliCode, matchKey1, matchKey2)');
      } catch (e) {
        debugPrint("Migration error v75: $e");
      }
    }

    if (oldVersion < 74) {
      debugPrint('DB Upgrade: Adding facilityFlag to tbl_si_customers (v74)');
      try {
        await db.execute('ALTER TABLE $tableSalesInvoiceCustomers ADD COLUMN facilityFlag INTEGER');
      } catch (e) {
        debugPrint("Migration error v74: $e");
      }
    }

    if (oldVersion < 73) {
      debugPrint('DB Upgrade: Ensuring isFoc and lineNo in tbl_si_invoice_lines (v73)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN $colSiLineIsFoc INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v73 (isFoc): $e");
      }
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN lineNo INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v73 (lineNo): $e");
      }
    }

    if (oldVersion < 72) {
      debugPrint('DB Upgrade: Adding isFoc to tbl_si_invoice_lines (v72)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN $colSiLineIsFoc INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v72: $e");
      }
    }

    if (oldVersion < 70) {
      debugPrint('DB Upgrade: Creating Price Lists table (v70)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tablePriceLists (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          pliCode     TEXT,
          priority    INTEGER,
          ruleType    INTEGER,
          isQtyBased  INTEGER,
          focType     INTEGER,
          fil0        TEXT,
          fld0        TEXT,
          fil1        TEXT,
          fld1        TEXT,
          matchKey1   TEXT,
          matchKey2   TEXT,
          basePrice   REAL,
          discountPct REAL,
          discountAmt REAL,
          focQtyMin   REAL,
          focQtyBkt   REAL,
          focAmtMin   REAL,
          focAmtBkt   REAL,
          focItmRef   TEXT,
          focQty      REAL,
          minQty      REAL,
          maxQty      REAL,
          validFrom   TEXT,
          validTo     TEXT,
          cachedAt    TEXT,
          reasonType  INTEGER
        )
      ''');
    }

    if (oldVersion < 68) {
      debugPrint('DB Upgrade: Adding cce0 to tbl_si_item_stock_details (v68)');
      try {
        await db.execute('ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN cce0 TEXT');
      } catch (e) {
        debugPrint("Migration error v68: $e");
      }
    }

    if (oldVersion < 67) {
      debugPrint('DB Upgrade: Adding transactionalId to SI tables (v67)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN transactionalId TEXT');
      } catch (e) {
        debugPrint("Migration error v67: $e");
      }
    }

    if (oldVersion < 65) {
      debugPrint('DB Upgrade: Adding isReversed to SI tables (v65)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN isReversed INTEGER DEFAULT 0');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN isReversed INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v65: $e");
      }
    }

    if (oldVersion < 64) {
      debugPrint('DB Upgrade: Adding taxRule to SI invoice lines (v64)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN taxRule TEXT');
      } catch (e) {
        debugPrint("Migration error v64: $e");
      }
    }

    if (oldVersion < 62) {
      debugPrint('DB Upgrade: Adding missing columns to Sales Invoice tables (v62)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN salesSite TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN salesRep TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN pricingRule TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN dueDate TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN userName TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN createdBy TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN deviceId TEXT');
      } catch (e) {
        debugPrint("Migration error v62 (Invoices): $e");
      }
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN lineNo INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint("Migration error v62 (InvoiceLines): $e");
      }
    }

    if (oldVersion < 63) {
      debugPrint('DB Upgrade: Adding Lot, Warehouse, Reference, SalesUnit, CCE0 to SI tables (v63)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN reference TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN invoiceType TEXT DEFAULT "STD"');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN lotNumber TEXT');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN warehouse TEXT');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN salesUnit TEXT');
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN cce0 TEXT');
        await db.execute('ALTER TABLE $tableSalesInvoiceProducts ADD COLUMN cce0 TEXT');
      } catch (e) {
        debugPrint("Migration error v63: $e");
      }
    }

    if (oldVersion < 60) {
      debugPrint('DB Upgrade: Creating Invoice and Payment tables (v60)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiInvoices (
          invoiceId TEXT PRIMARY KEY,
          customerCode TEXT,
          customerName TEXT,
          salesSite TEXT,
          salesRep TEXT,
          pricingRule TEXT,
          dueDate TEXT,
          paymentTerm TEXT,
          userName TEXT,
          createdBy TEXT,
          deviceId TEXT,
          totalVat REAL,
          totalDiscount REAL,
          grandTotal REAL,
          createdAt TEXT,
          status TEXT,
          isSynced INTEGER DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiInvoiceLines (
          lineId INTEGER PRIMARY KEY AUTOINCREMENT,
          lineNo INTEGER DEFAULT 0,
          invoiceId TEXT,
          sku TEXT,
          name TEXT,
          quantity REAL,
          basePrice REAL,
          discountAmount REAL,
          vatAmount REAL,
          total REAL,
          pricingSource TEXT DEFAULT "",
          discountAmountFlat REAL DEFAULT 0,
          priceListCode TEXT DEFAULT "",
          reasonType INTEGER DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSiPayments (
          paymentId INTEGER PRIMARY KEY AUTOINCREMENT,
          invoiceId TEXT,
          method TEXT,
          amount REAL,
          bankCode TEXT,
          bankName TEXT,
          chequeNumber TEXT,
          chequeDate TEXT,
          qrTransactionRef TEXT
        )
      ''');
    }
    if (oldVersion < 59) {
      debugPrint('DB Upgrade: Adding outstandingBalance to tbl_si_customers (v59)');
      try {
        await db.execute(
          'ALTER TABLE $tableSalesInvoiceCustomers ADD COLUMN outstandingBalance REAL DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v59: $e");
      }
    }
    if (oldVersion < 30) {
      debugPrint('DB Upgrade: Creating Delivery Scans table (v30)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableDeliveryScans (
          $colDelScanPayload TEXT,
          $colDelScanSoNumber TEXT,
          $colDelScanTimestamp TEXT,
          PRIMARY KEY ($colDelScanPayload, $colDelScanSoNumber)
        )
      ''');
    }
    if (oldVersion < 31) {
      debugPrint('DB Upgrade: Adding lot column to scans (v31)');
      await db.execute('ALTER TABLE $tableScans ADD COLUMN $columnLot TEXT');
    }
    if (oldVersion < 32) {
      debugPrint('DB Upgrade: Adding is_processed to tbl_sales_orders (v32)');
      try {
        await db.execute(
          'ALTER TABLE $tableOrders ADD COLUMN $colIsProcessed INTEGER DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v32: $e");
      }
    }
    if (oldVersion < 2) {
      try {
        await db.execute(
          'ALTER TABLE $tableScans ADD COLUMN $columnIsReflected INTEGER DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v2: $e");
      }
    }
    if (oldVersion < 3) {
      // Adding sync_id to scans and is_prepared to details
      try {
        await db.execute(
          'ALTER TABLE $tableScans ADD COLUMN $columnSyncId TEXT',
        );
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetIsPrepared INTEGER DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error: $e");
      }
    }

    // Version 6: Add Sync History table
    if (oldVersion < 6) {
      debugPrint("DB Upgrade: Creating Sync History table (Version 6)");
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSyncHistory (
          $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
          $colSyncTimestamp TEXT NOT NULL,
          $colSyncStatus TEXT NOT NULL,
          $colSyncMessage TEXT,
          $colSyncCounts TEXT
        )
      ''');
    }

    // Version 7: Add isSynced column to Orders (for Internal Cut/Bulk)
    if (oldVersion < 7) {
      debugPrint('DB Upgrade: Checking for isSynced in tbl_sales_orders (v7)');
      var tableInfo = await db.rawQuery('PRAGMA table_info($tableOrders)');
      bool columnExists = tableInfo.any((col) => col['name'] == columnIsSynced);
      if (!columnExists) {
        await db.execute(
          'ALTER TABLE $tableOrders ADD COLUMN $columnIsSynced INTEGER NOT NULL DEFAULT 0',
        );
      }
    }

    if (oldVersion < 8) {
      debugPrint(
        'DB Upgrade: Adding persistent metrics to tbl_sales_order_details (v8)',
      );
      var tableInfo = await db.rawQuery('PRAGMA table_info($tableDetails)');

      if (!tableInfo.any((col) => col['name'] == colDetScanned)) {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetScanned REAL DEFAULT 0',
        );
      }
      if (!tableInfo.any((col) => col['name'] == 'remaining')) {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN remaining REAL DEFAULT 0',
        );
      }
    }

    if (oldVersion < 9) {
      debugPrint('DB Upgrade: Adding isReflected to tbl_scans (v9)');
      var tableInfo = await db.rawQuery('PRAGMA table_info($tableScans)');
      if (!tableInfo.any((col) => col['name'] == 'isReflected')) {
        await db.execute(
          'ALTER TABLE $tableScans ADD COLUMN isReflected INTEGER NOT NULL DEFAULT 0',
        );
      }
    }

    if (oldVersion < 10) {
      debugPrint('DB Upgrade: Creating Enterprise Performance Indexes (v10)');
      // Composite index for reconciliation query optimization
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_scans_reconciliation ON $tableScans($columnSoNumber, $columnProductCode, $columnIsReflected)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_details_reconciliation ON $tableDetails($colDetSoNum, $colDetItemCode)',
      );
    }

    if (oldVersion < 11) {
      debugPrint('DB Upgrade: Creating Product Master table (v11)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableProducts (
          $colProdCode TEXT PRIMARY KEY,
          $colProdDesc TEXT,
          $colProdStu TEXT,
          $colProdSau TEXT
        )
      ''');
    }

    if (oldVersion < 12) {
      debugPrint(
        'DB Upgrade: Adding UNIQUE constraints for incremental sync (v12)',
      );
      // SQLite doesn't support directly adding constraints to existing tables easily
      // We will create temporary tables or just ensure indexes exist if they are enough,
      // but for proper UPSERT (ConflictAlgorithm.replace), we need UNIQUE constraints.

      // For Orders
      await db.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_unq_num ON $tableOrders($colOrderNum)',
      );

      // For Details
      await db.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_details_unq_composite ON $tableDetails($colDetSoNum, $colDetItemCode)',
      );
    }

    if (oldVersion < 13) {
      debugPrint('DB Upgrade: Adding site tracking to Sync History (v13)');
      try {
        await db.execute(
          'ALTER TABLE $tableSyncHistory ADD COLUMN $colSyncSite TEXT',
        );
      } catch (e) {
        debugPrint("Migration error v13 (site): $e");
      }
      // PERFORMANCE: Index on isSynced for faster batching
      try {
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_scans_is_synced ON $tableScans($columnIsSynced)',
        );
      } catch (e) {
        debugPrint("Migration error v13 (index): $e");
      }
    }

    if (oldVersion < 14) {
      try {
        await db.execute('ALTER TABLE $tableScans ADD COLUMN $columnSite TEXT');
      } catch (e) {
        debugPrint("Migration error v14: $e");
      }
    }

    if (oldVersion < 15) {
      debugPrint(
        'DB Upgrade: Adding extended detail tracking to tbl_sales_order_details (v15)',
      );
      final columns = [
        colDetSite,
        colDetLocation,
        colDetLot,
        colDetWarehouse,
        colDetWarehouseName,
        colDetLocationType,
        colDetLocationTypeName,
      ];
      for (var column in columns) {
        try {
          await db.execute('ALTER TABLE $tableDetails ADD COLUMN $column TEXT');
        } catch (e) {
          debugPrint("Migration error v15 ($column): $e");
        }
      }
    }

    if (oldVersion < 16) {
      debugPrint(
        'DB Upgrade: Ensuring columns exist in tbl_sales_order_details (v16)',
      );
      // Re-run the same columns in case v15 was skipped or failed on some devices
      // Wrapped in try-catch to avoid crashing if they already exist from a partially failed v15
      final columnsToAdd = [
        colDetSite,
        colDetLocation,
        colDetLot,
        colDetWarehouse,
        colDetWarehouseName,
        colDetLocationType,
        colDetLocationTypeName,
      ];

      for (var column in columnsToAdd) {
        try {
          await db.execute('ALTER TABLE $tableDetails ADD COLUMN $column TEXT');
        } catch (e) {
          debugPrint('Column $column might already exist: $e');
        }
      }
    }

    if (oldVersion < 17) {
      debugPrint('DB Upgrade: Creating Sites table (v17)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSites (
          $colCode TEXT PRIMARY KEY,
          $colName TEXT
        )
      ''');
    }

    if (oldVersion < 18) {
      debugPrint('DB Upgrade: Adding isPrepared column to details table (v18)');
      try {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetIsPrepared INTEGER DEFAULT 0',
        );
      } catch (e) {
        debugPrint('Column $colDetIsPrepared might already exist: $e');
      }
    }

    if (oldVersion < 19) {
      debugPrint('DB Upgrade: Creating Lots table (v19)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableLots (
          $colLotItemCode TEXT,
          $colLotSiteCode TEXT,
          $colLotNumber TEXT,
          PRIMARY KEY ($colLotItemCode, $colLotSiteCode, $colLotNumber)
        )
      ''');
    }
    if (oldVersion < 20) {
      debugPrint('DB Upgrade: Creating locations site index (v20)');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_locations_site ON $tableLocations($colLocSite)',
      );
    }

    if (oldVersion < 21) {
      debugPrint(
        'DB Upgrade: Adding isSynced to tbl_sales_order_details (v21)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $columnIsSynced INTEGER NOT NULL DEFAULT 1',
        );
      } catch (e) {
        debugPrint("Migration error v21: $e");
      }
    }

    if (oldVersion < 22) {
      debugPrint('DB Upgrade: Adding unit column to details table (v22)');
      try {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetUnit TEXT DEFAULT "KG"',
        );
      } catch (e) {
        debugPrint("Migration error v22: $e");
      }
    }
    if (oldVersion < 23) {
      debugPrint('DB Upgrade: Adding barcode and quantity extensions (v23)');
      // For scans
      var scansInfo = await db.rawQuery('PRAGMA table_info($tableScans)');
      if (!scansInfo.any((col) => col['name'] == columnManufacturedQuantity)) {
        await db.execute(
          'ALTER TABLE $tableScans ADD COLUMN $columnManufacturedQuantity REAL DEFAULT 0',
        );
      }

      // For products
      var productsInfo = await db.rawQuery('PRAGMA table_info($tableProducts)');
      if (!productsInfo.any((col) => col['name'] == colProdStandardWeight)) {
        await db.execute(
          'ALTER TABLE $tableProducts ADD COLUMN $colProdStandardWeight REAL DEFAULT 0',
        );
      }
      if (!productsInfo.any((col) => col['name'] == colProdBarcode)) {
        await db.execute(
          'ALTER TABLE $tableProducts ADD COLUMN $colProdBarcode TEXT',
        );
      }
    }
    if (oldVersion < 24) {
      debugPrint(
        'DB Upgrade: Adding is_prepared_for_shipment to tbl_sales_orders (v24)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableOrders ADD COLUMN $colIsPreparedForShipment INTEGER DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v24: $e");
      }
    }

    if (oldVersion < 25) {
      debugPrint(
        'DB Upgrade: Adding is_validated to tbl_sales_order_details (v25)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetIsValidated INTEGER DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v25: $e");
      }
    }

    if (oldVersion < 26) {
      debugPrint('DB Upgrade: Creating Label Audits table (v26)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableLabelAudits (
          $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
          $colLabelId TEXT UNIQUE,
          $colReferenceNumber TEXT,
          $colLabelType TEXT,
          $colProductCode TEXT,
          $colCustomerName TEXT,
          $columnQuantity REAL,
          $colManifestJson TEXT,
          $colPrintedBy TEXT,
          $colCreatedAt TEXT,
          $columnIsSynced INTEGER NOT NULL DEFAULT 0
        )
      ''');
    }

    if (oldVersion < 27) {
      debugPrint('DB Upgrade: Creating Global Settings table (v27)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableGlobalSettings (
          $colSettingKey TEXT PRIMARY KEY,
          $colSettingValue TEXT,
          $colSettingIsSynced INTEGER NOT NULL DEFAULT 0,
          $colSettingLastUpdated TEXT,
          $colSettingUpdatedBy TEXT
        )
      ''');
    }

    if (oldVersion < 28) {
      debugPrint('DB Upgrade: Adding UpdatedBy to Global Settings (v28)');
      try {
        await db.execute(
          'ALTER TABLE $tableGlobalSettings ADD COLUMN $colSettingUpdatedBy TEXT',
        );
      } catch (e) {
        debugPrint(e.toString());
      }
    }

    if (oldVersion < 29) {
      debugPrint(
        'DB Upgrade: Converting Global Settings to append-only ledger (v29)',
      );
      await db.execute(
        'ALTER TABLE $tableGlobalSettings RENAME TO ${tableGlobalSettings}_old',
      );
      await db.execute('''
        CREATE TABLE $tableGlobalSettings (
          $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
          $colSettingKey TEXT,
          $colSettingValue TEXT,
          $colSettingIsSynced INTEGER NOT NULL DEFAULT 0,
          $colSettingLastUpdated TEXT,
          $colSettingUpdatedBy TEXT,
          $colSettingAction TEXT
        )
      ''');
      await db.execute('''
        INSERT INTO $tableGlobalSettings ($colSettingKey, $colSettingValue, $colSettingIsSynced, $colSettingLastUpdated, $colSettingUpdatedBy, $colSettingAction)
        SELECT $colSettingKey, $colSettingValue, $colSettingIsSynced, $colSettingLastUpdated, $colSettingUpdatedBy, 'INSERT'
        FROM ${tableGlobalSettings}_old
      ''');
      await db.execute('DROP TABLE ${tableGlobalSettings}_old');
    }
    if (oldVersion < 33) {
      debugPrint('DB Upgrade: Creating Work Orders cache table (v33)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableWorkOrders (
          $colWoWorkOrder   TEXT PRIMARY KEY,
          $colWoProduct     TEXT,
          $colWoReleasedQty REAL,
          $colWoUnit        TEXT,
          $colWoTrackingNum TEXT,
          $colWoDate        TEXT,
          $colWoCachedAt    TEXT
        )
      ''');
    }

    if (oldVersion < 34) {
      debugPrint('DB Upgrade: Creating Staging EOD table (v34)');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableStagingEod (
          $columnId TEXT PRIMARY KEY,
          $columnSoNumber TEXT,
          $columnProductCode TEXT,
          $columnManufacturedQuantity REAL,
          $columnTimestamp TEXT,
          $colDetUnit TEXT,
          $columnLocationCode TEXT,
          $columnItemStatus TEXT,
          expiryDate TEXT,
          location2 TEXT,
          location3 TEXT,
          createdAt TEXT,
          $columnIsSynced INTEGER DEFAULT 0
        )
      ''');
    }

    if (oldVersion < 35) {
      debugPrint(
        'DB Upgrade: Creating EOD Status and Offline Audit tables (v35)',
      );
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableEodStatus (
          productionDate TEXT PRIMARY KEY,
          workOrder TEXT,
          completedAt TEXT,
          completedBy TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableOfflineAuditLogs (
          $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
          entity TEXT,
          action TEXT,
          payload TEXT,
          timestamp TEXT,
          $columnIsSynced INTEGER DEFAULT 0
        )
      ''');
    }

    if (oldVersion < 36) {
      debugPrint('DB Upgrade: Adding customer info to details table (v36)');
      try {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetCustomerCode TEXT',
        );
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetCustomerName TEXT',
        );
      } catch (e) {}
    }
    if (oldVersion < 37) {
      debugPrint(
        'DB Upgrade: Adding salesman column to tbl_sales_orders (v37)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableOrders ADD COLUMN $colSalesman TEXT',
        );
      } catch (e) {
        debugPrint("Migration error v37: $e");
      }
    }

    if (oldVersion < 38) {
      debugPrint(
        'DB Upgrade: Adding rep0/rep1 columns to tbl_sales_orders (v38)',
      );
      try {
        await db.execute('ALTER TABLE $tableOrders ADD COLUMN $colRep0 TEXT');
        await db.execute('ALTER TABLE $tableOrders ADD COLUMN $colRep1 TEXT');
      } catch (e) {
        debugPrint("Migration error v38: $e");
      }
    }

    if (oldVersion < 39) {
      debugPrint('DB Upgrade: Adding EA quantity tracking (v39)');
      try {
        await db.execute(
          'ALTER TABLE $tableScans ADD COLUMN $columnEaQuantity REAL DEFAULT 0',
        );
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetEaScanned REAL DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v39: $e");
      }
    }
    if (oldVersion < 41) {
      debugPrint(
        'DB Upgrade: Ensuring ea_quantity exists in tbl_staging_eod (v41)',
      );
      try {
        var columns = await db.rawQuery('PRAGMA table_info($tableStagingEod)');
        if (!columns.any((c) => c['name'] == columnEaQuantity)) {
          await db.execute(
            'ALTER TABLE $tableStagingEod ADD COLUMN $columnEaQuantity REAL DEFAULT 0',
          );
        }
      } catch (e) {
        debugPrint("Migration error v41: $e");
      }
    }
    if (oldVersion < 42) {
      debugPrint('DB Upgrade: Adding barcode column to tbl_scans (v42)');
      try {
        await db.execute(
          'ALTER TABLE $tableScans ADD COLUMN $columnBarcode TEXT',
        );
      } catch (e) {
        debugPrint("Migration error v42: $e");
      }
    }
    if (oldVersion < 43) {
      debugPrint(
        'DB Upgrade: Adding createdAt to tbl_sales_order_details (v43)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableDetails ADD COLUMN $colDetCreatedAt TEXT',
        );
      } catch (e) {
        debugPrint("Migration error v43: $e");
      }
    }
    if (oldVersion < 44) {
      debugPrint(
        'DB Upgrade: Adding deviceId column to Label Audits and Offline Audit Logs (v44)',
      );
      try {
        var labelColumns = await db.rawQuery(
          'PRAGMA table_info($tableLabelAudits)',
        );
        if (!labelColumns.any((c) => c['name'] == 'deviceId')) {
          await db.execute(
            'ALTER TABLE $tableLabelAudits ADD COLUMN deviceId TEXT',
          );
        }
      } catch (e) {
        debugPrint("Migration error v44 label audits: $e");
      }
      try {
        var auditColumns = await db.rawQuery(
          'PRAGMA table_info($tableOfflineAuditLogs)',
        );
        if (!auditColumns.any((c) => c['name'] == 'deviceId')) {
          await db.execute(
            'ALTER TABLE $tableOfflineAuditLogs ADD COLUMN deviceId TEXT',
          );
        }
      } catch (e) {
        debugPrint("Migration error v44 offline audits: $e");
      }
    }
    if (oldVersion < 45) {
      debugPrint('DB Upgrade: Adding lot column to tbl_staging_eod (v45)');
      try {
        var columns = await db.rawQuery('PRAGMA table_info($tableStagingEod)');
        if (!columns.any((c) => c['name'] == columnLot)) {
          await db.execute(
            'ALTER TABLE $tableStagingEod ADD COLUMN $columnLot TEXT',
          );
        }
      } catch (e) {
        debugPrint("Migration error v45: $e");
      }
    }
    if (oldVersion < 46) {
      debugPrint(
        'DB Upgrade: Adding colDeviceId column to tbl_label_audits (v46)',
      );
      try {
        var labelColumns = await db.rawQuery(
          'PRAGMA table_info($tableLabelAudits)',
        );
        if (!labelColumns.any((c) => c['name'] == colDeviceId)) {
          await db.execute(
            'ALTER TABLE $tableLabelAudits ADD COLUMN $colDeviceId TEXT',
          );
        }
      } catch (e) {
        debugPrint("Migration error v46 label audits: $e");
      }
    }
    if (oldVersion < 47) {
      debugPrint('DB Upgrade: Adding colDeviceId to transaction tables (v47)');
      try {
        final tables = [tableScans, tableOrders, tableDetails, tableStagingEod];
        for (final table in tables) {
          var columns = await db.rawQuery('PRAGMA table_info($table)');
          if (!columns.any((c) => c['name'] == colDeviceId)) {
            await db.execute('ALTER TABLE $table ADD COLUMN $colDeviceId TEXT');
          }
        }
      } catch (e) {
        debugPrint("Migration error v47: $e");
      }
    }
    if (oldVersion < 48) {
      debugPrint('DB Upgrade: Creating tableX3SoapAudits (v48)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableX3SoapAudits (
            $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
            $columnTimestamp TEXT NOT NULL,
            endpoint TEXT,
            status TEXT,
            message TEXT,
            $colDeviceId TEXT,
            username TEXT
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v48: $e");
      }
    }
    if (oldVersion < 49) {
      debugPrint('DB Upgrade: Creating tableEodProcessAudits (v49)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableEodProcessAudits (
            id TEXT PRIMARY KEY,
            eodDate TEXT NOT NULL UNIQUE,
            workOrderNumber TEXT NOT NULL,
            triggeredBy TEXT NOT NULL,
            deviceId TEXT NOT NULL,
            timestamp TEXT NOT NULL,
            isSynced INTEGER NOT NULL DEFAULT 0
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v49: $e");
      }
    }
    if (oldVersion < 50) {
      debugPrint(
        'DB Upgrade: Adding isDeactivated to tableEodProcessAudits (v50)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableEodProcessAudits ADD COLUMN isDeactivated INTEGER NOT NULL DEFAULT 0',
        );
      } catch (e) {
        debugPrint("Migration error v50: $e");
      }
    }
    if (oldVersion < 51) {
      debugPrint('DB Upgrade: Adding last_sync_time to tableCachedUsers (v51)');
      try {
        await db.execute(
          'ALTER TABLE $tableCachedUsers ADD COLUMN $colLastSyncTime TEXT',
        );
      } catch (e) {
        debugPrint("Migration error v51: $e");
      }
    }
    if (oldVersion < 52) {
      debugPrint('DB Upgrade: Creating Sales Invoice Customers table (v52)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSalesInvoiceCustomers (
            $colCode TEXT PRIMARY KEY,
            $colName TEXT NOT NULL,
            paymentTerm TEXT,
            creditLimit REAL,
            statusFlag INTEGER,
            $columnIsSynced INTEGER NOT NULL DEFAULT 1
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v52: $e");
      }
    }
    if (oldVersion < 53) {
      debugPrint('DB Upgrade: Creating Sales Invoice Products table (v53)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSalesInvoiceProducts (
            $colSiProdSku TEXT PRIMARY KEY,
            $colSiProdName TEXT NOT NULL,
            $colSiProdStockQty REAL,
            $colSiProdWarehouse TEXT,
            $colSiProdIsSynced INTEGER NOT NULL DEFAULT 1
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v53: $e");
      }
    }
    if (oldVersion < 54) {
      debugPrint(
        'DB Upgrade: Adding stock unit column to sales invoice products (v54)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableSalesInvoiceProducts ADD COLUMN $colSiProdSalesUnit TEXT',
        );
      } catch (e) {
        debugPrint("Migration error v54: $e");
      }
    }
    if (oldVersion < 55) {
      debugPrint(
        'DB Upgrade: Creating Sales Invoice Item Stock Details table (v55)',
      );
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSalesInvoiceItemStockDetails (
            itemCode TEXT,
            lotNumber TEXT,
            warehouse TEXT,
            location TEXT,
            locationType TEXT,
            isSynced INTEGER NOT NULL DEFAULT 1,
            createdAt TEXT,
            updatedAt TEXT,
            deviceId TEXT,
            PRIMARY KEY (itemCode, lotNumber, location, warehouse)
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v55: $e");
      }
    }
    if (oldVersion < 56) {
      debugPrint(
        'DB Upgrade: Adding warehouseName column to sales invoice item stock details (v56)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN warehouseName TEXT DEFAULT ""',
        );
      } catch (e) {
        debugPrint("Migration error v56: $e");
      }
    }
    if (oldVersion < 57) {
      debugPrint(
        'DB Upgrade: Adding itemName and totalQty to sales invoice item stock details (v57)',
      );
      try {
        await db.execute(
          'ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN itemName TEXT DEFAULT ""',
        );
        await db.execute(
          'ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN totalQty REAL DEFAULT 0.0',
        );
      } catch (e) {
        debugPrint("Migration error v57: $e");
      }
      if (oldVersion < 58) {
        debugPrint('DB Upgrade: Adding VAT matrix tables and fields (v58)');
        try {
          await db.execute(
            'ALTER TABLE $tableSalesInvoiceCustomers ADD COLUMN taxRule TEXT DEFAULT ""',
          );
          await db.execute(
            'ALTER TABLE $tableSalesInvoiceItemStockDetails ADD COLUMN taxLevel TEXT DEFAULT ""',
          );
          await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableTaxMatrix (
            $colTaxMatrixCustomerRule TEXT,
            $colTaxMatrixItemLevel TEXT,
            $colTaxMatrixTaxCode TEXT,
            PRIMARY KEY ($colTaxMatrixCustomerRule, $colTaxMatrixItemLevel)
          )
        ''');
          await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableTaxRates (
            $colTaxRateTaxCode TEXT PRIMARY KEY,
            $colTaxRateDescription TEXT,
            $colTaxRatePercent REAL
          )
        ''');
        } catch (e) {
          debugPrint("Migration error v58: $e");
        }
      }
    }
    
    if (oldVersion < 61) {
      debugPrint('DB Upgrade: Adding audit fields to tbl_si_invoices (v61)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN transactionType TEXT DEFAULT "INVOICE"');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN createdByUserId TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN createdByUserName TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN deviceId TEXT');
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN appVersion TEXT');
      } catch (e) {
        debugPrint("Migration error v61: $e");
      }
    }
    if (oldVersion < 66) {
      debugPrint('DB Upgrade: Adding location to tbl_si_invoice_lines (v66)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoiceLines ADD COLUMN location TEXT');
      } catch (e) {
        debugPrint("Migration error v66: $e");
      }
    }
    if (oldVersion < 70) {
      debugPrint('DB Upgrade: Creating tbl_price_lists (v70)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tablePriceLists (
            pliCode TEXT,
            priority INTEGER,
            ruleType INTEGER,
            isQtyBased INTEGER,
            focType INTEGER,
            fil0 TEXT,
            fld0 TEXT,
            fil1 TEXT,
            fld1 TEXT,
            matchKey1 TEXT,
            matchKey2 TEXT,
            basePrice REAL,
            discountPct REAL,
            discountAmt REAL,
            focQtyMin REAL,
            focQtyBkt REAL,
        focAmtMin REAL,
        focAmtBkt REAL,
            focItmRef TEXT,
            focQty REAL,
            minQty REAL,
            maxQty REAL,
            validFrom TEXT,
            validTo TEXT,
        reasonType INTEGER
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v70: $e");
      }
    }
    if (oldVersion < 71) {
      debugPrint('DB Upgrade: Adding bcgcod and tsccod to tbl_si_customers (v71)');
      try {
        await db.execute('ALTER TABLE $tableSalesInvoiceCustomers ADD COLUMN bcgcod TEXT');
        await db.execute('ALTER TABLE $tableSalesInvoiceCustomers ADD COLUMN tsccod TEXT');
      } catch (e) {
        debugPrint("Migration error v71: $e");
      }
    }
    if (oldVersion < 78) {
      debugPrint('DB Upgrade: Adding bpcsho to tbl_si_customers (v78)');
      try {
        await db.execute('ALTER TABLE $tableSalesInvoiceCustomers ADD COLUMN bpcsho TEXT');
      } catch (e) {
        debugPrint("Migration error v78: $e");
      }
    }
    if (oldVersion < 79) {
      debugPrint('DB Upgrade: Creating Credit Note tables (v79)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiCreditNotes (
            creditNoteId TEXT PRIMARY KEY,
            creditNoteType TEXT NOT NULL,
            x3CreditNoteType TEXT DEFAULT 'CRN',
            salesSite TEXT NOT NULL,
            customerCode TEXT NOT NULL,
            customerName TEXT NOT NULL,
            currency TEXT DEFAULT 'MUR',
            grandTotal REAL NOT NULL,
            originalInvoiceId TEXT,
            linkedInvoiceIds TEXT,
            settlementType TEXT NOT NULL,
            reference TEXT,
            isSynced INTEGER DEFAULT 0,
            x3DocumentId TEXT,
            createdAt TEXT NOT NULL,
            createdBy TEXT NOT NULL,
            deviceId TEXT,
            reason TEXT,
            salesRep TEXT,
            transactionMode TEXT DEFAULT '1'
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiCreditNoteLines (
            lineId INTEGER PRIMARY KEY AUTOINCREMENT,
            creditNoteId TEXT NOT NULL,
            lineNo INTEGER NOT NULL,
            quantity REAL NOT NULL,
            originInvoiceId TEXT,
            originLineNo INTEGER,
            standaloneSku TEXT,
            standaloneName TEXT,
            standaloneSalesUnit TEXT,
            standalonePrice REAL,
            standaloneTaxRule TEXT,
            standaloneLot TEXT,
            standaloneWarehouse TEXT,
            standaloneCce0 TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableSiCreditNoteRefunds (
            refundId INTEGER PRIMARY KEY AUTOINCREMENT,
            creditNoteId TEXT NOT NULL,
            method TEXT NOT NULL,
            amount REAL NOT NULL,
            bankCode TEXT,
            bankName TEXT,
            chequeNumber TEXT,
            chequeDate TEXT
          )
        ''');
      } catch (e) {
        debugPrint("Migration error v79: $e");
      }
    }
    if (oldVersion < 92) {
      debugPrint('DB Upgrade: Adding x3DocumentId to tbl_si_invoices and tbl_si_credit_notes (v92)');
      try {
        await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN x3DocumentId TEXT');
      } catch (e) {
        debugPrint("Migration error v92 tbl_si_invoices: $e");
      }
      try {
        await db.execute('ALTER TABLE $tableSiCreditNotes ADD COLUMN x3DocumentId TEXT');
      } catch (e) {
        debugPrint("Migration error v92 tbl_si_credit_notes: $e");
      }
    }
    if (oldVersion < 93) {
      debugPrint('DB Upgrade: Adding payment and refund sync columns (v93)');
      final paymentCols = [
        ('isSynced', 'INTEGER DEFAULT 0'),
        ('x3PaymentId', 'TEXT'),
        ('x3InvoiceDocumentId', 'TEXT'),
        ('syncError', 'TEXT'),
        ('createdAt', 'TEXT'),
        ('deviceId', 'TEXT'),
        ('userName', 'TEXT'),
        ('salesSite', 'TEXT'),
        ('customerCode', 'TEXT'),
      ];
      for (final col in paymentCols) {
        try {
          await db.execute('ALTER TABLE $tableSiPayments ADD COLUMN ${col.$1} ${col.$2}');
        } catch (_) {}
      }

      final refundCols = [
        ('isSynced', 'INTEGER DEFAULT 0'),
        ('x3PaymentId', 'TEXT'),
        ('syncError', 'TEXT'),
        ('createdAt', 'TEXT'),
        ('deviceId', 'TEXT'),
        ('userName', 'TEXT'),
        ('salesSite', 'TEXT'),
        ('customerCode', 'TEXT'),
      ];
      for (final col in refundCols) {
        try {
          await db.execute('ALTER TABLE $tableSiCreditNoteRefunds ADD COLUMN ${col.$1} ${col.$2}');
        } catch (_) {}
      }
    }
    if (oldVersion < 95) {
      debugPrint('DB Upgrade: Adding stockTransaction to tbl_si_credit_notes (v95)');
      await _safeAddColumn(db, tableSiCreditNotes, 'stockTransaction', 'INTEGER DEFAULT 0');
    }
    if (oldVersion < 96) {
      debugPrint('DB Upgrade: Adding stockStatus to tbl_si_item_stock_details (v96)');
      await _safeAddColumn(db, tableSalesInvoiceItemStockDetails, 'stockStatus', "TEXT DEFAULT 'A'");
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS tbl_si_item_stock_details_new (
            itemCode TEXT,
            itemName TEXT,
            lotNumber TEXT,
            warehouse TEXT,
            warehouseName TEXT,
            location TEXT,
            locationType TEXT,
            totalQty REAL,
            taxLevel TEXT,
            cce0 TEXT,
            salesUnit TEXT,
            barcode TEXT DEFAULT "",
            siteCode TEXT DEFAULT "",
            stockStatus TEXT DEFAULT 'A',
            isSynced INTEGER NOT NULL DEFAULT 1,
            createdAt TEXT,
            updatedAt TEXT,
            deviceId TEXT,
            PRIMARY KEY (itemCode, lotNumber, location, warehouse, stockStatus)
          )
        ''');
        await db.execute('''
          INSERT OR REPLACE INTO tbl_si_item_stock_details_new 
          (itemCode, itemName, lotNumber, warehouse, warehouseName, location, locationType, totalQty, taxLevel, cce0, salesUnit, barcode, siteCode, stockStatus, isSynced, createdAt, updatedAt, deviceId)
          SELECT itemCode, itemName, lotNumber, warehouse, warehouseName, location, locationType, totalQty, taxLevel, cce0, salesUnit, barcode, siteCode, COALESCE(stockStatus, 'A'), isSynced, createdAt, updatedAt, deviceId
          FROM $tableSalesInvoiceItemStockDetails
        ''');
        await db.execute('DROP TABLE $tableSalesInvoiceItemStockDetails');
        await db.execute('ALTER TABLE tbl_si_item_stock_details_new RENAME TO $tableSalesInvoiceItemStockDetails');
      } catch (e) {
        debugPrint('Migration error v96: $e');
        await _safeAddColumn(db, tableSalesInvoiceItemStockDetails, 'stockStatus', "TEXT DEFAULT 'A'");
      }
    }
    if (oldVersion < 100) {
      debugPrint('DB Upgrade: Migrating $tableLocations to composite (location, site) primary key (v100)');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS tbl_locations_new (
            $colLocCode TEXT NOT NULL,
            $colLocWrh TEXT,
            $colLocWrhName TEXT,
            $colLocType TEXT,
            $colLocTypeName TEXT,
            $colLocSite TEXT NOT NULL DEFAULT 'POD',
            PRIMARY KEY ($colLocCode, $colLocSite)
          )
        ''');
        await db.execute('''
          INSERT OR REPLACE INTO tbl_locations_new
          ($colLocCode, $colLocWrh, $colLocWrhName, $colLocType, $colLocTypeName, $colLocSite)
          SELECT
            TRIM($colLocCode),
            $colLocWrh,
            $colLocWrhName,
            $colLocType,
            $colLocTypeName,
            UPPER(COALESCE(NULLIF(TRIM($colLocSite), ''), 'POD'))
          FROM $tableLocations
          WHERE $colLocCode IS NOT NULL AND TRIM($colLocCode) != ''
        ''');
        await db.execute('DROP TABLE IF EXISTS $tableLocations');
        await db.execute('ALTER TABLE tbl_locations_new RENAME TO $tableLocations');
      } catch (e) {
        debugPrint('Migration error v100 ($tableLocations): $e');
      }
    }
    if (oldVersion < 101) {
      debugPrint('DB Upgrade: Creating lorry stock lookup index on $tableSalesInvoiceItemStockDetails (v101)');
      try {
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_si_stock_lorry_lookup
          ON $tableSalesInvoiceItemStockDetails (siteCode, warehouse, location, stockStatus, itemCode)
        ''');
      } catch (e) {
        debugPrint('Migration error v101 ($tableSalesInvoiceItemStockDetails index): $e');
      }
    }

    if (oldVersion < 102) {
      debugPrint('DB Upgrade: Adding MRA/HEP fiscalisation columns (v102)');
      await _safeAddColumn(db, tableSiInvoices, 'isFiscalised', 'INTEGER DEFAULT 0');
      await _safeAddColumn(db, tableSiInvoices, 'fiscalQrBase64', 'TEXT');
      await _safeAddColumn(db, tableSiInvoices, 'fiscalIrn', 'TEXT');
      await _safeAddColumn(db, tableSiInvoices, 'fiscalAt', 'TEXT');
      await _safeAddColumn(db, tableSiInvoices, 'fiscalHepId', 'TEXT');
      await _safeAddColumn(db, tableSiCreditNotes, 'isFiscalised', 'INTEGER DEFAULT 0');
      await _safeAddColumn(db, tableSiCreditNotes, 'fiscalQrBase64', 'TEXT');
      await _safeAddColumn(db, tableSiCreditNotes, 'fiscalIrn', 'TEXT');
      await _safeAddColumn(db, tableSiCreditNotes, 'fiscalAt', 'TEXT');
      await _safeAddColumn(db, tableSiCreditNotes, 'fiscalHepId', 'TEXT');
      await _safeAddColumn(db, tableSalesInvoiceCustomers, 'transactionType', 'TEXT');
      await _safeAddColumn(db, tableSalesInvoiceCustomers, 'tan', 'TEXT');
      await _safeAddColumn(db, tableSalesInvoiceCustomers, 'brn', 'TEXT');
      await _safeAddColumn(db, tableSalesInvoiceCustomers, 'nic', 'TEXT');
      await _safeAddColumn(db, tableSalesInvoiceCustomers, 'address', 'TEXT');
      await _safeAddColumn(db, tableDeviceLocations, 'ebsCounterNo', "TEXT DEFAULT '1'");
    }

    if (oldVersion < 103) {
      debugPrint('DB Upgrade: Normalizing lorry stock columns & adding indexed lookup paths (v103)');
      try {
        await db.execute('''
          UPDATE $tableSalesInvoiceItemStockDetails
          SET siteCode = UPPER(TRIM(COALESCE(siteCode, ''))),
              warehouse = UPPER(TRIM(COALESCE(warehouse, ''))),
              location = UPPER(TRIM(COALESCE(location, ''))),
              stockStatus = UPPER(TRIM(COALESCE(NULLIF(TRIM(stockStatus), ''), 'A')))
        ''');
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_si_stock_loc_status
          ON $tableSalesInvoiceItemStockDetails (location, stockStatus, itemCode)
        ''');
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_si_stock_wrh_status
          ON $tableSalesInvoiceItemStockDetails (warehouse, stockStatus, itemCode)
        ''');
      } catch (e) {
        debugPrint('Migration error v103 ($tableSalesInvoiceItemStockDetails): $e');
      }
    }

    if (oldVersion < 104) {
      debugPrint('DB Upgrade: Creating case-insensitive customer name index (v104)');
      try {
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_si_customers_name
          ON $tableSalesInvoiceCustomers ($colName COLLATE NOCASE)
        ''');
      } catch (e) {
        debugPrint('Migration error v104 ($tableSalesInvoiceCustomers index): $e');
      }
    }

    if (oldVersion < 105) {
      debugPrint('DB Upgrade: Adding offline-first balance & multi-invoice receipt grouping columns (v105)');
      await _safeAddColumn(db, tableSalesInvoiceCustomers, 'x3OutstandingBalance', 'REAL');
      await _safeAddColumn(db, tableSiOpenInvoicePayments, 'receiptRef', 'TEXT');
      await _safeAddColumn(db, tableSiOpenInvoicePayments, 'isPostedToX3', 'INTEGER NOT NULL DEFAULT 0');
      await _safeAddColumn(db, tableSiOpenInvoicePayments, 'x3JournalDocId', 'TEXT');
      try {
        await db.execute(
          'UPDATE $tableSalesInvoiceCustomers SET x3OutstandingBalance = outstandingBalance WHERE x3OutstandingBalance IS NULL',
        );
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_open_inv_pay_receipt_ref ON $tableSiOpenInvoicePayments(receiptRef)',
        );
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_open_inv_pay_post_state ON $tableSiOpenInvoicePayments(customerNo, isPostedToX3)',
        );
      } catch (e) {
        debugPrint('Migration error v105 indexes/backfill: $e');
      }
    }

    if (oldVersion < 106) {
      debugPrint('DB Upgrade: Adding per-device fiscalisation toggle & permissions cache table (v106)');
      await _safeAddColumn(db, tableDeviceLocations, 'isFiscalisationEnabled', 'INTEGER NOT NULL DEFAULT 1');
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableDevicePermissions (
            deviceId TEXT NOT NULL,
            permissionKey TEXT NOT NULL,
            isEnabled INTEGER NOT NULL DEFAULT 0,
            updatedAt TEXT,
            PRIMARY KEY (deviceId, permissionKey)
          )
        ''');
      } catch (e) {
        debugPrint('Migration error v106 ($tableDevicePermissions): $e');
      }
    }

    if (oldVersion < 107) {
      debugPrint('DB Upgrade: Ensuring discount3 column exists on tbl_si_invoice_lines (v107)');
      await _safeAddColumn(db, tableSiInvoiceLines, 'discount3', 'REAL DEFAULT 0');
      await _safeAddColumn(db, tableSiInvoiceLines, 'discountAmountFlat', 'REAL DEFAULT 0');
      await _safeAddColumn(db, tableSiInvoiceLines, 'pricingSource', "TEXT DEFAULT ''");
      await _safeAddColumn(db, tableSiInvoiceLines, 'priceListCode', "TEXT DEFAULT ''");
      await _safeAddColumn(db, tableSiInvoiceLines, 'reasonType', 'INTEGER DEFAULT 0');
    }

    if (oldVersion < 108) {
      debugPrint('DB Upgrade: Adding ZGAS posting tracking columns for device-generated batches (v108)');
      await _safeAddColumn(db, tableSiPayments, 'isPostedToX3', 'INTEGER NOT NULL DEFAULT 0');
      await _safeAddColumn(db, tableSiPayments, 'x3JournalDocId', 'TEXT');
      await _safeAddColumn(db, tableSiCreditNoteRefunds, 'isPostedToX3', 'INTEGER NOT NULL DEFAULT 0');
      await _safeAddColumn(db, tableSiCreditNoteRefunds, 'x3JournalDocId', 'TEXT');
    }

    if (oldVersion < 109) {
      debugPrint('DB Upgrade: Adding expiryDate column to tbl_si_item_stock_details (v109)');
      await _safeAddColumn(db, tableSalesInvoiceItemStockDetails, 'expiryDate', 'TEXT');
    }

    if (oldVersion < 110) {
      debugPrint('DB Upgrade: Adding lotNumber and warehouse to tbl_x3_history_lines (v110)');
      await _safeAddColumn(db, tableX3HistoryLines, 'lotNumber', "TEXT DEFAULT ''");
      await _safeAddColumn(db, tableX3HistoryLines, 'warehouse', "TEXT DEFAULT ''");
    }
  }

  Future _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSalesInvoiceItemStockDetails (
        itemCode TEXT,
        itemName TEXT,
        lotNumber TEXT,
        warehouse TEXT,
        warehouseName TEXT,
        location TEXT,
        locationType TEXT,
        totalQty REAL,
        taxLevel TEXT,
        cce0 TEXT,
        salesUnit TEXT,
        barcode TEXT DEFAULT "",
        siteCode TEXT DEFAULT "",
        stockStatus TEXT DEFAULT 'A',
        expiryDate TEXT,
        isSynced INTEGER NOT NULL DEFAULT 1,
        createdAt TEXT,
        updatedAt TEXT,
        deviceId TEXT,
        PRIMARY KEY (itemCode, lotNumber, location, warehouse, stockStatus)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_si_stock_lorry_lookup
      ON $tableSalesInvoiceItemStockDetails (siteCode, warehouse, location, stockStatus, itemCode)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableX3SoapAudits (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $columnTimestamp TEXT NOT NULL,
        endpoint TEXT,
        status TEXT,
        message TEXT,
        $colDeviceId TEXT,
        username TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSalesInvoiceCustomers (
        $colCode TEXT PRIMARY KEY,
        $colName TEXT NOT NULL,
        paymentTerm TEXT,
        creditLimit REAL,
        statusFlag TEXT,
        taxRule TEXT,
        outstandingBalance REAL DEFAULT 0,
        x3OutstandingBalance REAL,
        bcgcod TEXT,
        tsccod TEXT,
        bpcsho TEXT,
        facilityFlag INTEGER,
        transactionType TEXT,
        tan TEXT,
        brn TEXT,
        nic TEXT,
        address TEXT,
        $columnIsSynced INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_si_customers_name
      ON $tableSalesInvoiceCustomers ($colName COLLATE NOCASE)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableTaxMatrix (
        $colTaxMatrixCustomerRule TEXT,
        $colTaxMatrixItemLevel TEXT,
        $colTaxMatrixTaxCode TEXT,
        PRIMARY KEY ($colTaxMatrixCustomerRule, $colTaxMatrixItemLevel)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableTaxRates (
        $colTaxRateTaxCode TEXT PRIMARY KEY,
        $colTaxRateDescription TEXT,
        $colTaxRatePercent REAL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiInvoices (
        invoiceId TEXT PRIMARY KEY,
        customerCode TEXT,
        customerName TEXT,
        totalVat REAL,
        totalDiscount REAL,
        grandTotal REAL,
        createdAt TEXT,
        status TEXT,
        isSynced INTEGER DEFAULT 0,
        transactionType TEXT DEFAULT 'INVOICE',
        createdByUserId TEXT,
        createdByUserName TEXT,
        deviceId TEXT,
        appVersion TEXT,
        reference TEXT,
        invoiceType TEXT DEFAULT 'STD',
        salesSite TEXT,
        salesRep TEXT,
        pricingRule TEXT,
        dueDate TEXT,
        paymentTerm TEXT,
        userName TEXT,
        createdBy TEXT,
        isReversed INTEGER DEFAULT 0,
        isPartiallyReversed INTEGER DEFAULT 0,
        transactionalId TEXT,
        x3DocumentId TEXT,
        isFiscalised INTEGER DEFAULT 0,
        fiscalQrBase64 TEXT,
        fiscalIrn TEXT,
        fiscalAt TEXT,
        fiscalHepId TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiInvoiceLines (
        lineId INTEGER PRIMARY KEY AUTOINCREMENT,
        lineNo INTEGER DEFAULT 0,
        invoiceId TEXT,
        sku TEXT,
        name TEXT,
        quantity REAL,
        basePrice REAL,
        discountAmount REAL,
        discount3 REAL DEFAULT 0,
        vatAmount REAL,
        total REAL,
        lotNumber TEXT,
        warehouse TEXT,
        location TEXT,
        salesUnit TEXT,
        cce0 TEXT,
        taxRule TEXT,
        isFoc INTEGER DEFAULT 0,
        mainItemSku TEXT DEFAULT "",
        discountPercent REAL DEFAULT 0,
        isReversed INTEGER DEFAULT 0,
        pricingSource TEXT DEFAULT "",
        discountAmountFlat REAL DEFAULT 0,
        priceListCode TEXT DEFAULT "",
        reasonType INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiPayments (
        paymentId INTEGER PRIMARY KEY AUTOINCREMENT,
        invoiceId TEXT,
        method TEXT,
        amount REAL,
        bankCode TEXT,
        bankName TEXT,
        chequeNumber TEXT,
        chequeDate TEXT,
        qrTransactionRef TEXT,
        isSynced INTEGER DEFAULT 0,
        x3PaymentId TEXT,
        x3InvoiceDocumentId TEXT,
        isPostedToX3 INTEGER NOT NULL DEFAULT 0,
        x3JournalDocId TEXT,
        syncError TEXT,
        createdAt TEXT,
        deviceId TEXT,
        userName TEXT,
        salesSite TEXT,
        customerCode TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiCreditNotes (
        creditNoteId TEXT PRIMARY KEY,
        creditNoteType TEXT NOT NULL,
        x3CreditNoteType TEXT DEFAULT 'CRN',
        salesSite TEXT NOT NULL,
        customerCode TEXT NOT NULL,
        customerName TEXT NOT NULL,
        currency TEXT DEFAULT 'MUR',
        grandTotal REAL NOT NULL,
        originalInvoiceId TEXT,
        linkedInvoiceIds TEXT,
        settlementType TEXT NOT NULL,
        reference TEXT,
        isSynced INTEGER DEFAULT 0,
        x3DocumentId TEXT,
        createdAt TEXT NOT NULL,
        createdBy TEXT NOT NULL,
        deviceId TEXT,
        reason TEXT,
        salesRep TEXT,
        transactionMode TEXT DEFAULT '1',
        stockTransaction INTEGER DEFAULT 0,
        x3StockReceiptId TEXT,
        x3RefundPaymentId TEXT,
        isFiscalised INTEGER DEFAULT 0,
        fiscalQrBase64 TEXT,
        fiscalIrn TEXT,
        fiscalAt TEXT,
        fiscalHepId TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiCreditNoteLines (
        lineId INTEGER PRIMARY KEY AUTOINCREMENT,
        creditNoteId TEXT NOT NULL,
        lineNo INTEGER NOT NULL,
        quantity REAL NOT NULL,
        originInvoiceId TEXT,
        originLineNo INTEGER,
        standaloneSku TEXT,
        standaloneName TEXT,
        standaloneSalesUnit TEXT,
        standalonePrice REAL,
        standaloneTaxRule TEXT,
        standaloneLot TEXT,
        standaloneWarehouse TEXT,
        standaloneCce0 TEXT,
        stockStatus TEXT DEFAULT 'A',
        returnCondition TEXT,
        expiryDate TEXT,
        location TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiCreditNoteRefunds (
        refundId INTEGER PRIMARY KEY AUTOINCREMENT,
        creditNoteId TEXT NOT NULL,
        method TEXT NOT NULL,
        amount REAL NOT NULL,
        bankCode TEXT,
        bankName TEXT,
        chequeNumber TEXT,
        chequeDate TEXT,
        isSynced INTEGER DEFAULT 0,
        x3PaymentId TEXT,
        isPostedToX3 INTEGER NOT NULL DEFAULT 0,
        x3JournalDocId TEXT,
        syncError TEXT,
        createdAt TEXT,
        deviceId TEXT,
        userName TEXT,
        salesSite TEXT,
        customerCode TEXT,
        cashInHandBefore REAL DEFAULT 0.0,
        cashShortfallAmount REAL DEFAULT 0.0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiSalesOrders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        orderNumber TEXT,
        customerCode TEXT NOT NULL,
        customerName TEXT NOT NULL,
        totalAmount REAL NOT NULL,
        status TEXT NOT NULL,
        deliveryDate TEXT,
        createdAt TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSiSalesOrderDetails (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        orderId INTEGER NOT NULL,
        productCode TEXT NOT NULL,
        productName TEXT NOT NULL,
        quantity REAL NOT NULL,
        basePrice REAL NOT NULL,
        discountAmount REAL NOT NULL,
        vatAmount REAL NOT NULL,
        total REAL NOT NULL,
        salesUnit TEXT,
        lotNumber TEXT,
        warehouse TEXT,
        location TEXT,
        cce0 TEXT,
        taxRule TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSalesInvoiceProducts (
        $colSiProdSku TEXT PRIMARY KEY,
        $colSiProdName TEXT NOT NULL,
        $colSiProdStockQty REAL,
        $colSiProdWarehouse TEXT,
        $colSiProdSalesUnit TEXT,
        $colSiProdIsSynced INTEGER NOT NULL DEFAULT 1,
        cce0 TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableScans (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $columnSoNumber TEXT NOT NULL,
        $columnProductCode TEXT NOT NULL,
        $columnQuantity REAL NOT NULL,
        $columnTimestamp TEXT NOT NULL,
        $columnItemStatus TEXT,
        $columnLocationCode TEXT,
        $columnIsSynced INTEGER NOT NULL DEFAULT 0,
        $columnIsReflected INTEGER NOT NULL DEFAULT 0,
        $columnSyncId TEXT,
        $columnSite TEXT,
        $columnManufacturedQuantity REAL DEFAULT 0,
        $columnLot TEXT,
        $columnEaQuantity REAL DEFAULT 0,
        $columnBarcode TEXT,
        $colDeviceId TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableOrders (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $colOrderNum TEXT UNIQUE,
        $colPoNum TEXT,
        $colOrderDate TEXT,
        $colDeliveryDate TEXT,
        $colCustomerCode TEXT,
        $colCustomerName TEXT,
        $colRep0 TEXT,
        $colRep1 TEXT,
        $colSalesman TEXT,
        $colSite TEXT,
        $colStatus INTEGER,
        $colSource TEXT,
        $colStatusLabel TEXT,
        $columnIsSynced INTEGER NOT NULL DEFAULT 0,
        $colIsPreparedForShipment INTEGER DEFAULT 0,
        $colIsProcessed INTEGER DEFAULT 0,
        $colDeviceId TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableDetails (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $colDetSoNum TEXT,
        $colDetItemCode TEXT,
        $colDetDescription TEXT,
        $colDetBarcodeType TEXT,
        $colDetQuantity REAL,
        $colDetScanned REAL DEFAULT 0,
        remaining REAL DEFAULT 0,
        $colDetSite TEXT,
        $colDetLocation TEXT,
        $colDetLot TEXT,
        $colDetWarehouse TEXT,
        $colDetWarehouseName TEXT,
        $colDetLocationType TEXT,
        $colDetLocationTypeName TEXT,
        $colDetIsPrepared INTEGER DEFAULT 0,
        $colDetIsValidated INTEGER DEFAULT 0,
        $colDetUnit TEXT DEFAULT "KG",
        $colDetCustomerCode TEXT,
        $colDetCustomerName TEXT,
        $colDetEaScanned REAL DEFAULT 0,
        $colDetCreatedAt TEXT,
        $columnIsSynced INTEGER NOT NULL DEFAULT 1,
        $colDeviceId TEXT,
        UNIQUE($colDetSoNum, $colDetItemCode)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableCustomers (
        $colCode TEXT PRIMARY KEY,
        $colName TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tablePriceLists (
        pliCode TEXT,
        priority INTEGER,
        ruleType INTEGER,
        isQtyBased INTEGER,
        focType INTEGER,
        fil0 TEXT,
        fld0 TEXT,
        fil1 TEXT,
        fld1 TEXT,
        matchKey1 TEXT,
        matchKey2 TEXT,
        basePrice REAL,
        discountPct REAL,
        discountAmt REAL,
        focQtyMin REAL,
        focQtyBkt REAL,
        focAmtMin REAL,
        focAmtBkt REAL,
        focItmRef TEXT,
        focQty REAL,
        minQty REAL,
        maxQty REAL,
        validFrom TEXT,
        validTo TEXT,
        reasonType INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableReps (
        $colCode TEXT PRIMARY KEY,
        $colName TEXT,
        assignedSite TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableUserSelectedReps (
        code TEXT,
        name TEXT,
        assignedSite TEXT,
        username TEXT DEFAULT "",
        selectedAt TEXT,
        PRIMARY KEY (code, username)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableLocations (
        $colLocCode TEXT NOT NULL,
        $colLocWrh TEXT,
        $colLocWrhName TEXT,
        $colLocType TEXT,
        $colLocTypeName TEXT,
        $colLocSite TEXT NOT NULL DEFAULT 'POD',
        PRIMARY KEY ($colLocCode, $colLocSite)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableCachedUsers (
        $colUserUsername TEXT PRIMARY KEY,
        $colUserPassHash TEXT,
        $colUserPermissions TEXT,
        $colUserEmail TEXT,
        $colUserId TEXT,
        $colUserSiteCode TEXT,
        $colLastSyncTime TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSyncHistory (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $colSyncTimestamp TEXT NOT NULL,
        $colSyncStatus TEXT NOT NULL,
        $colSyncMessage TEXT,
        $colSyncCounts TEXT,
        $colSyncSite TEXT
      )
    ''');

    // Optimization: Add indexes for faster lookups
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_details_so ON $tableDetails($colDetSoNum)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_date ON $tableOrders($colOrderDate)',
    );

    // PERFORMANCE: Optimized indexes for Enterprise Reconciliation
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scans_reconciliation ON $tableScans($columnSoNumber, $columnProductCode, $columnIsReflected)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_details_reconciliation ON $tableDetails($colDetSoNum, $colDetItemCode)',
    );

    // PERFORMANCE: Index for location lookups by site
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_locations_site ON $tableLocations($colLocSite)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableProducts (
        $colProdCode TEXT PRIMARY KEY,
        $colProdDesc TEXT,
        $colProdStu TEXT,
        $colProdSau TEXT,
        $colProdStandardWeight REAL DEFAULT 0,
        $colProdBarcode TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSites (
        $colCode TEXT PRIMARY KEY,
        $colName TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableLots (
        $colLotItemCode TEXT,
        $colLotSiteCode TEXT,
        $colLotNumber TEXT,
        PRIMARY KEY ($colLotItemCode, $colLotSiteCode, $colLotNumber)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableLabelAudits (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $colLabelId TEXT UNIQUE,
        $colReferenceNumber TEXT,
        $colLabelType TEXT,
        $colProductCode TEXT,
        $colCustomerName TEXT,
        $columnQuantity REAL,
        $colManifestJson TEXT,
        $colPrintedBy TEXT,
        $colCreatedAt TEXT,
        $colDeviceId TEXT,
        $columnIsSynced INTEGER NOT NULL DEFAULT 0

      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableGlobalSettings (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        $colSettingKey TEXT,
        $colSettingValue TEXT,
        $colSettingIsSynced INTEGER NOT NULL DEFAULT 0,
        $colSettingLastUpdated TEXT,
        $colSettingUpdatedBy TEXT,
        $colSettingAction TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableDeliveryScans (
        $colDelScanPayload TEXT,
        $colDelScanSoNumber TEXT,
        $colDelScanTimestamp TEXT,
        PRIMARY KEY ($colDelScanPayload, $colDelScanSoNumber)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableWorkOrders (
        $colWoWorkOrder   TEXT PRIMARY KEY,
        $colWoProduct     TEXT,
        $colWoReleasedQty REAL,
        $colWoUnit        TEXT,
        $colWoTrackingNum TEXT,
        $colWoDate        TEXT,
        $colWoCachedAt    TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableStagingEod (
        $columnId TEXT PRIMARY KEY,
        $columnSoNumber TEXT,
        $columnProductCode TEXT,
        $columnManufacturedQuantity REAL,
        $columnTimestamp TEXT,
        $colDetUnit TEXT,
        $columnLocationCode TEXT,
        $columnItemStatus TEXT,
        expiryDate TEXT,
        location2 TEXT,
        location3 TEXT,
        createdAt TEXT,
        $columnEaQuantity REAL DEFAULT 0,
        $columnLot TEXT,
        $columnIsSynced INTEGER DEFAULT 0,
        $colDeviceId TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableEodStatus (
        productionDate TEXT PRIMARY KEY,
        workOrder TEXT,
        completedAt TEXT,
        completedBy TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableOfflineAuditLogs (
        $columnId INTEGER PRIMARY KEY AUTOINCREMENT,
        entity TEXT,
        action TEXT,
        payload TEXT,
        timestamp TEXT,
        deviceId TEXT,
        $columnIsSynced INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableEodProcessAudits (
        id TEXT PRIMARY KEY,
        eodDate TEXT NOT NULL UNIQUE,
        workOrderNumber TEXT NOT NULL,
        triggeredBy TEXT NOT NULL,
        deviceId TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        isSynced INTEGER NOT NULL DEFAULT 0,
        isDeactivated INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  // Insert a scan record
  Future<int> insertScan(Map<String, dynamic> row) async {
    Database db = await instance.database;
    final id = await db.insert(tableScans, row);

    try {
      await insertOfflineAuditLog(
        entity: 'ProductionScan',
        action: 'INSERT',
        payload: jsonEncode({
          'barcode': row[columnBarcode],
          'manufacturedQty':
              row[columnManufacturedQuantity] ?? row[columnQuantity],
          'eaQuantity': row[columnEaQuantity] ?? 0.0,
          'syncId': row[columnSyncId],
          'soNumber': row[columnSoNumber],
          'productCode': row[columnProductCode],
          'timestamp': row[columnTimestamp] ?? DateTime.now().toIso8601String(),
        }),
      );
    } catch (e) {
      debugPrint("Failed to automatically audit scan insertion: $e");
    }

    return id;
  }

  // Retrieve all unsynced scans
  Future<List<Map<String, dynamic>>> getUnsyncedScans() async {
    Database db = await instance.database;
    return await db.query(
      tableScans,
      where: '$columnIsSynced = ?',
      whereArgs: [0],
    );
  }

  // Get scans that haven't been swallowed by a refresh yet
  Future<List<Map<String, dynamic>>> getUnreflectedScans() async {
    Database db = await instance.database;
    return await db.query(
      tableScans,
      where: '$columnIsReflected = ?',
      whereArgs: [0],
    );
  }

  // Staging EOD methods
  Future<int> insertStagingEod(Map<String, dynamic> row) async {
    Database db = await instance.database;
    return await db.insert(
      tableStagingEod,
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedStagingEod() async {
    Database db = await instance.database;
    return await db.query(
      tableStagingEod,
      where: '$columnIsSynced = ?',
      whereArgs: [0],
    );
  }

  Future<int> markStagingEodAsSynced(List<String> ids) async {
    if (ids.isEmpty) return 0;
    Database db = await instance.database;
    String placeholders = List.generate(ids.length, (index) => '?').join(', ');
    return await db.update(
      tableStagingEod,
      {columnIsSynced: 1},
      where: '$columnId IN ($placeholders)',
      whereArgs: ids,
    );
  }

  /// Deletes all unsynced staging EOD rows for a given Work Order.
  /// Called before re-confirming EOD to avoid duplicate snapshots accumulating locally.
  Future<int> deleteUnsyncedStagingEodByWorkOrder(String workOrder) async {
    Database db = await instance.database;
    return await db.delete(
      tableStagingEod,
      where: 'soNumber = ? AND $columnIsSynced = ?',
      whereArgs: [workOrder, 0],
    );
  }

  // Work Order methods
  Future<int> insertWorkOrder(Map<String, dynamic> row) async {
    Database db = await instance.database;
    return await db.insert(
      tableWorkOrders,
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getAllWorkOrders() async {
    Database db = await instance.database;
    return await db.query(tableWorkOrders, orderBy: '$colWoDate DESC');
  }

  // Mark scans as synced
  Future<int> markAsSynced(List<int> ids) async {
    if (ids.isEmpty) return 0;
    Database db = await instance.database;
    String placeholders = List.generate(ids.length, (index) => '?').join(', ');
    return await db.update(
      tableScans,
      {columnIsSynced: 1},
      where: '$columnId IN ($placeholders)',
      whereArgs: ids,
    );
  }

  // Mark scans as swallowed by a master refresh
  Future<int> marksReflected(List<int> ids) async {
    if (ids.isEmpty) return 0;
    Database db = await instance.database;
    String placeholders = List.generate(ids.length, (index) => '?').join(', ');
    return await db.update(
      tableScans,
      {columnIsReflected: 1},
      where: '$columnId IN ($placeholders)',
      whereArgs: ids,
    );
  }

  // RECONCILIATION QUERY (Performance v11)
  // Reconciles server mirror totals with local unreflected scans via SQL JOIN
  Future<List<Map<String, dynamic>>> getReconciledDetails(
    String soNumber,
  ) async {
    Database db = await instance.database;
    return await db.rawQuery(
      '''
      SELECT 
        det.*,
        det.$colDetIsPrepared,
        det.$colDetIsValidated,
        prod.$colProdSau as masterUnit,
        ord.$colStatus as headerStatus,
        ord.$colStatusLabel as headerStatusLabel,
        ord.$colIsPreparedForShipment as headerIsPreparedForShipment,
        COALESCE(det.$colDetCustomerName, ord.$colCustomerName) as customerName,
        COALESCE(det.$colDetCustomerCode, ord.$colCustomerCode) as customerCode,
        ord.$colRep1 as rep1,
        ord.$colRep0 as rep0,
        ord.$colSalesman as salesmanName,
        (COALESCE(det.$colDetScanned, 0) + COALESCE(SUM(CASE WHEN scn.$columnItemStatus IN ('A', 'DELETED_ORIGINAL', 'REVERSED') THEN scn.$columnQuantity ELSE 0 END), 0)) as reconciledProduced,
        (COALESCE(det.$colDetScanned, 0) + COALESCE(SUM(CASE WHEN scn.$columnItemStatus IN ('A', 'DELETED_ORIGINAL', 'REVERSED') THEN scn.$columnManufacturedQuantity ELSE 0 END), 0)) as reconciledManufactured,
        (COALESCE(det.$colDetEaScanned, 0) + COALESCE(SUM(CASE WHEN scn.$columnItemStatus IN ('A', 'DELETED_ORIGINAL', 'REVERSED') THEN scn.$columnEaQuantity ELSE 0 END), 0)) as reconciledEaQuantity,
        (COALESCE(det.$colDetQuantity, 0) - (COALESCE(det.$colDetScanned, 0) + COALESCE(SUM(CASE WHEN scn.$columnItemStatus IN ('A', 'DELETED_ORIGINAL', 'REVERSED') THEN scn.$columnManufacturedQuantity ELSE 0 END), 0))) as reconciledRemaining,
        (
          SELECT scn2.$columnLot 
          FROM $tableScans scn2 
          WHERE scn2.$columnSoNumber = det.$colDetSoNum 
            AND scn2.$columnProductCode = det.$colDetItemCode 
            AND scn2.$columnLot IS NOT NULL 
            AND scn2.$columnLot != ''
          ORDER BY scn2.$columnTimestamp DESC 
          LIMIT 1
        ) as latestLot
      FROM $tableDetails det
      LEFT JOIN $tableOrders ord ON det.$colDetSoNum = ord.$colOrderNum
      LEFT JOIN $tableProducts prod ON det.$colDetItemCode = prod.$colProdCode
      LEFT JOIN $tableScans scn 
        ON det.$colDetSoNum = scn.$columnSoNumber 
        AND det.$colDetItemCode = scn.$columnProductCode
        AND scn.$columnIsReflected = 0
      WHERE det.$colDetSoNum = ?
      GROUP BY det.$colDetSoNum, det.$colDetItemCode
    ''',
      [soNumber],
    );
  }

  Future<List<Map<String, dynamic>>> getSalesOrderDetails(
    String soNumber,
  ) async {
    Database db = await instance.database;
    return await db.query(
      tableDetails,
      where: '$colDetSoNum = ?',
      whereArgs: [soNumber],
    );
  }

  // --- INTERNAL ORDER SYNC HELPERS (Cut & Bulk) ---

  Future<List<Map<String, dynamic>>> getUnsyncedInternalOrders() async {
    Database db = await instance.database;
    return await db.query(
      tableOrders,
      where: '$colSource = ? AND $columnIsSynced = ?',
      whereArgs: ['Internal', 0],
    );
  }

  Future<int> markOrdersAsSynced(List<String> soNumbers) async {
    if (soNumbers.isEmpty) return 0;
    Database db = await instance.database;
    String placeholders = List.generate(
      soNumbers.length,
      (index) => '?',
    ).join(', ');
    return await db.update(
      tableOrders,
      {columnIsSynced: 1},
      where: '$colOrderNum IN ($placeholders)',
      whereArgs: soNumbers,
    );
  }

  Future<int> updateOrderStatus(String soNumber, int status) async {
    final db = await instance.database;
    return await db.update(
      tableOrders,
      {colStatus: status, columnIsSynced: 0},
      where: '$colOrderNum = ?',
      whereArgs: [soNumber],
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedOrderClosures() async {
    final db = await instance.database;
    // status = 2 is "Closed"
    return await db.query(
      tableOrders,
      columns: [colOrderNum, colStatus],
      where: '$columnIsSynced = 0 AND $colStatus = 2',
    );
  }

  // Clear specific table
  Future<void> clearTable(String tableName) async {
    Database db = await instance.database;
    await db.delete(tableName);
  }

  // Sync History Methods
  Future<void> insertSyncHistory({
    required String status,
    required String message,
    String? site,
    Map<String, int>? counts,
  }) async {
    final db = await instance.database;
    await db.insert(tableSyncHistory, {
      colSyncTimestamp: DateTime.now().toIso8601String(),
      colSyncStatus: status,
      colSyncMessage: message,
      colSyncCounts: counts != null ? jsonEncode(counts) : null,
      colSyncSite: site,
    });
  }

  Future<List<Map<String, dynamic>>> getSyncHistory() async {
    final db = await instance.database;
    return await db.query(tableSyncHistory, orderBy: '$colSyncTimestamp DESC');
  }

  Future<UnsyncedSummary> getUnsyncedSummary() async {
    try {
      final db = await database;

      Future<int> countTable(String table, String whereClause) async {
        try {
          final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM $table WHERE $whereClause');
          if (res.isNotEmpty && res.first['cnt'] != null) {
            return (res.first['cnt'] as num).toInt();
          }
        } catch (_) {}
        return 0;
      }

      final results = await Future.wait([
        countTable(tableSiInvoices, '(isSynced = 0 OR isSynced IS NULL) AND (isReversed = 0 OR isReversed IS NULL) AND isFiscalised = 1'),
        countTable(tableSiPayments, 'isSynced = 0 OR isSynced IS NULL'),
        countTable(tableSiCreditNotes, '(isSynced = 0 OR isSynced IS NULL) AND isFiscalised = 1'),
        countTable(tableSiCreditNoteRefunds, 'isSynced = 0 OR isSynced IS NULL'),
        countTable(tableSiOpenInvoicePayments, 'isSynced = 0 OR isSynced IS NULL'),
        countTable(tableScans, '$columnIsSynced = 0'),
        countTable(tableStagingEod, '$columnIsSynced = 0'),
        countTable(tableOrders, '$columnIsSynced = 0 AND ($colIsPreparedForShipment = 1 OR $colIsProcessed = 1)'),
        countTable(tableGlobalSettings, '$colSettingIsSynced = 0'),
      ]);

      return UnsyncedSummary(
        invoices: results[0],
        payments: results[1],
        creditNotes: results[2],
        creditRefunds: results[3],
        openInvoicePayments: results[4],
        scans: results[5],
        stagingEod: results[6],
        orders: results[7],
        settings: results[8],
      );
    } catch (e) {
      debugPrint('LocalDatabaseHelper: Error querying unsynced summary: $e');
      return const UnsyncedSummary();
    }
  }

  // Perform bulk refresh of logistics data
  Future<void> refreshLogisticsData({
    required List<Map<String, dynamic>> orders,
    required List<Map<String, dynamic>> details,
    required List<Map<String, dynamic>> customers,
    required List<Map<String, dynamic>> reps,
    required List<Map<String, dynamic>> locations,
    required List<Map<String, dynamic>> products,
    required List<Map<String, dynamic>> sites,
    required List<Map<String, dynamic>> lots,
    List<Map<String, dynamic>>? taxDeterminations,
    List<Map<String, dynamic>>? taxRates,
    List<Map<String, dynamic>>? eodProcessAudits,
    bool incremental = true,
  }) async {
    Database db = await instance.database;

    await db.transaction((txn) async {
      // Balanced SQLite PRAGMAs for bulk sync on 3 GB RAM tablets (8 MB cap avoids GC/zRAM spikes)
      await txn.execute('PRAGMA synchronous = NORMAL;');
      await txn.execute('PRAGMA temp_store = MEMORY;');
      await txn.execute('PRAGMA cache_size = -8000;');

      // 0. FETCH DIRTY RECORDS to preserve local state
      // We must not overwrite isPrepared=1 if it hasn't been synced yet,
      // even if the server refresh (which is eventually consistent) says isPrepared=0.
      final dirtyDetails = await txn.query(
        tableDetails,
        where: '$columnIsSynced = 0',
      );
      final Map<String, Map<String, dynamic>> dirtyDetailsMap = {
        for (var d in dirtyDetails) '${d[colDetSoNum]}_${d[colDetItemCode]}': d,
      };

      final dirtyOrders = await txn.query(
        tableOrders,
        where: '$columnIsSynced = 0 AND $colIsPreparedForShipment = 1',
      );
      final Map<String, Map<String, dynamic>> dirtyOrdersMap = {
        for (var o in dirtyOrders) o[colOrderNum] as String: o,
      };

      // 1. SELECTIVE CLEANUP (or full wipe if not incremental)
      if (!incremental) {
        // Full wipe if requested
        await txn.delete(tableOrders);
        await txn.delete(tableDetails);
        await txn.delete(tableCustomers);
        await txn.delete(tableReps);
        await txn.delete(tableLocations);
        await txn.delete(tableProducts);
        await txn.delete(tableSites);
        await txn.delete(tableLots);
        await txn.delete(tableTaxMatrix);
        await txn.delete(tableTaxRates);
        await txn.delete(tableEodProcessAudits);
      }

      // 2. Batch Insert new data with chunked commits to eliminate memory bloat
      int opCount = 0;
      Batch batch = txn.batch();

      Future<void> queueInsert(String table, Map<String, dynamic> values, {ConflictAlgorithm conflictAlgorithm = ConflictAlgorithm.replace}) async {
        batch.insert(table, values, conflictAlgorithm: conflictAlgorithm);
        opCount++;
        if (opCount >= 500) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          opCount = 0;
          await Future.delayed(Duration.zero);
        }
      }

      try {
        for (var order in orders) {
          final record = Map<String, dynamic>.from(order);
          final soNum = record[colOrderNum];

          if (dirtyOrdersMap.containsKey(soNum)) {
            // MERGE: Preserve local dirty isPreparedForShipment, status and isSynced status
            final local = dirtyOrdersMap[soNum]!;
            record[colIsPreparedForShipment] = local[colIsPreparedForShipment];
            record[colStatus] = local[colStatus];
            record[columnIsSynced] = 0;
          }

          await queueInsert(
            tableOrders,
            record,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var detail in details) {
          // CLONE to avoid mutating the original processedData list if used elsewhere
          final record = Map<String, dynamic>.from(detail);

          final key = '${record[colDetSoNum]}_${record[colDetItemCode]}';
          if (dirtyDetailsMap.containsKey(key)) {
            // MERGE: Preserve local dirty isPrepared, isValidated and isSynced status
            final local = dirtyDetailsMap[key]!;
            record[colDetIsPrepared] = local[colDetIsPrepared];
            record[colDetIsValidated] = local[colDetIsValidated];
            record[columnIsSynced] = 0;
          } else {
            // New or clean record: ensure it's marked as synced
            record[columnIsSynced] = 1;
          }

          await queueInsert(
            tableDetails,
            record,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var customer in customers) {
          await queueInsert(
            tableCustomers,
            customer,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var rep in reps) {
          await queueInsert(
            tableReps,
            rep,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var location in locations) {
          await queueInsert(
            tableLocations,
            location,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var product in products) {
          await queueInsert(
            tableProducts,
            product,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var site in sites) {
          await queueInsert(
            tableSites,
            site,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (var lot in lots) {
          await queueInsert(
            tableLots,
            lot,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        if (taxDeterminations != null) {
          for (var matrix in taxDeterminations) {
            await queueInsert(
              tableTaxMatrix,
              matrix,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
        if (taxRates != null) {
          for (var rate in taxRates) {
            await queueInsert(
              tableTaxRates,
              rate,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
        if (eodProcessAudits != null) {
          for (var audit in eodProcessAudits) {
            await queueInsert(tableEodProcessAudits, {
              'id': audit['id'],
              'eodDate': audit['eodDate'],
              'workOrderNumber': audit['workOrderNumber'],
              'triggeredBy': audit['triggeredBy'],
              'deviceId': audit['deviceId'],
              'timestamp':
                  audit['createdAt'] ??
                  audit['timestamp'] ??
                  DateTime.now().toIso8601String(),
              'isSynced': 1,
              'isDeactivated': audit['isDeactivated'] ?? 0,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }

        if (opCount > 0) {
          await batch.commit(noResult: true);
        }
        debugPrint(
          "Data Sync Storage: ${incremental ? 'Incremental' : 'Full'} refresh complete. Inserted ${orders.length} orders, ${details.length} details, ${products.length} products, ${sites.length} sites and ${lots.length} lots.",
        );
      } catch (e) {
        debugPrint("CRITICAL: Error during batch insertion: $e");
        rethrow;
      }
    });
  }

  Future<void> refreshSalesOrdersAndDetails({
    required List<dynamic> orders,
    required List<dynamic> details,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final o in orders) {
        if (o is Map) {
          final map = Map<String, dynamic>.from(o);
          final soh = map['sohNum'] ?? map['SohNum'] ?? map['orderNumber'];
          if (soh != null && soh.toString().trim().isNotEmpty) {
            batch.insert(
              tableOrders,
              {
                colOrderNum: soh.toString().trim(),
                colPoNum: map['poNo'] ?? map['PoNo'] ?? '',
                colOrderDate: map['orderDate']?.toString() ?? map['OrderDate']?.toString() ?? '',
                colDeliveryDate: map['deliveryDate']?.toString() ?? map['DeliveryDate']?.toString() ?? '',
                colCustomerCode: (map['customerCode'] ?? map['CustomerCode'] ?? '').toString().trim(),
                colCustomerName: (map['customerName'] ?? map['CustomerName'] ?? '').toString().trim(),
                colRep0: map['rep0'] ?? map['Rep0'] ?? '',
                colRep1: map['rep1'] ?? map['Rep1'] ?? '',
                colSalesman: map['salesman'] ?? map['Salesman'] ?? '',
                colSite: (map['site'] ?? map['Site'] ?? '').toString().trim(),
                colStatus: map['status'] ?? map['Status'] ?? 1,
                colSource: map['source'] ?? map['Source'] ?? 'External',
                colStatusLabel: map['statusLabel'] ?? map['StatusLabel'] ?? 'Open',
                colIsPreparedForShipment: (map['isPreparedForShipment'] == true || map['IsPreparedForShipment'] == true) ? 1 : 0,
                colIsProcessed: (map['isProcessed'] == true || map['IsProcessed'] == true) ? 1 : 0,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }
      final incomingSoNumbers = orders.map((o) => (o is Map ? (o['sohNum'] ?? o['SohNum'] ?? o['orderNumber']) : null)?.toString().trim()).where((s) => s != null && s.isNotEmpty).cast<String>().toSet();
      for (final so in incomingSoNumbers) {
        batch.delete(tableDetails, where: 'soNumber = ?', whereArgs: [so]);
      }
      for (final d in details) {
        if (d is Map) {
          final map = Map<String, dynamic>.from(d);
          final soNum = map['soNumber'] ?? map['SoNumber'];
          final itm = map['itemCode'] ?? map['ItemCode'];
          final isFocVal = (map['isFreeOfCharge'] == true ||
                  map['IsFreeOfCharge'] == true ||
                  map['isFreeOfCharge'] == 1 ||
                  map['IsFreeOfCharge'] == 1 ||
                  map['isFreeOfCharge'] == 'YES' ||
                  map['IsFreeOfCharge'] == 'YES' ||
                  map['isFoc'] == 1 ||
                  map['isFoc'] == true)
              ? 1
              : 0;
          final netPriceVal = ((map['netPrice'] ?? map['NetPrice']) as num?)?.toDouble() ?? 0.0;
          final hasDiscVal = (map['hasSpecialDiscount'] == true ||
                  map['HasSpecialDiscount'] == true ||
                  map['hasSpecialDiscount'] == 1 ||
                  map['HasSpecialDiscount'] == 1 ||
                  map['hasSpecialDiscount'] == 'YES' ||
                  map['HasSpecialDiscount'] == 'YES')
              ? 1
              : 0;
          final lineNumVal = int.tryParse((map['lineNum'] ?? map['LineNum'] ?? map['soplin'] ?? map['Soplin'] ?? 0).toString()) ?? 0;
          if (soNum != null && soNum.toString().trim().isNotEmpty &&
              itm != null && itm.toString().trim().isNotEmpty) {
            batch.insert(
              tableDetails,
              {
                colDetSoNum: soNum.toString().trim(),
                colDetItemCode: itm.toString().trim(),
                colDetDescription: map['description'] ?? map['Description'] ?? '',
                colDetBarcodeType: map['barcodeType'] ?? map['BarcodeType'] ?? 'Variable Weight',
                colDetQuantity: ((map['quantity'] ?? map['Quantity']) as num?)?.toDouble() ?? 0.0,
                colDetSite: map['site'] ?? map['Site'] ?? '',
                colDetLocation: map['location'] ?? map['Location'] ?? '',
                colDetLot: map['lot'] ?? map['Lot'] ?? '',
                colDetWarehouse: map['warehouse'] ?? map['Warehouse'] ?? '',
                colDetUnit: map['unit'] ?? map['Unit'] ?? 'KG',
                colDetCustomerCode: map['customerCode'] ?? map['CustomerCode'] ?? '',
                colDetCustomerName: map['customerName'] ?? map['CustomerName'] ?? '',
                'isFoc': isFocVal,
                'netPrice': netPriceVal,
                'hasSpecialDiscount': hasDiscVal,
                'lineNum': lineNumVal,
                columnIsSynced: 1,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }
      await batch.commit(noResult: true);
    });
  }

  Future<bool> isValidProduct(String code) async {
    final db = await instance.database;
    final results = await db.query(
      tableProducts,
      where: '$colProdCode = ?',
      whereArgs: [code],
    );
    return results.isNotEmpty || code == 'BLK' || code == 'CUT';
  }

  Future<Map<String, dynamic>?> getProductByCode(String code) async {
    final db = await instance.database;
    final results = await db.query(
      tableProducts,
      where: '$colProdCode = ?',
      whereArgs: [code],
    );
    if (results.isEmpty) return null;
    return results.first;
  }

  Future<List<Map<String, dynamic>>> getSites() async {
    Database db = await instance.database;
    return await db.query(tableSites);
  }

  Future<List<String>> getLotsForItemAndSite(
    String itemCode,
    String siteCode,
  ) async {
    Database db = await instance.database;
    final results = await db.query(
      tableLots,
      columns: [colLotNumber],
      where: '$colLotItemCode = ? AND $colLotSiteCode = ?',
      whereArgs: [itemCode, siteCode],
    );
    return results.map((row) => row[colLotNumber] as String).toList();
  }

  // Preparation Status Sync Methods
  Future<List<Map<String, dynamic>>> getUnsyncedPreparationStatuses() async {
    final db = await instance.database;
    return await db.query(
      tableDetails,
      columns: [
        colDetSoNum,
        colDetItemCode,
        colDetIsPrepared,
        colDetIsValidated,
      ],
      where: '$columnIsSynced = 0',
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedShipmentPreparation() async {
    final db = await instance.database;
    return await db.query(
      tableOrders,
      columns: [colOrderNum, colIsPreparedForShipment],
      where: '$columnIsSynced = 0 AND $colIsPreparedForShipment = 1',
    );
  }

  Future<void> markDetailsAsSynced(List<Map<String, dynamic>> updates) async {
    final db = await instance.database;
    Batch batch = db.batch();
    for (var update in updates) {
      batch.update(
        tableDetails,
        {columnIsSynced: 1},
        where: '$colDetSoNum = ? AND $colDetItemCode = ?',
        whereArgs: [update['soNumber'], update['itemCode']],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> markOrderPreparationAsSynced(
    List<Map<String, dynamic>> updates,
  ) async {
    final db = await instance.database;
    Batch batch = db.batch();
    for (var update in updates) {
      batch.update(
        tableOrders,
        {columnIsSynced: 1},
        where: '$colOrderNum = ?',
        whereArgs: [update['soNumber']],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> bulkUpdateItemStatus({
    required String soNumber,
    required List<String> itemCodes,
    required bool status,
    bool isValidation = false,
  }) async {
    final db = await instance.database;
    final column = isValidation ? colDetIsValidated : colDetIsPrepared;
    final value = status ? 1 : 0;

    await db.transaction((txn) async {
      Batch batch = txn.batch();
      for (var itemCode in itemCodes) {
        batch.update(
          tableDetails,
          {column: value, columnIsSynced: 0},
          where: '$colDetSoNum = ? AND $colDetItemCode = ?',
          whereArgs: [soNumber, itemCode],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  // --- INTERLINKED FILTER LOOKUPS ---

  Future<List<Map<String, dynamic>>> getFilteredSites(String dateStr) async {
    final db = await instance.database;
    // We join with tableSites to get the site name
    return await db.rawQuery(
      '''
      SELECT DISTINCT s.$colCode, s.$colName
      FROM $tableOrders o
      INNER JOIN $tableSites s ON o.$colSite = s.$colCode
      WHERE o.$colDeliveryDate LIKE ?
      ORDER BY s.$colName
    ''',
      ['$dateStr%'],
    );
  }

  Future<List<Map<String, dynamic>>> getFilteredSalesReps(
    String dateStr,
    String? siteCode,
  ) async {
    final db = await instance.database;
    String whereClause = 'o.$colDeliveryDate LIKE ?';
    List<dynamic> args = ['$dateStr%'];

    if (siteCode != null && siteCode.isNotEmpty) {
      whereClause += ' AND o.$colSite = ?';
      args.add(siteCode);
    }

    // Try to get distinct values from the unified colSalesman first
    final List<Map<String, dynamic>> fromOrders = await db.rawQuery('''
      SELECT DISTINCT o.$colSalesman AS code, o.$colSalesman AS name
      FROM $tableOrders o
      WHERE $whereClause AND o.$colSalesman IS NOT NULL AND o.$colSalesman != ''
      ORDER BY o.$colSalesman
    ''', args);

    if (fromOrders.isNotEmpty) {
      return fromOrders;
    }

    // Fallback to tableReps join for legacy data or when unified salesman is not populated
    return await db.rawQuery('''
      SELECT DISTINCT r.$colCode AS code, r.$colName AS name
      FROM $tableOrders o
      INNER JOIN $tableReps r ON (o.$colRep1 = r.$colCode OR o.$colRep0 = r.$colCode)
      WHERE $whereClause
      ORDER BY r.$colName
    ''', args);
  }

  Future<List<Map<String, dynamic>>> getFilteredCustomers(
    String dateStr,
    String? siteCode,
    String? salesmanCode,
  ) async {
    final db = await instance.database;
    String whereClause = 'o.$colDeliveryDate LIKE ?';
    List<dynamic> args = ['$dateStr%'];

    if (siteCode != null && siteCode.isNotEmpty) {
      whereClause += ' AND o.$colSite = ?';
      args.add(siteCode);
    }

    if (salesmanCode != null && salesmanCode.isNotEmpty) {
      whereClause +=
          ' AND (o.$colRep1 = ? OR o.$colRep0 = ? OR o.$colSalesman = ?)';
      args.add(salesmanCode);
      args.add(salesmanCode);
      args.add(salesmanCode);
    }

    // Customer name is already in the orders table
    return await db.rawQuery('''
      SELECT DISTINCT o.$colCustomerCode AS $colCode, o.$colCustomerName AS $colName
      FROM $tableOrders o
      WHERE $whereClause
      ORDER BY o.$colCustomerName
    ''', args);
  }

  /// Calculates available excess from virtual orders (BLK, CUTS) matching the delivery date.
  Future<List<Map<String, dynamic>>> getExcessPools({
    required String dateStr,
    required String itemCode,
  }) async {
    final db = await instance.database;
    // We look for orders starting with BLK, or CUTS matching the same delivery date.
    // poolQty: Total quantity scanned into the bulk order.
    // allocatedQty: Total quantity already "drawn" from this bulk order into real orders.
    return await db.rawQuery(
      '''
      SELECT 
        o.$colOrderNum AS soNumber,
        (SELECT COALESCE(SUM(s.$columnQuantity), 0) 
         FROM $tableScans s 
         WHERE s.$columnSoNumber = o.$colOrderNum 
           AND s.$columnProductCode = ?
           AND s.$columnItemStatus NOT IN ('DELETED_ORIGINAL', 'REVERSED')
           AND (s.$columnBarcode IS NULL OR s.$columnBarcode NOT LIKE 'ALLOC-OUT-%')) AS poolQty,
        (SELECT COALESCE(SUM(-s.$columnQuantity), 0) 
         FROM $tableScans s 
         WHERE s.$columnSoNumber = o.$colOrderNum
           AND s.$columnItemStatus NOT IN ('DELETED_ORIGINAL', 'REVERSED')
           AND s.$columnBarcode LIKE 'ALLOC-OUT-%'
           AND s.$columnProductCode = ?) AS allocatedQty
      FROM $tableOrders o
      WHERE (o.$colOrderNum LIKE 'BLK-%' 
          OR o.$colOrderNum LIKE 'CUTS-%')
        AND o.$colDeliveryDate LIKE ?
    ''',
      [itemCode, itemCode, '$dateStr%'],
    );
  }

  /// Calculates aggregated availability (Produced - Allocated) for all bulk products on a date.
  Future<Map<String, double>> getExcessPoolSummaries(String dateStr) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> results = await db.rawQuery(
      '''
      SELECT 
        s.$columnProductCode,
        SUM(CASE WHEN (s.$columnSoNumber LIKE 'BLK-%' OR s.$columnSoNumber LIKE 'CUTS-%') AND s.$columnItemStatus NOT IN ('DELETED_ORIGINAL', 'REVERSED') AND (s.$columnBarcode IS NULL OR s.$columnBarcode NOT LIKE 'ALLOC-OUT-%') THEN s.$columnQuantity ELSE 0 END) AS poolQty,
        SUM(CASE WHEN (s.$columnSoNumber LIKE 'BLK-%' OR s.$columnSoNumber LIKE 'CUTS-%') AND s.$columnItemStatus NOT IN ('DELETED_ORIGINAL', 'REVERSED') AND s.$columnBarcode LIKE 'ALLOC-OUT-%' THEN -s.$columnQuantity ELSE 0 END) AS allocatedQty
      FROM $tableScans s
      INNER JOIN $tableOrders o ON s.$columnSoNumber = o.$colOrderNum
      WHERE o.$colDeliveryDate LIKE ?
      GROUP BY s.$columnProductCode
    ''',
      ['$dateStr%'],
    );

    final Map<String, double> summaries = {};
    for (var row in results) {
      final double pool = (row['poolQty'] as num).toDouble();
      final double allocated = (row['allocatedQty'] as num).toDouble();
      final double available = pool - allocated;
      if (available > 0.001) {
        summaries[row[columnProductCode] as String] = available;
      }
    }
    return summaries;
  }

  // --- LABEL AUDIT METHODS ---

  Future<int> insertLabelAudit(Map<String, dynamic> audit) async {
    final db = await instance.database;
    final row = Map<String, dynamic>.from(audit);

    // Retrieve username and device ID
    final prefs = await SharedPreferences.getInstance();
    final username = prefs.getString('username') ?? 'unknown';
    final deviceId = DeviceInfoService.instance.deviceInfo;

    row[colDeviceId] = deviceId;
    row[colPrintedBy] = '$username on $deviceId';

    return await db.insert(
      tableLabelAudits,
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedLabelAudits() async {
    final db = await instance.database;
    return await db.query(
      tableLabelAudits,
      where: '$columnIsSynced = ?',
      whereArgs: [0],
    );
  }

  Future<int> markLabelAuditsSynced(List<String> labelIds) async {
    if (labelIds.isEmpty) return 0;
    final db = await instance.database;
    final placeholders = List.generate(
      labelIds.length,
      (index) => '?',
    ).join(', ');
    return await db.update(
      tableLabelAudits,
      {columnIsSynced: 1},
      where: '$colLabelId IN ($placeholders)',
      whereArgs: labelIds,
    );
  }

  // --- GLOBAL SETTINGS HELPERS ---

  Future<List<Map<String, dynamic>>> getAllGlobalSettings() async {
    final db = await instance.database;
    // Returns the most recent record for each setting key
    return await db.rawQuery('''
      SELECT * FROM (
        SELECT * FROM $tableGlobalSettings ORDER BY $colSettingLastUpdated DESC
      ) GROUP BY $colSettingKey
    ''');
  }

  Future<void> updateGlobalSetting(
    String key,
    String value, {
    bool isSynced = false,
    String? updatedBy,
  }) async {
    final db = await instance.database;
    await db.insert(
      tableGlobalSettings,
      {
        colSettingKey: key,
        colSettingValue: value,
        colSettingIsSynced: isSynced ? 1 : 0,
        colSettingLastUpdated: DateTime.now().toIso8601String(),
        colSettingUpdatedBy: updatedBy,
        colSettingAction: 'INSERT',
      },
      // Removed conflict algorithm to ensure it always inserts a new row (ledger)
    );
  }

  Future<String?> getGlobalSetting(String key) async {
    final db = await instance.database;
    final rows = await db.query(
      tableGlobalSettings,
      where: '$colSettingKey = ?',
      whereArgs: [key],
      orderBy: '$colSettingLastUpdated DESC, id DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first[colSettingValue]?.toString();
  }

  Future<void> saveGlobalSettingsMap(Map<String, String> settingsMap) async {
    if (settingsMap.isEmpty) return;
    final currentRows = await getAllGlobalSettings();
    final currentMap = <String, Map<String, dynamic>>{
      for (final row in currentRows)
        if (row[colSettingKey] != null) row[colSettingKey].toString(): row,
    };

    for (final entry in settingsMap.entries) {
      final existing = currentMap[entry.key];
      final existingUnsynced = existing != null && (existing[colSettingIsSynced] == 0);
      // Do not overwrite a pending offline local change until it has pushed to the server
      if (existingUnsynced) continue;

      final existingVal = existing?[colSettingValue]?.toString();
      if (existingVal == entry.value) continue;

      await updateGlobalSetting(entry.key, entry.value, isSynced: true);
    }
  }

  Future<double> getMaxDiscountPercent({double fallback = 5.0}) async {
    try {
      final raw = await getGlobalSetting('MaxDiscountPercent');
      if (raw == null || raw.trim().isEmpty) return fallback;
      final parsed = double.tryParse(raw.trim());
      if (parsed == null || parsed.isNaN || parsed.isInfinite) return fallback;
      return parsed.clamp(0.0, 100.0);
    } catch (_) {
      return fallback;
    }
  }

  Future<int> getGlobalSettingsUnsyncedCount() async {
    final db = await instance.database;
    try {
      final count = Sqflite.firstIntValue(
        await db.rawQuery(
          'SELECT COUNT(*) FROM $tableGlobalSettings WHERE $colSettingIsSynced = 0',
        ),
      );
      return count ?? 0;
    } catch (e) {
      debugPrint("Error getting settings unsynced count: $e");
      return 0;
    }
  }

  // ==========================================
  // DELIVERY SCAN METHODS
  // ==========================================

  Future<bool> insertDeliveryScan(
    String qrPayload,
    List<String> soNumbers,
  ) async {
    final db = await instance.database;
    bool anyInserted = false;
    final timestamp = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      for (var so in soNumbers) {
        final id = await txn.insert(tableDeliveryScans, {
          colDelScanPayload: qrPayload,
          colDelScanSoNumber: so,
          colDelScanTimestamp: timestamp,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (id != 0) anyInserted = true;
      }
    });
    return anyInserted; // returns true if it was a new scan, false if it was completely a duplicate
  }

  Future<List<String>> getScannedDeliveryOrders() async {
    final db = await instance.database;
    final result = await db.query(
      tableDeliveryScans,
      columns: [colDelScanSoNumber],
    );
    return result
        .map((r) => r[colDelScanSoNumber] as String)
        .toSet()
        .toList(); // Unique SO numbers
  }

  Future<void> clearDeliveryScans() async {
    final db = await instance.database;
    await db.delete(tableDeliveryScans);
  }

  Future<List<Map<String, dynamic>>> getUnsyncedGlobalSettings() async {
    final db = await instance.database;
    return await db.query(
      tableGlobalSettings,
      where: '$colSettingIsSynced = 0',
    );
  }

  Future<void> markSettingsAsSynced(List<String> keys) async {
    if (keys.isEmpty) return;
    final db = await instance.database;
    final placeholders = List.generate(keys.length, (i) => '?').join(', ');
    await db.update(
      tableGlobalSettings,
      {colSettingIsSynced: 1},
      where: '$colSettingKey IN ($placeholders)',
      whereArgs: keys,
    );
  }

  Future<List<Map<String, dynamic>>> getProductionSummaryByDate(
    String dateStr, {
    String? site,
  }) async {
    final db = await instance.database;

    String whereClause = 'ord.$colDeliveryDate LIKE ?';
    List<dynamic> whereArgs = ['$dateStr%'];

    if (site != null && site.isNotEmpty) {
      whereClause += ' AND ord.$colSite = ?';
      whereArgs.add(site);
    }

    final query =
        '''
      SELECT 
        det.*,
        ord.$colCustomerName as customerName,
        ord.$colCustomerCode as customerCode,
        (COALESCE(det.$colDetScanned, 0) + COALESCE(scn.totalManufacturedQty, 0)) as reconciledManufactured,
        (COALESCE(det.$colDetEaScanned, 0) + COALESCE(scn.totalEaQty, 0)) as reconciledEaQuantity,
        COALESCE(scn.lot, det.$colDetLot) as lot,
        COALESCE(scn.location, det.$colDetLocation) as location,
        COALESCE(scn.timestamp, det.$colDetCreatedAt) as timestamp
      FROM $tableDetails det
      INNER JOIN $tableOrders ord ON det.$colDetSoNum = ord.$colOrderNum
      LEFT JOIN (
        SELECT 
          $columnSoNumber, 
          $columnProductCode, 
          SUM(CASE WHEN $columnIsReflected = 0 THEN $columnManufacturedQuantity ELSE 0 END) as totalManufacturedQty,
          SUM(CASE WHEN $columnIsReflected = 0 THEN $columnEaQuantity ELSE 0 END) as totalEaQty,
          MAX($columnLot) as lot,
          MAX($columnLocationCode) as location,
          MAX($columnTimestamp) as timestamp
        FROM $tableScans
        GROUP BY $columnSoNumber, $columnProductCode
      ) scn ON det.$colDetSoNum = scn.$columnSoNumber 
        AND det.$colDetItemCode = scn.$columnProductCode
      WHERE $whereClause
    ''';

    return await db.rawQuery(query, whereArgs);
  }

  Future<bool> isEodCompleted(String dateStr) async {
    return await isEodProcessAudited(dateStr);
  }

  Future<void> markEodCompleted(
    String dateStr,
    String workOrder, {
    String? completedBy,
  }) async {
    final db = await instance.database;
    await db.insert(tableEodStatus, {
      'productionDate': dateStr,
      'workOrder': workOrder,
      'completedAt': DateTime.now().toIso8601String(),
      'completedBy': completedBy ?? 'User',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> insertOfflineAuditLog({
    required String entity,
    required String action,
    required String payload,
  }) async {
    final db = await instance.database;
    await db.insert(tableOfflineAuditLogs, {
      'entity': entity,
      'action': action,
      'payload': payload,
      'timestamp': DateTime.now().toIso8601String(),
      'deviceId': DeviceInfoService.instance.deviceInfo,
      'isSynced': 0,
    });
  }

  Future<List<Map<String, dynamic>>> getUnsyncedOfflineAudits() async {
    final db = await instance.database;
    return await db.query(tableOfflineAuditLogs, where: 'isSynced = 0');
  }

  Future<void> deductFromDetailSummary({
    required String soNumber,
    required String itemCode,
    required double weight,
    required double eaQuantity,
  }) async {
    final db = await instance.database;
    final rows = await db.rawUpdate(
      '''
      UPDATE $tableDetails 
      SET $colDetScanned = COALESCE($colDetScanned, 0) - ?,
          $colDetEaScanned = COALESCE($colDetEaScanned, 0) - ?,
          $columnIsSynced = 0
      WHERE UPPER($colDetSoNum) = UPPER(?) AND UPPER($colDetItemCode) = UPPER(?)
    ''',
      [weight, eaQuantity, soNumber, itemCode],
    );
    debugPrint(
      "deductFromDetailSummary: $rows rows updated for $itemCode in $soNumber (marked as unsynced)",
    );
  }

  Future<void> markOfflineAuditsAsSynced(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await instance.database;
    await db.update(tableOfflineAuditLogs, {
      'isSynced': 1,
    }, where: 'id IN (${ids.join(", ")})');
  }

  Future<void> deleteScan(String barcode) async {
    final db = await instance.database;
    await db.delete(
      tableScans,
      where: '$columnBarcode = ?',
      whereArgs: [barcode],
    );
  }

  Future<void> deleteScanBySyncId(String syncId) async {
    final db = await instance.database;
    await db.delete(
      tableScans,
      where: '$columnSyncId = ?',
      whereArgs: [syncId],
    );
  }

  Future<void> updateScanStatusBySyncId(String syncId, String status) async {
    final db = await instance.database;
    await db.update(
      tableScans,
      {columnItemStatus: status, columnIsSynced: 0},
      where: '$columnSyncId = ?',
      whereArgs: [syncId],
    );
  }

  Future<void> insertX3SoapAudit({
    required String endpoint,
    required String status,
    required String message,
  }) async {
    final db = await instance.database;
    final username =
        await SecureStorageService().getUsername() ?? 'UnknownUser';

    await db.insert(tableX3SoapAudits, {
      columnTimestamp: DateTime.now().toIso8601String(),
      'endpoint': endpoint,
      'status': status,
      'message': message,
      colDeviceId: DeviceInfoService.instance.deviceInfo,
      'username': username,
    });
  }

  Future<List<Map<String, dynamic>>> getLocalProductionScans(
    String soNumber,
    String productCode,
  ) async {
    final db = await instance.database;
    return await db.query(
      tableScans,
      where: '$columnSoNumber = ? AND $columnProductCode = ?',
      whereArgs: [soNumber, productCode],
      orderBy: '$columnTimestamp DESC',
    );
  }

  Future<void> insertEodProcessAudit({
    required String eodDate,
    required String workOrderNumber,
  }) async {
    final db = await instance.database;
    final username =
        await SecureStorageService().getUsername() ?? 'UnknownUser';

    await db.insert(tableEodProcessAudits, {
      'id': const Uuid().v4(),
      'eodDate': eodDate,
      'workOrderNumber': workOrderNumber,
      'triggeredBy': username,
      'deviceId': DeviceInfoService.instance.deviceInfo,
      'timestamp': DateTime.now().toIso8601String(),
      'isSynced': 0,
      'isDeactivated': 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<bool> isEodProcessAudited(String dateStr) async {
    final db = await instance.database;
    final res = await db.query(
      tableEodProcessAudits,
      where: 'eodDate = ? AND isDeactivated = 1',
      whereArgs: [dateStr],
    );
    return res.isNotEmpty;
  }

  Future<List<Map<String, dynamic>>> getUnsyncedEodProcessAudits() async {
    final db = await instance.database;
    return await db.query(tableEodProcessAudits, where: 'isSynced = 0');
  }

  Future<void> markEodProcessAuditsSynced(List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await instance.database;
    final batch = db.batch();
    for (final id in ids) {
      batch.update(
        tableEodProcessAudits,
        {'isSynced': 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    await batch.commit(noResult: true);
  }

  static List<Map<String, dynamic>> _parseCustomers(List<dynamic> customers) {
    return customers.map((customer) => {
      'code': customer['code']?.toString().trim() ?? '',
      'name': customer['name']?.toString().trim() ?? '',
      'paymentTerm': customer['paymentTerm'],
      'creditLimit': customer['creditLimit'],
      'statusFlag': customer['statusFlag'],
      'taxRule': customer['taxRule'],
      'outstandingBalance': customer['outstandingBalance'],
      'x3OutstandingBalance': customer['outstandingBalance'],
      'bcgcod': (customer['bcgcod'] ?? customer['Bcgcod'])?.toString().trim() ?? '',
      'tsccod': (customer['tsccod'] ?? customer['Tsccod'])?.toString().trim() ?? '',
      'bpcsho': (customer['bpcsho'] ?? customer['Bpcsho'])?.toString().trim() ?? '',
      'facilityFlag': customer['facilityFlag'] ?? customer['FacilityFlag'],
      'transactionType': (customer['transactionType'] ?? customer['TransactionType'])?.toString().trim(),
      'tan': (customer['tan'] ?? customer['Tan'])?.toString().trim(),
      'brn': (customer['brn'] ?? customer['Brn'])?.toString().trim(),
      'nic': (customer['nic'] ?? customer['Nic'])?.toString().trim(),
      'address': (customer['address'] ?? customer['Address'])?.toString().trim(),
      'isSynced': 1, // hardcoded from columnIsSynced
    }).toList();
  }

  Future<void> refreshSalesInvoiceTaxData(List<dynamic>? matrix, List<dynamic>? rates) async {
    if (matrix == null && rates == null) return;
    final db = await instance.database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      if (matrix != null) {
        await txn.delete(tableTaxMatrix);
        for (var item in matrix) {
          batch.insert(
            tableTaxMatrix,
            Map<String, dynamic>.from(item),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      if (rates != null) {
        await txn.delete(tableTaxRates);
        for (var item in rates) {
          batch.insert(
            tableTaxRates,
            Map<String, dynamic>.from(item),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> refreshSalesInvoiceCustomers(List<dynamic> customers) async {
    final List<Map<String, dynamic>> parsedData = await compute(_parseCustomers, customers);
    final db = await instance.database;
    
    await db.transaction((txn) async {
      await txn.delete(tableSalesInvoiceCustomers);
      
      const chunkSize = 250;
      for (int i = 0; i < parsedData.length; i += chunkSize) {
        final batch = txn.batch();
        final end = (i + chunkSize < parsedData.length) ? i + chunkSize : parsedData.length;
        final chunk = parsedData.sublist(i, end);
        
        for (var map in chunk) {
          batch.insert(tableSalesInvoiceCustomers, map, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
        await Future.delayed(Duration.zero);
      }

      // Preserve unposted offline/staged local balance deltas across full customer refreshes
      final affectedRows = await txn.rawQuery('''
        SELECT DISTINCT customerNo AS code FROM $tableSiOpenInvoicePayments WHERE COALESCE(isPostedToX3, 0) = 0 AND customerNo IS NOT NULL AND customerNo != ''
        UNION
        SELECT DISTINCT customerCode AS code FROM $tableSiInvoices WHERE COALESCE(isSynced, 0) = 0 AND COALESCE(isReversed, 0) = 0 AND customerCode IS NOT NULL AND customerCode != ''
        UNION
        SELECT DISTINCT customerCode AS code FROM $tableSiCreditNotes WHERE COALESCE(isSynced, 0) = 0 AND UPPER(COALESCE(settlementType, '')) = 'CREDIT' AND customerCode IS NOT NULL AND customerCode != ''
      ''');
      for (final row in affectedRows) {
        final code = row['code']?.toString().trim() ?? '';
        if (code.isNotEmpty) {
          await recomputeCustomerEffectiveBalance(txn, code);
        }
      }
    });
  }

  Future<List<String>> getDistinctPaymentTerms() async {
    final db = await instance.database;
    final result = await db.rawQuery(
      'SELECT DISTINCT paymentTerm FROM $tableSalesInvoiceCustomers WHERE paymentTerm IS NOT NULL AND paymentTerm != ""',
    );
    return result.map((r) => r['paymentTerm'].toString()).toList();
  }

  Future<Map<String, dynamic>?> getSalesInvoiceCustomerByCode(String code) async {
    final db = await instance.database;
    final results = await db.query(
      tableSalesInvoiceCustomers,
      where: '$colCode = ?',
      whereArgs: [code],
      limit: 1,
    );
    if (results.isNotEmpty) {
      return results.first;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getPaginatedSalesInvoiceCustomers({
    int limit = 25,
    int offset = 0,
    String query = '',
    List<String>? statusFilters,
    List<String>? paymentTermFilters,
  }) async {
    final db = await instance.database;

    List<String> whereClauses = [];
    List<dynamic> whereArgs = [];

    if (query.isNotEmpty) {
      whereClauses.add('($colName LIKE ? OR $colCode LIKE ?)');
      whereArgs.addAll(['%$query%', '%$query%']);
    }

    if (statusFilters != null && statusFilters.isNotEmpty) {
      whereClauses.add(
        'statusFlag IN (${List.filled(statusFilters.length, '?').join(',')})',
      );
      whereArgs.addAll(statusFilters);
    }

    if (paymentTermFilters != null && paymentTermFilters.isNotEmpty) {
      whereClauses.add(
        'paymentTerm IN (${List.filled(paymentTermFilters.length, '?').join(',')})',
      );
      whereArgs.addAll(paymentTermFilters);
    }

    String? finalWhere = whereClauses.isEmpty
        ? null
        : whereClauses.join(' AND ');

    return await db.query(
      tableSalesInvoiceCustomers,
      where: finalWhere,
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: '$colName COLLATE NOCASE',
      limit: limit,
      offset: offset,
    );
  }

  // --- Sales Invoice Sync Methods ---
  
  Future<List<Map<String, dynamic>>> getUnsyncedSalesInvoices() async {
    final db = await database;
    if (!DeviceInfoService.instance.isFiscalisationEnabled) {
      return await db.query(
        tableSiInvoices,
        where: '(isSynced = ? OR isSynced IS NULL) AND (isReversed = ? OR isReversed IS NULL)',
        whereArgs: [0, 0],
      );
    }
    return await db.query(
      tableSiInvoices,
      where: '(isSynced = ? OR isSynced IS NULL) AND (isReversed = ? OR isReversed IS NULL) AND isFiscalised = ?',
      whereArgs: [0, 0, 1],
    );
  }

  Future<List<Map<String, dynamic>>> getSalesInvoiceLines(String invoiceId) async {
    final db = await database;
    return await db.query(
      tableSiInvoiceLines,
      where: 'invoiceId = ?',
      whereArgs: [invoiceId],
      orderBy: 'lineId ASC',
    );
  }

  Future<void> markSalesInvoiceSynced(String invoiceId, {String? x3DocumentId}) async {
    final db = await database;
    try {
      await db.execute('ALTER TABLE $tableSiInvoices ADD COLUMN x3DocumentId TEXT');
    } catch (_) {}

    final updates = <String, dynamic>{'isSynced': 1};
    if (x3DocumentId != null && x3DocumentId.isNotEmpty) {
      updates['x3DocumentId'] = x3DocumentId;
    }
    await db.update(
      tableSiInvoices,
      updates,
      where: 'invoiceId = ?',
      whereArgs: [invoiceId],
    );
  }

  Future<void> refreshPriceLists(List<dynamic> priceLists) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      await txn.delete(tablePriceLists);
      const chunkSize = 250;
      for (int i = 0; i < priceLists.length; i += chunkSize) {
        final batch = txn.batch();
        final end = (i + chunkSize < priceLists.length) ? i + chunkSize : priceLists.length;
        final chunk = priceLists.sublist(i, end);

        for (var item in chunk) {
          // Convert PascalCase JSON keys (from .NET backend) to camelCase for SQLite columns
          final Map<String, dynamic> row = {};
          (item as Map<String, dynamic>).forEach((key, value) {
            final camelKey = key.isNotEmpty
                ? key[0].toLowerCase() + key.substring(1)
                : key;
            row[camelKey] = value;
          row['focAmtMin'] = row['focAmtMin'] ?? 0.0;
          row['focAmtBkt'] = row['focAmtBkt'] ?? 0.0;
          row['reasonType'] = row['reasonType'] ?? 0;
          });
          batch.insert(tablePriceLists, row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
        await Future.delayed(Duration.zero);
      }

      // Preserve unposted offline/staged local balance deltas across full customer refreshes
      final affectedRows = await txn.rawQuery('''
        SELECT DISTINCT customerNo AS code FROM $tableSiOpenInvoicePayments WHERE COALESCE(isPostedToX3, 0) = 0 AND customerNo IS NOT NULL AND customerNo != ''
        UNION
        SELECT DISTINCT customerCode AS code FROM $tableSiInvoices WHERE COALESCE(isSynced, 0) = 0 AND COALESCE(isReversed, 0) = 0 AND customerCode IS NOT NULL AND customerCode != ''
        UNION
        SELECT DISTINCT customerCode AS code FROM $tableSiCreditNotes WHERE COALESCE(isSynced, 0) = 0 AND UPPER(COALESCE(settlementType, '')) = 'CREDIT' AND customerCode IS NOT NULL AND customerCode != ''
      ''');
      for (final row in affectedRows) {
        final code = row['code']?.toString().trim() ?? '';
        if (code.isNotEmpty) {
          await recomputeCustomerEffectiveBalance(txn, code);
        }
      }
    });
  }

  // --- Credit Note Sync & Query Methods ---

  Future<List<Map<String, dynamic>>> getMergedCreditNoteLines(String creditNoteId) async {
    final db = await database;
    final query = '''
      SELECT 
        cnl.lineId,
        cnl.creditNoteId,
        cnl.lineNo,
        cnl.quantity,
        cnl.originInvoiceId,
        cnl.originLineNo,
        COALESCE(cnl.standaloneSku, il.sku) AS sku,
        COALESCE(cnl.standaloneName, il.name) AS name,
        COALESCE(cnl.standaloneSalesUnit, il.salesUnit, 'EA') AS salesUnit,
        COALESCE(cnl.standalonePrice, il.basePrice, 0.0) AS basePrice,
        COALESCE(cnl.standaloneTaxRule, il.taxRule, '') AS taxRule,
        COALESCE(cnl.standaloneLot, il.lotNumber, '') AS lotNumber,
        COALESCE(cnl.standaloneWarehouse, il.warehouse, '') AS warehouse,
        COALESCE(cnl.standaloneCce0, il.cce0, '') AS cce0,
        COALESCE(cnl.stockStatus, 'A') AS stockStatus,
        cnl.returnCondition AS returnCondition,
        cnl.expiryDate AS expiryDate,
        COALESCE(cnl.location, il.location) AS location
      FROM $tableSiCreditNoteLines cnl
      LEFT JOIN $tableSiInvoiceLines il
        ON cnl.originInvoiceId = il.invoiceId AND cnl.originLineNo = il.lineId
      WHERE cnl.creditNoteId = ?
      ORDER BY cnl.lineNo ASC
    ''';
    return await db.rawQuery(query, [creditNoteId]);
  }

  Future<List<Map<String, dynamic>>> getUnsyncedCreditNotes() async {
    final db = await database;
    if (!DeviceInfoService.instance.isFiscalisationEnabled) {
      return await db.query(
        tableSiCreditNotes,
        where: 'isSynced = ? OR isSynced IS NULL',
        whereArgs: [0],
        orderBy: 'createdAt DESC',
      );
    }
    return await db.query(
      tableSiCreditNotes,
      where: '(isSynced = ? OR isSynced IS NULL) AND isFiscalised = ?',
      whereArgs: [0, 1],
      orderBy: 'createdAt DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getCreditNoteRefunds(String creditNoteId) async {
    final db = await database;
    return await db.query(
      tableSiCreditNoteRefunds,
      where: 'creditNoteId = ?',
      whereArgs: [creditNoteId],
    );
  }

  Future<void> markCreditNoteSynced(
    String creditNoteId, {
    String? x3DocumentId,
    String? x3StockReceiptId,
    String? x3RefundPaymentId,
  }) async {
    final db = await database;
    final updates = <String, dynamic>{'isSynced': 1};
    if (x3DocumentId != null && x3DocumentId.isNotEmpty) {
      updates['x3DocumentId'] = x3DocumentId;
    }
    if (x3StockReceiptId != null && x3StockReceiptId.isNotEmpty) {
      updates['x3StockReceiptId'] = x3StockReceiptId;
    }
    if (x3RefundPaymentId != null && x3RefundPaymentId.isNotEmpty) {
      updates['x3RefundPaymentId'] = x3RefundPaymentId;
    }
    await db.update(
      tableSiCreditNotes,
      updates,
      where: 'creditNoteId = ?',
      whereArgs: [creditNoteId],
    );
  }

  Future<void> markCreditNoteStockReceiptSynced(
    String creditNoteId, {
    String? x3ReceiptId,
  }) async {
    final db = await database;
    final updates = <String, dynamic>{
      if (x3ReceiptId != null && x3ReceiptId.isNotEmpty) 'x3StockReceiptId': x3ReceiptId,
    };
    if (updates.isNotEmpty) {
      await db.update(
        tableSiCreditNotes,
        updates,
        where: 'creditNoteId = ?',
        whereArgs: [creditNoteId],
      );
    }
  }

  Future<List<Map<String, dynamic>>> getPaymentsForInvoice(String invoiceId) async {
    final db = await database;
    return await db.query(
      tableSiPayments,
      where: 'invoiceId = ?',
      whereArgs: [invoiceId],
      orderBy: 'paymentId ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedPayments() async {
    final db = await database;
    return await db.query(
      tableSiPayments,
      where: 'isSynced = ? OR isSynced IS NULL',
      whereArgs: [0],
      orderBy: 'paymentId ASC',
    );
  }

  Future<void> markPaymentsSynced(
    String invoiceId, {
    String? x3PaymentId,
    String? x3InvoiceDocumentId,
  }) async {
    final db = await database;
    final updates = <String, dynamic>{
      'isSynced': 1,
      'syncError': null,
    };
    if (x3PaymentId != null && x3PaymentId.isNotEmpty) {
      updates['x3PaymentId'] = x3PaymentId;
    }
    if (x3InvoiceDocumentId != null && x3InvoiceDocumentId.isNotEmpty) {
      updates['x3InvoiceDocumentId'] = x3InvoiceDocumentId;
    }
    await db.update(
      tableSiPayments,
      updates,
      where: 'invoiceId = ?',
      whereArgs: [invoiceId],
    );
  }

  Future<void> markCreditNoteRefundsSynced(
    String creditNoteId, {
    String? x3PaymentId,
  }) async {
    final db = await database;
    final updates = <String, dynamic>{
      'isSynced': 1,
      'syncError': null,
    };
    if (x3PaymentId != null && x3PaymentId.isNotEmpty) {
      updates['x3PaymentId'] = x3PaymentId;
    }
    await db.update(
      tableSiCreditNoteRefunds,
      updates,
      where: 'creditNoteId = ?',
      whereArgs: [creditNoteId],
    );
  }

  Future<void> markPaymentError(int paymentId, String error) async {
    final db = await database;
    await db.update(
      tableSiPayments,
      {'syncError': error},
      where: 'paymentId = ?',
      whereArgs: [paymentId],
    );
  }

  Future<List<Map<String, dynamic>>> getCreditNotes({
    String? creditNoteType,
    String? customerCode,
    int? limit,
    int? offset,
  }) async {
    final db = await database;
    List<String> whereClauses = [];
    List<dynamic> whereArgs = [];

    if (creditNoteType != null && creditNoteType.isNotEmpty) {
      whereClauses.add('creditNoteType = ?');
      whereArgs.add(creditNoteType);
    }
    if (customerCode != null && customerCode.isNotEmpty) {
      whereClauses.add('customerCode = ?');
      whereArgs.add(customerCode);
    }

    return await db.query(
      tableSiCreditNotes,
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'createdAt DESC',
      limit: limit,
      offset: offset,
    );
  }

  Future<List<Map<String, dynamic>>> getLinkedCreditNotes(String originalInvoiceId) async {
    final db = await database;
    return await db.query(
      tableSiCreditNotes,
      where: 'originalInvoiceId = ?',
      whereArgs: [originalInvoiceId],
      orderBy: 'createdAt DESC',
    );
  }

  Future<Map<String, dynamic>?> getSalesInvoiceById(String invoiceId) async {
    final db = await database;
    final results = await db.query(
      tableSiInvoices,
      where: 'invoiceId = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  Future<Map<String, dynamic>?> getCreditNoteById(String creditNoteId) async {
    final db = await database;
    final results = await db.query(
      tableSiCreditNotes,
      where: 'creditNoteId = ?',
      whereArgs: [creditNoteId],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  // ==========================================
  // SALES REP METHODS
  // ==========================================

  Future<void> upsertSalesReps(List<Map<String, dynamic>> reps) async {
    final db = await database;
    final batch = db.batch();
    for (var rep in reps) {
      batch.insert(
        tableReps,
        {
          'code': (rep['code'] ?? rep['salesRepCode'] ?? rep['SalesRepCode'] ?? '').toString().trim(),
          'name': (rep['name'] ?? rep['salesRepName'] ?? rep['SalesRepName'] ?? '').toString().trim(),
          'assignedSite': (rep['assignedSite'] ?? rep['AssignedSite'] ?? '').toString().trim(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, dynamic>>> getSalesReps({String? siteCode}) async {
    final db = await database;
    if (siteCode != null && siteCode.trim().isNotEmpty) {
      return await db.query(
        tableReps,
        where: 'assignedSite = ? OR assignedSite = "" OR assignedSite IS NULL',
        whereArgs: [siteCode.trim()],
        orderBy: 'code ASC',
      );
    }
    return await db.query(
      tableReps,
      orderBy: 'code ASC',
    );
  }

  Future<int> getSalesRepsCount() async {
    final db = await database;
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM $tableReps'),
    );
    return count ?? 0;
  }

  Future<void> saveSelectedSalesReps(
    List<Map<String, dynamic>> selectedReps, {
    String? username,
  }) async {
    final db = await database;
    final user = (username ?? '').trim();
    await db.transaction((txn) async {
      if (user.isNotEmpty) {
        await txn.delete(
          tableUserSelectedReps,
          where: 'username = ?',
          whereArgs: [user],
        );
      } else {
        await txn.delete(tableUserSelectedReps);
      }
      for (var rep in selectedReps) {
        final code = (rep['code'] ?? rep['salesRepCode'] ?? rep['SalesRepCode'] ?? '').toString().trim();
        final name = (rep['name'] ?? rep['salesRepName'] ?? rep['SalesRepName'] ?? '').toString().trim();
        final assignedSite = (rep['assignedSite'] ?? rep['AssignedSite'] ?? '').toString().trim();
        if (code.isNotEmpty) {
          await txn.insert(
            tableUserSelectedReps,
            {
              'code': code,
              'name': name,
              'assignedSite': assignedSite,
              'username': user,
              'selectedAt': DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  Future<List<Map<String, dynamic>>> getSelectedSalesReps({String? username}) async {
    final db = await database;
    final user = (username ?? '').trim();
    if (user.isNotEmpty) {
      final userSpecific = await db.query(
        tableUserSelectedReps,
        where: 'username = ?',
        whereArgs: [user],
        orderBy: 'code ASC',
      );
      if (userSpecific.isNotEmpty) {
        return userSpecific;
      }
    }
    return await db.query(
      tableUserSelectedReps,
      orderBy: 'code ASC',
    );
  }

  Future<void> clearSelectedSalesReps({String? username}) async {
    final db = await database;
    final user = (username ?? '').trim();
    if (user.isNotEmpty) {
      await db.delete(
        tableUserSelectedReps,
        where: 'username = ?',
        whereArgs: [user],
      );
    } else {
      await db.delete(tableUserSelectedReps);
    }
  }

  Future<List<Map<String, dynamic>>> getSalesInvoiceCustomers({String? searchQuery}) async {
    final db = await database;
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      return await db.query(
        tableSalesInvoiceCustomers,
        where: 'LOWER($colCode) LIKE ? OR LOWER($colName) LIKE ?',
        whereArgs: [q, q],
        orderBy: '$colName ASC',
      );
    }
    return await db.query(
      tableSalesInvoiceCustomers,
      orderBy: '$colName ASC',
    );
  }

  // ==========================================
  // Open Invoices & Credit Notes (INV / CN)
  // ==========================================

  Future<void> refreshOpenInvoices(List<dynamic> rawList) async {
    final db = await database;
    await db.transaction((txn) async {
      // Reconcile with pending local payments not yet posted to Sage X3 via EOD ZGAS
      final unsynced = await txn.query(
        tableSiOpenInvoicePayments,
        where: 'COALESCE(isPostedToX3, 0) = 0',
      );
      final Map<String, double> pendingPayments = {};
      for (final p in unsynced) {
        final doc = (p['documentNo'] ?? '').toString();
        final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
        if (doc.isNotEmpty) {
          pendingPayments[doc] = (pendingPayments[doc] ?? 0.0) + amt;
        }
      }

      final nowIso = DateTime.now().toIso8601String();
      const chunkSize = 250;
      Batch batch = txn.batch();
      int batchCount = 0;

      for (final item in rawList) {
        if (item is! Map) continue;
        final docNo = (item['documentNo'] ?? item['DocumentNo'] ?? '').toString().trim();
        final custNo = (item['customerNo'] ?? item['CustomerNo'] ?? '').toString().trim();
        final custName = (item['customerName'] ?? item['CustomerName'] ?? '').toString().trim();
        final dueDate = (item['dueDate'] ?? item['DueDate'] ?? '').toString().trim();
        final site = (item['site'] ?? item['Site'] ?? '').toString().trim();
        final company = (item['company'] ?? item['Company'] ?? '').toString().trim();
        final docType = (item['docType'] ?? item['DocType'] ?? 'INV').toString().trim();
        final rawRemaining = ((item['remainingAmtLCY'] ?? item['RemainingAmtLCY']) as num?)?.toDouble() ?? 0.0;

        if (docNo.isEmpty || dueDate.isEmpty) continue;

        // Strictly exclude credit notes from open invoices storage
        if (docType == 'CN' || rawRemaining <= 0.001) continue;

        final pendingDeduction = pendingPayments[docNo] ?? 0.0;
        final effectiveRemaining = ((rawRemaining - pendingDeduction) * 100.0).round() / 100.0;

        final isPaid = (docType == 'INV' && effectiveRemaining <= 0.001) ||
            (docType == 'CN' && effectiveRemaining >= -0.001)
            ? 1
            : 0;

        batch.insert(
          tableSiOpenInvoices,
          {
            'documentNo': docNo,
            'customerNo': custNo,
            'customerName': custName,
            'dueDate': dueDate,
            'site': site,
            'company': company,
            'docType': docType,
            'remainingAmtLCY': effectiveRemaining,
            'allocatedAmount': pendingDeduction,
            'isPaid': isPaid,
            'lastSyncAt': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        batchCount++;
        if (batchCount >= chunkSize) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          batchCount = 0;
          await Future.delayed(Duration.zero);
        }
      }

      if (batchCount > 0) {
        await batch.commit(noResult: true);
      }
    });
  }

  Future<int> refreshOpenInvoicesForCustomer(String customerNo, List<dynamic> rawList) async {
    final db = await database;
    final cust = customerNo.trim();
    if (cust.isEmpty) return 0;

    int activeCount = 0;
    await db.transaction((txn) async {
      // 1. Wipe previous open invoices for THIS customer
      await txn.delete(
        tableSiOpenInvoices,
        where: 'customerNo = ?',
        whereArgs: [cust],
      );

      // 2. Reconcile with pending local payments not yet posted to Sage X3 via EOD ZGAS
      final unsynced = await txn.query(
        tableSiOpenInvoicePayments,
        where: 'customerNo = ? AND COALESCE(isPostedToX3, 0) = 0',
        whereArgs: [cust],
      );
      final Map<String, double> pendingPayments = {};
      for (final p in unsynced) {
        final doc = (p['documentNo'] ?? '').toString();
        final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
        if (doc.isNotEmpty) {
          pendingPayments[doc] = (pendingPayments[doc] ?? 0.0) + amt;
        }
      }

      // 3. Insert fresh open invoices in batch
      final nowIso = DateTime.now().toIso8601String();
      final batch = txn.batch();
      int batchCount = 0;
      for (final item in rawList) {
        if (item is! Map) continue;
        final docNo = (item['documentNo'] ?? item['DocumentNo'] ?? '').toString().trim();
        final custNo = (item['customerNo'] ?? item['CustomerNo'] ?? cust).toString().trim();
        final custName = (item['customerName'] ?? item['CustomerName'] ?? '').toString().trim();
        final dueDate = (item['dueDate'] ?? item['DueDate'] ?? '').toString().trim();
        final site = (item['site'] ?? item['Site'] ?? '').toString().trim();
        final company = (item['company'] ?? item['Company'] ?? '').toString().trim();
        final docType = (item['docType'] ?? item['DocType'] ?? 'INV').toString().trim();
        final rawRemaining = ((item['remainingAmtLCY'] ?? item['RemainingAmtLCY']) as num?)?.toDouble() ?? 0.0;

        if (docNo.isEmpty || dueDate.isEmpty) continue;

        // Strictly exclude credit notes from open invoices storage
        if (docType == 'CN' || rawRemaining <= 0.001) continue;

        final pendingDeduction = pendingPayments[docNo] ?? 0.0;
        final effectiveRemaining = ((rawRemaining - pendingDeduction) * 100.0).round() / 100.0;

        final isPaid = (docType == 'INV' && effectiveRemaining <= 0.001) ||
            (docType == 'CN' && effectiveRemaining >= -0.001)
            ? 1
            : 0;

        if (isPaid == 0) {
          activeCount++;
        }

        batch.insert(
          tableSiOpenInvoices,
          {
            'documentNo': docNo,
            'customerNo': custNo,
            'customerName': custName,
            'dueDate': dueDate,
            'site': site,
            'company': company,
            'docType': docType,
            'remainingAmtLCY': effectiveRemaining,
            'allocatedAmount': pendingDeduction,
            'isPaid': isPaid,
            'lastSyncAt': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        batchCount++;
      }
      if (batchCount > 0) {
        await batch.commit(noResult: true);
      }
    });

    return activeCount;
  }

  Future<void> updateCustomerProfileAndFinancials({
    required String customerCode,
    double? outstandingBalance,
    double? creditLimit,
    String? statusFlag,
    String? paymentTerm,
    String? taxRule,
    String? name,
  }) async {
    final db = await database;
    final cleanCode = customerCode.trim();
    final Map<String, dynamic> updates = {};
    if (outstandingBalance != null) updates['x3OutstandingBalance'] = outstandingBalance;
    if (creditLimit != null) updates['creditLimit'] = creditLimit;
    if (statusFlag != null && statusFlag.isNotEmpty) updates['statusFlag'] = statusFlag;
    if (paymentTerm != null && paymentTerm.isNotEmpty) updates['paymentTerm'] = paymentTerm;
    if (taxRule != null && taxRule.isNotEmpty) updates['taxRule'] = taxRule;
    if (name != null && name.isNotEmpty) updates[colName] = name;

    if (updates.isNotEmpty) {
      await db.transaction((txn) async {
        await txn.update(
          tableSalesInvoiceCustomers,
          updates,
          where: '$colCode = ?',
          whereArgs: [cleanCode],
        );
        if (outstandingBalance != null) {
          await recomputeCustomerEffectiveBalance(txn, cleanCode);
        }
      });
    }
  }

  /// Idempotently computes and saves `tbl_si_customers.outstandingBalance` from the last
  /// authoritative Sage X3 balance plus all unposted local deltas:
  ///   effective = x3OutstandingBalance + unpostedCreditSales - unpostedCollections - unpostedCreditReturns
  Future<double> recomputeCustomerEffectiveBalance(
    DatabaseExecutor dbExec,
    String customerCode,
  ) async {
    final cleanCode = customerCode.trim();
    if (cleanCode.isEmpty) return 0.0;

    final custRows = await dbExec.query(
      tableSalesInvoiceCustomers,
      columns: ['x3OutstandingBalance', 'outstandingBalance'],
      where: '$colCode = ?',
      whereArgs: [cleanCode],
      limit: 1,
    );
    if (custRows.isEmpty) return 0.0;

    final rawX3 = custRows.first['x3OutstandingBalance'];
    final baseBalance = (rawX3 as num?)?.toDouble() ??
        (custRows.first['outstandingBalance'] as num?)?.toDouble() ??
        0.0;

    double unpostedCollections = 0.0;
    try {
      final colRes = await dbExec.rawQuery(
        'SELECT COALESCE(SUM(amount), 0.0) AS total FROM $tableSiOpenInvoicePayments WHERE customerNo = ? AND COALESCE(isPostedToX3, 0) = 0',
        [cleanCode],
      );
      unpostedCollections = (colRes.first['total'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    double unpostedCreditSales = 0.0;
    try {
      final payRes = await dbExec.rawQuery(
        '''
        SELECT COALESCE(SUM(P.amount), 0.0) AS total
        FROM $tableSiPayments P
        INNER JOIN $tableSiInvoices I ON P.invoiceId = I.invoiceId
        WHERE I.customerCode = ?
          AND COALESCE(I.isSynced, 0) = 0
          AND COALESCE(I.isReversed, 0) = 0
          AND UPPER(P.method) = 'CREDIT'
        ''',
        [cleanCode],
      );
      final invRes = await dbExec.rawQuery(
        '''
        SELECT COALESCE(SUM(I.grandTotal), 0.0) AS total
        FROM $tableSiInvoices I
        WHERE I.customerCode = ?
          AND COALESCE(I.isSynced, 0) = 0
          AND COALESCE(I.isReversed, 0) = 0
          AND (UPPER(I.status) = 'CREDIT' OR UPPER(I.status) = 'UNPAID')
          AND NOT EXISTS (SELECT 1 FROM $tableSiPayments P WHERE P.invoiceId = I.invoiceId)
        ''',
        [cleanCode],
      );
      unpostedCreditSales = ((payRes.first['total'] as num?)?.toDouble() ?? 0.0) +
          ((invRes.first['total'] as num?)?.toDouble() ?? 0.0);
    } catch (_) {}

    double unpostedCreditReturns = 0.0;
    try {
      final crnRes = await dbExec.rawQuery(
        '''
        SELECT COALESCE(SUM(grandTotal), 0.0) AS total
        FROM $tableSiCreditNotes
        WHERE customerCode = ?
          AND COALESCE(isSynced, 0) = 0
          AND UPPER(COALESCE(settlementType, '')) = 'CREDIT'
        ''',
        [cleanCode],
      );
      unpostedCreditReturns = (crnRes.first['total'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    final computed = baseBalance + unpostedCreditSales - unpostedCollections - unpostedCreditReturns;
    final effective = double.parse((computed < 0.0 ? 0.0 : computed).toStringAsFixed(2));

    await dbExec.update(
      tableSalesInvoiceCustomers,
      {
        'x3OutstandingBalance': baseBalance,
        'outstandingBalance': effective,
      },
      where: '$colCode = ?',
      whereArgs: [cleanCode],
    );
    return effective;
  }

  /// Convenience wrapper using the main database instance.
  Future<double> refreshCustomerEffectiveBalance(String customerCode) async {
    final db = await database;
    return recomputeCustomerEffectiveBalance(db, customerCode);
  }

  Future<List<Map<String, dynamic>>> getOpenInvoices({
    String? siteCode,
    String? customerNo,
    String? docType,
    String? searchQuery,
  }) async {
    final db = await database;
    final whereClauses = <String>['isPaid = 0'];
    final whereArgs = <dynamic>[];

    if (siteCode != null && siteCode.isNotEmpty && siteCode != 'ALL') {
      final finSite = await getFinancialSiteForSalesSite(siteCode);
      if (finSite != siteCode && finSite.isNotEmpty) {
        whereClauses.add('(site = ? OR site = ? OR site = "" OR site IS NULL)');
        whereArgs.addAll([siteCode, finSite]);
      } else {
        whereClauses.add('(site = ? OR site = "" OR site IS NULL)');
        whereArgs.add(siteCode);
      }
    }

    if (customerNo != null && customerNo.isNotEmpty) {
      whereClauses.add('customerNo = ?');
      whereArgs.add(customerNo);
    }

    if (docType != null && docType.isNotEmpty && docType != 'ALL') {
      whereClauses.add('docType = ?');
      whereArgs.add(docType);
    } else if (docType != 'ALL') {
      whereClauses.add("docType = 'INV'");
      whereClauses.add('remainingAmtLCY > 0.001');
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      whereClauses.add('(LOWER(documentNo) LIKE ? OR LOWER(customerName) LIKE ? OR LOWER(customerNo) LIKE ?)');
      whereArgs.addAll([q, q, q]);
    }

    return await db.query(
      tableSiOpenInvoices,
      where: whereClauses.join(' AND '),
      whereArgs: whereArgs,
      orderBy: 'dueDate ASC, documentNo ASC',
    );
  }

  Future<int> purgeCreditNotesFromOpenInvoices() async {
    final db = await database;
    return await db.delete(
      tableSiOpenInvoices,
      where: "docType = 'CN' OR remainingAmtLCY <= 0.001",
    );
  }

  Future<void> recordOpenInvoicePayment(Map<String, dynamic> paymentData) async {
    final db = await database;
    await db.transaction((txn) async {
      final rowToInsert = Map<String, dynamic>.from(paymentData);
      rowToInsert.putIfAbsent('isPostedToX3', () => 0);

      await txn.insert(
        tableSiOpenInvoicePayments,
        rowToInsert,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      final docNo = (rowToInsert['documentNo'] ?? '').toString();
      final custNo = (rowToInsert['customerNo'] ?? '').toString().trim();
      final paidAmt = (rowToInsert['amount'] as num?)?.toDouble() ?? 0.0;

      if (docNo.isNotEmpty && paidAmt > 0) {
        final existing = await txn.query(
          tableSiOpenInvoices,
          where: 'documentNo = ?',
          whereArgs: [docNo],
        );
        for (final row in existing) {
          final id = row['id'] as int;
          final currentRemaining = (row['remainingAmtLCY'] as num?)?.toDouble() ?? 0.0;
          final docType = row['docType'] as String? ?? 'INV';
          double newRemaining = currentRemaining;
          if (docType == 'INV') {
            newRemaining = currentRemaining - paidAmt;
          } else {
            newRemaining = currentRemaining + paidAmt;
          }
          newRemaining = double.parse(newRemaining.toStringAsFixed(2));
          final isPaid = (docType == 'INV' && newRemaining <= 0.001) ||
              (docType == 'CN' && newRemaining >= -0.001)
              ? 1
              : 0;

          await txn.update(
            tableSiOpenInvoices,
            {
              'remainingAmtLCY': newRemaining,
              'allocatedAmount': ((row['allocatedAmount'] as num?)?.toDouble() ?? 0.0) + paidAmt,
              'isPaid': isPaid,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      if (custNo.isNotEmpty && paidAmt > 0) {
        await recomputeCustomerEffectiveBalance(txn, custNo);
      }
    });
  }

  /// Returns paymentIds that have been staged on the backend (isSynced=1) but not yet posted to Sage X3 via EOD ZGAS.
  Future<List<String>> getAwaitingEodOpenInvoicePaymentIds() async {
    final db = await database;
    final rows = await db.query(
      tableSiOpenInvoicePayments,
      columns: ['paymentId'],
      where: 'isSynced = 1 AND COALESCE(isPostedToX3, 0) = 0',
    );
    return rows
        .map((r) => (r['paymentId'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .toList();
  }

  /// Marks open-invoice payment rows confirmed as posted by EOD ZGAS, then recomputes affected customer balances.
  Future<int> markOpenInvoicePaymentsPostedToX3(List<Map<String, dynamic>> statuses) async {
    if (statuses.isEmpty) return 0;
    final db = await database;
    final affectedCustomers = <String>{};
    int updatedCount = 0;

    await db.transaction((txn) async {
      for (final st in statuses) {
        final isPosted = st['isProcessedByX3'] == true || st['isProcessedByX3'] == 1;
        if (!isPosted) continue;
        final paymentId = (st['paymentId'] ?? '').toString().trim();
        if (paymentId.isEmpty) continue;
        final x3DocId = st['x3PaymentId']?.toString().trim();

        final existing = await txn.query(
          tableSiOpenInvoicePayments,
          columns: ['customerNo'],
          where: 'paymentId = ?',
          whereArgs: [paymentId],
          limit: 1,
        );
        if (existing.isEmpty) continue;
        final custNo = (existing.first['customerNo'] ?? '').toString().trim();
        if (custNo.isNotEmpty) affectedCustomers.add(custNo);

        await txn.update(
          tableSiOpenInvoicePayments,
          {
            'isPostedToX3': 1,
            if (x3DocId != null && x3DocId.isNotEmpty) 'x3JournalDocId': x3DocId,
          },
          where: 'paymentId = ?',
          whereArgs: [paymentId],
        );
        updatedCount++;
      }

      for (final custNo in affectedCustomers) {
        await recomputeCustomerEffectiveBalance(txn, custNo);
      }
    });

    return updatedCount;
  }

  /// Marks local SQLite payment/refund/collection rows confirmed posted by device-generated ZGAS SOAP.
  Future<int> markLocalZgasLinesPosted(List<Map<String, dynamic>> postedLines) async {
    if (postedLines.isEmpty) return 0;
    final db = await database;
    final affectedCustomers = <String>{};
    int updated = 0;

    await db.transaction((txn) async {
      for (final line in postedLines) {
        final source = (line['sourceTable'] ?? '').toString().trim().toUpperCase();
        final rawId = (line['localPaymentId'] ?? '').toString().trim();
        final docId = (line['x3JournalDocId'] ?? '').toString().trim();
        if (rawId.isEmpty) continue;

        final updates = <String, dynamic>{
          'isPostedToX3': 1,
          if (docId.isNotEmpty) 'x3JournalDocId': docId,
        };

        if (source == 'SI_PAYMENT') {
          final intId = int.tryParse(rawId);
          if (intId != null) {
            updated += await txn.update(
              tableSiPayments,
              {
                ...updates,
                'isSynced': 1,
                if (docId.isNotEmpty) 'x3PaymentId': docId,
              },
              where: 'paymentId = ?',
              whereArgs: [intId],
            );
          }
        } else if (source == 'CREDIT_NOTE_REFUND') {
          final intId = int.tryParse(rawId);
          if (intId != null) {
            updated += await txn.update(
              tableSiCreditNoteRefunds,
              {
                ...updates,
                'isSynced': 1,
                if (docId.isNotEmpty) 'x3PaymentId': docId,
              },
              where: 'refundId = ?',
              whereArgs: [intId],
            );
          }
        } else if (source == 'OPEN_INVOICE_PAYMENT') {
          final row = await txn.query(
            tableSiOpenInvoicePayments,
            columns: ['customerNo'],
            where: 'paymentId = ?',
            whereArgs: [rawId],
            limit: 1,
          );
          if (row.isNotEmpty) {
            final cust = (row.first['customerNo'] ?? '').toString().trim();
            if (cust.isNotEmpty) affectedCustomers.add(cust);
          }
          updated += await txn.update(
            tableSiOpenInvoicePayments,
            {
              ...updates,
              'isSynced': 1,
            },
            where: 'paymentId = ?',
            whereArgs: [rawId],
          );
        }
      }

      for (final cust in affectedCustomers) {
        await recomputeCustomerEffectiveBalance(txn, cust);
      }
    });

    return updated;
  }

  /// Fetches all allocation rows sharing the same [receiptRef] for grouped multi-invoice display & reprinting.
  Future<List<Map<String, dynamic>>> getOpenInvoicePaymentsByReceiptRef(String receiptRef) async {
    final cleanRef = receiptRef.trim();
    if (cleanRef.isEmpty) return [];
    final db = await database;
    return await db.query(
      tableSiOpenInvoicePayments,
      where: 'receiptRef = ?',
      whereArgs: [cleanRef],
      orderBy: 'documentNo ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedOpenInvoicePayments() async {
    final db = await database;
    return await db.query(
      tableSiOpenInvoicePayments,
      where: 'isSynced = 0',
      orderBy: 'createdAt ASC',
    );
  }

  Future<void> markOpenInvoicePaymentsSynced(List<String> paymentIds) async {
    if (paymentIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      final now = DateTime.now().toIso8601String();
      for (final id in paymentIds) {
        await txn.update(
          tableSiOpenInvoicePayments,
          {'isSynced': 1, 'syncedAt': now},
          where: 'paymentId = ?',
          whereArgs: [id],
        );
      }
    });
  }

  Future<double> getUnsyncedPaymentsSum(String customerNo) async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT SUM(amount) as total FROM $tableSiOpenInvoicePayments WHERE customerNo = ? AND isSynced = 0',
      [customerNo],
    );
    if (result.isNotEmpty && result.first['total'] != null) {
      return (result.first['total'] as num).toDouble();
    }
    return 0.0;
  }

  Future<List<Map<String, dynamic>>> getOpenInvoicePaymentsForDocument(String documentNo) async {
    final db = await database;
    return await db.query(
      tableSiOpenInvoicePayments,
      where: 'documentNo = ?',
      whereArgs: [documentNo],
      orderBy: 'createdAt DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getOpenInvoicePaymentHistory({
    String? customerNo,
    String? siteCode,
    String? searchQuery,
  }) async {
    final db = await database;
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (customerNo != null && customerNo.isNotEmpty) {
      whereClauses.add('customerNo = ?');
      whereArgs.add(customerNo);
    }

    if (siteCode != null && siteCode.isNotEmpty && siteCode != 'ALL') {
      whereClauses.add('(siteCode = ? OR siteCode = "" OR siteCode IS NULL)');
      whereArgs.add(siteCode);
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      whereClauses.add('(LOWER(documentNo) LIKE ? OR LOWER(customerNo) LIKE ? OR LOWER(paymentMethod) LIKE ? OR LOWER(chequeNumber) LIKE ? OR LOWER(qrTransactionRef) LIKE ?)');
      whereArgs.addAll([q, q, q, q, q]);
    }

    return await db.query(
      tableSiOpenInvoicePayments,
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'createdAt DESC',
    );
  }

  Future<double> getUnsyncedCreditInvoicesSum(String customerCode) async {
    final db = await database;
    // 1. Sum CREDIT payments recorded for unsynced, non-reversed invoices
    final paymentResult = await db.rawQuery(
      '''
      SELECT SUM(P.amount) as total 
      FROM $tableSiPayments P
      INNER JOIN $tableSiInvoices I ON P.invoiceId = I.invoiceId
      WHERE I.customerCode = ? 
        AND I.isSynced = 0 
        AND (I.isReversed = 0 OR I.isReversed IS NULL)
        AND P.method = 'CREDIT'
      ''',
      [customerCode],
    );
    double totalCreditPayments = 0.0;
    if (paymentResult.isNotEmpty && paymentResult.first['total'] != null) {
      totalCreditPayments = (paymentResult.first['total'] as num).toDouble();
    }

    // 2. Defensively sum any unsynced invoices flagged as CREDIT where no payment rows exist
    final invoiceResult = await db.rawQuery(
      '''
      SELECT SUM(I.grandTotal) as total 
      FROM $tableSiInvoices I
      WHERE I.customerCode = ? 
        AND I.isSynced = 0 
        AND (I.isReversed = 0 OR I.isReversed IS NULL)
        AND (I.status = 'CREDIT' OR I.status = 'UNPAID')
        AND NOT EXISTS (
          SELECT 1 FROM $tableSiPayments P WHERE P.invoiceId = I.invoiceId
        )
      ''',
      [customerCode],
    );
    double totalUnpaidInvoices = 0.0;
    if (invoiceResult.isNotEmpty && invoiceResult.first['total'] != null) {
      totalUnpaidInvoices = (invoiceResult.first['total'] as num).toDouble();
    }

    return totalCreditPayments + totalUnpaidInvoices;
  }

  Future<void> saveX3HistoryDocuments(List<dynamic> documents) async {
    if (documents.isEmpty) return;
    final db = await database;

    const chunkSize = 250;
    for (int i = 0; i < documents.length; i += chunkSize) {
      final end = (i + chunkSize < documents.length) ? i + chunkSize : documents.length;
      final chunk = documents.sublist(i, end);

      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final doc in chunk) {
          if (doc is! Map) continue;
          final invNum = (doc['invoiceNumber'] ?? '').toString();
          if (invNum.isEmpty) continue;

          final custCode = (doc['customerCode'] ?? doc['billToCustomer'] ?? '').toString();
          final custName = (doc['customerName'] ?? '').toString();

          batch.insert(
            tableX3HistoryHeader,
            {
              'invoiceNumber': invNum,
              'company': doc['company']?.toString() ?? '',
              'salesSite': doc['salesSite']?.toString() ?? '',
              'invoiceTypeFlag': (doc['invoiceTypeFlag'] as num?)?.toInt() ?? 1,
              'billToCustomer': doc['billToCustomer']?.toString() ?? '',
              'customerCode': custCode.isNotEmpty ? custCode : (doc['billToCustomer']?.toString() ?? ''),
              'customerName': custName,
              'soNumber': doc['soNumber']?.toString() ?? '',
              'deliveryNumber': doc['deliveryNumber']?.toString() ?? '',
              'invoiceDate': doc['invoiceDate']?.toString() ?? '',
              'creationUser': doc['creationUser']?.toString() ?? '',
              'totalAmountNotTax': (doc['totalAmountNotTax'] as num?)?.toDouble() ?? 0.0,
              'totalAmountIncTax': (doc['totalAmountIncTax'] as num?)?.toDouble() ?? 0.0,
              'lastSyncAt': DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );

          final lines = doc['lines'];
          if (lines is List) {
            batch.delete(
              tableX3HistoryLines,
              where: 'invoiceNumber = ?',
              whereArgs: [invNum],
            );

            for (final line in lines) {
              if (line is! Map) continue;
              batch.insert(
                tableX3HistoryLines,
                {
                  'invoiceNumber': invNum,
                  'lineNumber': (line['lineNumber'] as num?)?.toInt() ?? 0,
                  'productCode': line['productCode']?.toString() ?? '',
                  'productDescription': line['productDescription']?.toString() ?? '',
                  'quantity': (line['quantity'] as num?)?.toDouble() ?? 0.0,
                  'salesUOM': line['salesUOM']?.toString() ?? '',
                  'grossPrice': (line['grossPrice'] as num?)?.toDouble() ?? 0.0,
                  'netPrice': (line['netPrice'] as num?)?.toDouble() ?? 0.0,
                  'lineAmountNotTax': (line['lineAmountNotTax'] as num?)?.toDouble() ?? 0.0,
                  'lineAmountIncTax': (line['lineAmountIncTax'] as num?)?.toDouble() ?? 0.0,
                  'discountValue1': (line['discountValue1'] as num?)?.toDouble() ?? 0.0,
                  'discountValue2': (line['discountValue2'] as num?)?.toDouble() ?? 0.0,
                  'lotNumber': line['lotNumber']?.toString().trim() ?? '',
                  'warehouse': line['warehouse']?.toString().trim() ?? '',
                },
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          }
        }
        await batch.commit(noResult: true);
      });

      // Yield event loop between chunks so UI renders and won't stutter
      if (end < documents.length) {
        await Future.delayed(Duration.zero);
      }
    }
  }

  Future<int> refreshX3HistoryForCustomer(String customerCode, List<dynamic> documents) async {
    final db = await database;
    final code = customerCode.trim();
    if (code.isEmpty) return 0;

    await db.transaction((txn) async {
      // 1. Find all invoice numbers currently stored for this customer
      final existingDocs = await txn.query(
        tableX3HistoryHeader,
        columns: ['invoiceNumber'],
        where: 'customerCode = ? OR billToCustomer = ?',
        whereArgs: [code, code],
      );

      final invNums = existingDocs
          .map((d) => d['invoiceNumber']?.toString() ?? '')
          .where((num) => num.isNotEmpty)
          .toList();

      // 2. Delete lines for these invoices
      for (final inv in invNums) {
        await txn.delete(
          tableX3HistoryLines,
          where: 'invoiceNumber = ?',
          whereArgs: [inv],
        );
      }

      // 3. Delete headers for this customer
      await txn.delete(
        tableX3HistoryHeader,
        where: 'customerCode = ? OR billToCustomer = ?',
        whereArgs: [code, code],
      );
    });

    // 4. Save new documents
    if (documents.isNotEmpty) {
      await saveX3HistoryDocuments(documents);
    }

    return documents.length;
  }

  Future<void> pruneX3HistoryOlderThan({int months = 6}) async {
    try {
      final db = await database;
      final cutoffDate = DateTime.now().subtract(Duration(days: months * 31)).toIso8601String();
      await db.transaction((txn) async {
        // Delete lines belonging to invoices before cutoff
        await txn.rawDelete('''
          DELETE FROM $tableX3HistoryLines 
          WHERE invoiceNumber IN (
            SELECT invoiceNumber FROM $tableX3HistoryHeader WHERE invoiceDate < ?
          )
        ''', [cutoffDate]);
        
        // Delete headers before cutoff
        await txn.delete(
          tableX3HistoryHeader,
          where: 'invoiceDate < ?',
          whereArgs: [cutoffDate],
        );
      });
      debugPrint('Pruned X3 historical invoices older than $months months (< $cutoffDate).');
    } catch (e) {
      debugPrint('pruneX3HistoryOlderThan error: $e');
    }
  }

  Future<List<Map<String, dynamic>>> getX3HistoryHeaders({
    required String customerCode,
    String? type,
    String? searchQuery,
    String? productSku,
    String? startDate,
    String? endDate,
  }) async {
    final db = await database;
    final cleanCust = customerCode.trim();
    final whereClauses = <String>['(customerCode = ? OR billToCustomer = ?)'];
    final whereArgs = <dynamic>[cleanCust, cleanCust];

    if (type != null && type.isNotEmpty && type != 'ALL') {
      if (type == 'INVOICE') {
        whereClauses.add('invoiceTypeFlag = 1');
      } else if (type == 'CREDIT_NOTE') {
        whereClauses.add('invoiceTypeFlag = 2');
      }
    }

    if (startDate != null && startDate.isNotEmpty) {
      final startDay = startDate.length >= 10 ? startDate.substring(0, 10) : startDate;
      whereClauses.add('substr(invoiceDate, 1, 10) >= ?');
      whereArgs.add(startDay);
    }

    if (endDate != null && endDate.isNotEmpty) {
      final endDay = endDate.length >= 10 ? endDate.substring(0, 10) : endDate;
      whereClauses.add('substr(invoiceDate, 1, 10) <= ?');
      whereArgs.add(endDay);
    }

    if (productSku != null && productSku.trim().isNotEmpty) {
      whereClauses.add('invoiceNumber IN (SELECT invoiceNumber FROM $tableX3HistoryLines WHERE productCode = ?)');
      whereArgs.add(productSku.trim());
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      whereClauses.add('(LOWER(invoiceNumber) LIKE ? OR invoiceNumber IN (SELECT invoiceNumber FROM $tableX3HistoryLines WHERE LOWER(productCode) LIKE ? OR LOWER(productDescription) LIKE ?))');
      whereArgs.addAll([q, q, q]);
    }

    return await db.query(
      tableX3HistoryHeader,
      where: whereClauses.join(' AND '),
      whereArgs: whereArgs,
      orderBy: 'invoiceDate DESC, invoiceNumber DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getX3HistoryLines(String invoiceNumber) async {
    final db = await database;
    return await db.query(
      tableX3HistoryLines,
      where: 'invoiceNumber = ?',
      whereArgs: [invoiceNumber],
      orderBy: 'lineNumber ASC',
    );
  }

  /// Returns distinct products present in the X3 history documents for [customerCode]
  Future<List<Map<String, String>>> getX3ProductsForCustomer(String customerCode) async {
    final cleanCust = customerCode.trim();
    if (cleanCust.isEmpty) return [];
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT DISTINCT l.productCode AS sku, l.productDescription AS name
      FROM $tableX3HistoryLines l
      JOIN $tableX3HistoryHeader h ON l.invoiceNumber = h.invoiceNumber
      WHERE (h.customerCode = ? OR h.billToCustomer = ?)
        AND l.productCode IS NOT NULL AND l.productCode != ''
      ORDER BY l.productDescription COLLATE NOCASE ASC
    ''', [cleanCust, cleanCust]);

    return maps.map((m) => {
      'sku': (m['sku'] ?? '').toString(),
      'name': ((m['name'] == null || m['name'].toString().trim().isEmpty) ? (m['sku'] ?? '') : m['name']).toString(),
    }).toList();
  }

  // --- DEVICE LOCATIONS (Offline Replication & Local Mapping) ---

  Future<void> _ensureDeviceLocationColumns(Database db) async {
    final columns = {
      'hardwareModel': 'TEXT',
      'hardwareIdentifier': 'TEXT',
      'hepProfileId': 'TEXT',
      'hepApiKey': 'TEXT',
      'ebsCounterNo': "TEXT DEFAULT '1'",
      'isLocked': 'INTEGER DEFAULT 1',
      'isLicensed': 'INTEGER DEFAULT 1',
      'isFiscalisationEnabled': 'INTEGER NOT NULL DEFAULT 1',
      'licenseStatus': "TEXT DEFAULT 'VALID'",
      'licenseUpdatedAt': 'TEXT',
      'licenseUpdatedBy': 'TEXT',
    };

    bool needsRecreate = false;
    for (final entry in columns.entries) {
      try {
        final info = await db.rawQuery('PRAGMA table_info($tableDeviceLocations)');
        final exists = info.any((row) => (row['name'] as String?)?.toLowerCase() == entry.key.toLowerCase());
        if (!exists) {
          await db.execute('ALTER TABLE $tableDeviceLocations ADD COLUMN ${entry.key} ${entry.value}');
        }
      } catch (e) {
        debugPrint('Failed to add column ${entry.key} to $tableDeviceLocations: $e');
        needsRecreate = true;
      }
    }

    if (needsRecreate) {
      try {
        debugPrint('Recreating $tableDeviceLocations due to schema alter failure...');
        await db.execute('DROP TABLE IF EXISTS $tableDeviceLocations');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS $tableDeviceLocations (
            deviceId TEXT PRIMARY KEY,
            deviceName TEXT NOT NULL,
            hardwareModel TEXT,
            hardwareIdentifier TEXT,
            siteCode TEXT NOT NULL,
            warehouseCode TEXT,
            locationCode TEXT NOT NULL,
            hepProfileId TEXT,
            hepApiKey TEXT,
            ebsCounterNo TEXT DEFAULT '1',
            isLocked INTEGER NOT NULL DEFAULT 1,
            isLicensed INTEGER NOT NULL DEFAULT 1,
            licenseStatus TEXT NOT NULL DEFAULT 'VALID',
            licenseUpdatedAt TEXT,
            licenseUpdatedBy TEXT,
            assignedUserId TEXT,
            assignedUserName TEXT,
            isActive INTEGER NOT NULL DEFAULT 1,
            updatedAt TEXT,
            updatedBy TEXT
          )
        ''');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_devloc_site ON $tableDeviceLocations(siteCode)');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_devloc_hwid ON $tableDeviceLocations(hardwareIdentifier)');
      } catch (e) {
        debugPrint('Recreate $tableDeviceLocations error: $e');
      }
    }
  }

  Future<int> insertOrUpdateDeviceLocation(Map<String, dynamic> row) async {
    final db = await database;
    final sanitized = Map<String, dynamic>.from(row);
    sanitized.remove('macAddress');
    sanitized.remove('permissions');
    if (sanitized.containsKey('isActive')) {
      sanitized['isActive'] = (sanitized['isActive'] == true || sanitized['isActive'] == 1) ? 1 : 0;
    }
    if (sanitized.containsKey('isLocked')) {
      sanitized['isLocked'] = (sanitized['isLocked'] == true || sanitized['isLocked'] == 1) ? 1 : 0;
    }
    if (sanitized.containsKey('isLicensed')) {
      sanitized['isLicensed'] = (sanitized['isLicensed'] == true || sanitized['isLicensed'] == 1) ? 1 : 0;
    }
    if (sanitized.containsKey('isFiscalisationEnabled')) {
      sanitized['isFiscalisationEnabled'] =
          (sanitized['isFiscalisationEnabled'] == true || sanitized['isFiscalisationEnabled'] == 1) ? 1 : 0;
    }

    try {
      return await db.insert(
        tableDeviceLocations,
        sanitized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      if (e.toString().contains('no column named') || e.toString().contains('has no column')) {
        await _ensureDeviceLocationColumns(db);
        return await db.insert(
          tableDeviceLocations,
          sanitized,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      rethrow;
    }
  }

  Future<void> saveDeviceLocationsBatch(List<Map<String, dynamic>> items) async {
    final db = await database;

    void populateBatch(Batch b) {
      for (final item in items) {
        final sanitized = Map<String, dynamic>.from(item);
        sanitized.remove('macAddress');
        sanitized.remove('permissions');
        if (sanitized.containsKey('isActive')) {
          sanitized['isActive'] = (sanitized['isActive'] == true || sanitized['isActive'] == 1) ? 1 : 0;
        }
        if (sanitized.containsKey('isLocked')) {
          sanitized['isLocked'] = (sanitized['isLocked'] == true || sanitized['isLocked'] == 1) ? 1 : 0;
        }
        if (sanitized.containsKey('isLicensed')) {
          sanitized['isLicensed'] = (sanitized['isLicensed'] == true || sanitized['isLicensed'] == 1) ? 1 : 0;
        }
        if (sanitized.containsKey('isFiscalisationEnabled')) {
          sanitized['isFiscalisationEnabled'] =
              (sanitized['isFiscalisationEnabled'] == true || sanitized['isFiscalisationEnabled'] == 1) ? 1 : 0;
        }
        b.insert(
          tableDeviceLocations,
          sanitized,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    try {
      final batch = db.batch();
      populateBatch(batch);
      await batch.commit(noResult: true);
    } catch (e) {
      if (e.toString().contains('no column named') || e.toString().contains('has no column')) {
        await _ensureDeviceLocationColumns(db);
        final retryBatch = db.batch();
        populateBatch(retryBatch);
        await retryBatch.commit(noResult: true);
      } else {
        rethrow;
      }
    }
  }

  Future<void> saveDevicePermissions(String deviceId, Map<String, bool> permissions) async {
    final cleanId = deviceId.trim();
    if (cleanId.isEmpty) return;
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS $tableDevicePermissions (
          deviceId TEXT NOT NULL,
          permissionKey TEXT NOT NULL,
          isEnabled INTEGER NOT NULL DEFAULT 0,
          updatedAt TEXT,
          PRIMARY KEY (deviceId, permissionKey)
        )
      ''');
      await txn.delete(tableDevicePermissions, where: 'deviceId = ?', whereArgs: [cleanId]);
      final batch = txn.batch();
      permissions.forEach((key, value) {
        batch.insert(
          tableDevicePermissions,
          {
            'deviceId': cleanId,
            'permissionKey': key.trim().toLowerCase(),
            'isEnabled': value ? 1 : 0,
            'updatedAt': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });
      await batch.commit(noResult: true);
    });
  }

  Future<Map<String, bool>> getDevicePermissions(String deviceId) async {
    final cleanId = deviceId.trim();
    if (cleanId.isEmpty) return {};
    try {
      final db = await database;
      final rows = await db.query(
        tableDevicePermissions,
        where: 'deviceId = ?',
        whereArgs: [cleanId],
      );
      return {
        for (final r in rows)
          (r['permissionKey'] ?? '').toString().toLowerCase(): (r['isEnabled'] ?? 0) == 1,
      };
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>?> getDeviceLocation(String deviceId) async {
    final db = await database;
    final results = await db.query(
      tableDeviceLocations,
      where: 'deviceId = ?',
      whereArgs: [deviceId],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  Future<Map<String, dynamic>?> getDeviceLocationByMac(String mac) async {
    return null;
  }

  Future<List<Map<String, dynamic>>> getDeviceLocationsBySite(String siteCode) async {
    final db = await database;
    if (siteCode.isEmpty || siteCode == 'ALL') {
      return await db.query(tableDeviceLocations, orderBy: 'deviceName ASC');
    }
    return await db.query(
      tableDeviceLocations,
      where: 'siteCode = ?',
      whereArgs: [siteCode],
      orderBy: 'deviceName ASC',
    );
  }

  Future<int> deleteDeviceLocation(String deviceId) async {
    final db = await database;
    return await db.delete(
      tableDeviceLocations,
      where: 'deviceId = ?',
      whereArgs: [deviceId],
    );
  }

  Future<void> purgeLegacyDeviceIds() async {
    final db = await database;
    try {
      await db.delete(
        tableDeviceLocations,
        where: 'length(deviceId) != 36 OR deviceId NOT LIKE "%-%-%-%-%"',
      );
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getLocations({String? siteCode}) async {
    final db = await database;
    final cleanSite = siteCode?.trim().toUpperCase();
    if (cleanSite != null && cleanSite.isNotEmpty && cleanSite != 'ALL') {
      return await db.query(
        tableLocations,
        where: 'UPPER(TRIM($colLocSite)) = ?',
        whereArgs: [cleanSite],
        orderBy: '$colLocCode ASC',
      );
    }
    return await db.query(tableLocations, orderBy: '$colLocCode ASC');
  }

  Future<List<Map<String, dynamic>>> getLorryLocations({required String siteCode}) async {
    final db = await database;
    final cleanSite = siteCode.trim().toUpperCase();
    return await db.query(
      tableLocations,
      where:
          "UPPER(TRIM($colLocSite)) = ? AND UPPER($colLocCode) NOT LIKE '%DAM%' AND UPPER($colLocCode) NOT LIKE '%SCRAP%' AND UPPER($colLocCode) NOT LIKE '%RETURN%' AND UPPER($colLocCode) NOT LIKE '%REJ%' AND UPPER($colLocCode) NOT LIKE '%QUAR%' AND UPPER($colLocCode) NOT LIKE '%WASTE%'",
      whereArgs: [cleanSite],
      orderBy: '$colLocCode ASC',
    );
  }

  Future<void> saveLocations(
    List<dynamic> locations, {
    String? siteCode,
    bool replaceSite = false,
  }) async {
    final db = await database;
    final cleanFallbackSite = siteCode?.trim().toUpperCase();
    await db.transaction((txn) async {
      if (replaceSite &&
          cleanFallbackSite != null &&
          cleanFallbackSite.isNotEmpty &&
          cleanFallbackSite != 'ALL') {
        await txn.delete(
          tableLocations,
          where: 'UPPER(TRIM($colLocSite)) = ?',
          whereArgs: [cleanFallbackSite],
        );
      }
      final batch = txn.batch();
      for (final loc in locations) {
        if (loc is Map) {
          final locCode = (loc['location'] ?? loc['code'] ?? '').toString().trim();
          if (locCode.isEmpty) continue;
          final rawSite = loc['site']?.toString().trim();
          final resolvedSite = (rawSite != null && rawSite.isNotEmpty)
              ? rawSite.toUpperCase()
              : ((cleanFallbackSite != null && cleanFallbackSite.isNotEmpty)
                  ? cleanFallbackSite
                  : 'POD');
          batch.insert(
            tableLocations,
            {
              colLocCode: locCode,
              colLocWrh: loc['warehouse']?.toString(),
              colLocWrhName: loc['warehouseName']?.toString(),
              colLocType: loc['locationType']?.toString() ?? 'LORRY',
              colLocTypeName: loc['locationTypeName']?.toString() ?? loc['plateNumber']?.toString(),
              colLocSite: resolvedSite,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> clearSalesInvoiceItemStockDetails() async {
    final db = await database;
    await db.delete(tableSalesInvoiceItemStockDetails);
  }

  Future<int> getSalesInvoiceItemStockCount({
    String? siteCode,
    String? lorryCode,
    String? warehouseCode,
  }) async {
    final db = await database;
    final conditions = <String>[];
    final args = <dynamic>[];

    final cleanSite = (siteCode ?? '').trim().toUpperCase();
    if (cleanSite.isNotEmpty && cleanSite != 'ALL') {
      conditions.add("(siteCode = ? OR siteCode = '')");
      args.add(cleanSite);
    }

    final cleanLorry = (lorryCode ?? '').trim().toUpperCase();
    final cleanWrh = (warehouseCode ?? '').trim().toUpperCase();
    if (cleanLorry.isNotEmpty || cleanWrh.isNotEmpty) {
      final locA = cleanLorry.isNotEmpty ? cleanLorry : cleanWrh;
      final locB = cleanWrh.isNotEmpty ? cleanWrh : locA;
      if (locA == locB) {
        conditions.add('(location = ? OR warehouse = ?)');
        args.addAll([locA, locA]);
      } else {
        conditions.add('(location IN (?, ?) OR warehouse IN (?, ?))');
        args.addAll([locA, locB, locA, locB]);
      }
    }

    final whereClause = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM $tableSalesInvoiceItemStockDetails $whereClause',
      args,
    );
    if (result.isNotEmpty && result.first['cnt'] != null) {
      return (result.first['cnt'] as num).toInt();
    }
    return 0;
  }

  // --- Credit Note Reasons (Sage X3 Miscellaneous Table 8) ---

  Future<void> refreshCreditNoteReasons(List<dynamic> rawReasons) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(tableSiCreditNoteReasons);
      final batch = txn.batch();
      for (final item in rawReasons) {
        if (item is Map) {
          final code = (item['code'] ?? item['Code'] ?? '').toString().trim();
          final desc = (item['description'] ?? item['Description'] ?? code).toString().trim();
          if (code.isNotEmpty) {
            batch.insert(
              tableSiCreditNoteReasons,
              {'code': code, 'description': desc},
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, String>>> getCreditNoteReasons() async {
    final db = await database;
    try {
      final results = await db.query(tableSiCreditNoteReasons, orderBy: 'description ASC');
      if (results.isNotEmpty) {
        return results.map((r) => {
          'code': r['code'].toString(),
          'description': r['description'].toString(),
        }).toList();
      }
    } catch (_) {}

    return defaultCreditNoteReasons.map((m) => {
      'code': m['code']!,
      'description': m['description']!,
    }).toList();
  }

  // --- Banks (Sage X3 BANK Table) ---

  Future<void> upsertBanks(List<Map<String, dynamic>> banks) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final b in banks) {
        final bankCode = (b['bankCode'] ?? b['code'] ?? '').toString().trim();
        final bankName = (b['bankName'] ?? b['name'] ?? b['description'] ?? bankCode).toString().trim();
        final company = (b['company'] ?? '').toString().trim();
        final currency = (b['currency'] ?? 'MUR').toString().trim();
        final siteCode = (b['siteCode'] ?? '').toString().trim();

        if (bankCode.isNotEmpty) {
          batch.insert(
            tableSiBanks,
            {
              'bankCode': bankCode,
              'bankName': bankName,
              'company': company,
              'currency': currency,
              'siteCode': siteCode,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, dynamic>>> getBanks({String? siteCode}) async {
    final db = await database;
    try {
      if (siteCode != null && siteCode.isNotEmpty && siteCode != 'ALL') {
        // First attempt: match directly by siteCode
        final directResults = await db.query(
          tableSiBanks,
          where: 'siteCode = ?',
          whereArgs: [siteCode],
          orderBy: 'bankCode ASC',
        );
        if (directResults.isNotEmpty) return directResults;

        // Second attempt: match by associated company (IPL -> IPLTD, all other poultry -> INL)
        final targetCompany = (siteCode == 'IPL') ? 'IPLTD' : 'INL';
        final results = await db.query(
          tableSiBanks,
          where: 'siteCode = ? OR company = ? OR siteCode IS NULL OR siteCode = ""',
          whereArgs: [siteCode, targetCompany],
          orderBy: 'bankCode ASC',
        );
        if (results.isNotEmpty) return results;
      }
      final allResults = await db.query(tableSiBanks, orderBy: 'bankCode ASC');
      if (allResults.isNotEmpty) return allResults;
    } catch (_) {}

    return defaultBanks;
  }

  Future<Map<String, String>> getDefaultBank(String? siteCode) async {
    final banks = await getBanks(siteCode: siteCode);
    if (banks.isNotEmpty) {
      final mcb = banks.firstWhere(
        (b) => (b['bankCode'] as String? ?? '').toUpperCase().startsWith('MCB'),
        orElse: () => banks.first,
      );
      return {
        'bankCode': mcb['bankCode']?.toString() ?? '',
        'bankName': mcb['bankName']?.toString() ?? '',
        'company': mcb['company']?.toString() ?? '',
        'currency': mcb['currency']?.toString() ?? 'MUR',
      };
    }
    final fallback = (siteCode == 'IPL') ? defaultBanks[4] : defaultBanks[0];
    return {
      'bankCode': fallback['bankCode']?.toString() ?? '',
      'bankName': fallback['bankName']?.toString() ?? '',
      'company': fallback['company']?.toString() ?? '',
      'currency': fallback['currency']?.toString() ?? 'MUR',
    };
  }

  Future<String> getDefaultBankCode(String? siteCode) async {
    final bank = await getDefaultBank(siteCode);
    return bank['bankCode'] ?? '';
  }

  // --- Facilities & Financial Sites ---

  Future<String> getFinancialSiteForSalesSite(String? salesSite) async {
    final cleanSite = (salesSite ?? '').trim().toUpperCase();
    if (cleanSite.isEmpty || cleanSite == 'ALL') return 'POD';

    try {
      final db = await database;
      final rows = await db.query(
        tableFacilities,
        columns: ['financialSiteCode'],
        where: 'salesSiteCode = ?',
        whereArgs: [cleanSite],
        limit: 1,
      );
      if (rows.isNotEmpty && rows.first['financialSiteCode'] != null) {
        final fin = rows.first['financialSiteCode'].toString().trim().toUpperCase();
        if (fin.isNotEmpty) return fin;
      }
    } catch (e) {
      debugPrint('getFinancialSiteForSalesSite error: $e');
    }
    // Static fallback baseline for known Innodis operational distribution sites
    if (cleanSite == 'SCG') return 'CGD';
    // Note: SCP is explicitly excluded from mapping to POD
    if (cleanSite == 'SDA') return 'DPD';
    if (cleanSite == 'SFF') return 'FFD';

    return cleanSite;
  }

  Future<SiteContext> getSiteContext([String? overrideSite]) async {
    String? site = overrideSite;
    if (site == null || site.isEmpty) {
      site = await SecureStorageService().getSiteCode();
    }
    final cleanSite = (site ?? '').trim().toUpperCase();
    final isAll = cleanSite.isEmpty || cleanSite == 'ALL';
    final finSite = await getFinancialSiteForSalesSite(cleanSite);

    return SiteContext(
      rawSiteCode: cleanSite.isEmpty ? 'ALL' : cleanSite,
      shippingSiteCode: isAll ? '' : cleanSite,
      financialSiteCode: isAll ? '' : finSite,
      isMultiSiteAdmin: isAll,
    );
  }

  Future<List<Map<String, dynamic>>> getFacilities() async {
    final db = await database;
    try {
      final rows = await db.query(tableFacilities, orderBy: 'salesSiteCode ASC');
      if (rows.isNotEmpty) return rows;
    } catch (_) {}
    return defaultFacilities;
  }

  Future<void> refreshFacilities(List<dynamic> rawFacilities) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final item in rawFacilities) {
        if (item is Map) {
          final salesCode = (item['salesSiteCode'] ?? item['SalesSiteCode'] ?? item['code'] ?? '').toString().trim().toUpperCase();
          final salesName = (item['salesSiteName'] ?? item['SalesSiteName'] ?? item['name'] ?? salesCode).toString().trim();
          final finCode = (item['financialSiteCode'] ?? item['FinancialSiteCode'] ?? salesCode).toString().trim().toUpperCase();
          final finName = (item['financialSiteName'] ?? item['FinancialSiteName'] ?? salesName).toString().trim();
          final company = (item['legalCompany'] ?? item['LegalCompany'] ?? 'INL').toString().trim().toUpperCase();
          final flag = int.tryParse((item['salesFlag'] ?? item['SalesFlag'] ?? 1).toString()) ?? 1;

          if (salesCode.isNotEmpty) {
            batch.insert(
              tableFacilities,
              {
                'salesSiteCode': salesCode,
                'salesSiteName': salesName,
                'salesFlag': flag,
                'financialSiteCode': finCode,
                'financialSiteName': finName,
                'legalCompany': company,
                'updatedAt': DateTime.now().toIso8601String(),
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }
      await batch.commit(noResult: true);
    });
  }

  static final RegExp _validFinSiteRegex = RegExp(r'^[A-Z]{2,4}$');
  static final RegExp _validHipoYearMonthRegex = RegExp(r'^(0[1-9]|1[0-2])(2[5-9]|[3-9]\d)$');
  static const Set<String> _validDocTypes = {'INV', 'CRN', 'RTN'};

  Future<void> syncDocumentSequencesHighWaterMark(List<dynamic> rawSequences) async {
    // 1. Validate & deduplicate incoming sequences in memory (rejects legacy timestamped IDs)
    final Map<String, ({String docType, String financialSite, String lorryCode, String yearMonth, int seq})> deduped = {};
    int skippedLegacy = 0;

    for (final item in rawSequences) {
      if (item is! Map) continue;
      final docType = (item['docType'] ?? item['DocType'] ?? '').toString().trim().toUpperCase();
      final financialSite = (item['financialSite'] ?? item['FinancialSite'] ?? '').toString().trim().toUpperCase();
      final rawLorry = (item['lorryCode'] ?? item['LorryCode'] ?? '00').toString().trim().toUpperCase();
      final yearMonth = (item['yearMonth'] ?? item['YearMonth'] ?? '').toString().trim();
      final serverSeq = int.tryParse((item['lastSequence'] ?? item['LastSequence'] ?? 0).toString()) ?? 0;

      if (!_validDocTypes.contains(docType) ||
          !_validFinSiteRegex.hasMatch(financialSite) ||
          !_validHipoYearMonthRegex.hasMatch(yearMonth) ||
          serverSeq <= 0) {
        skippedLegacy++;
        continue;
      }

      // Format lorryCode consistently to match DocumentSequenceService
      String cleanLorry = rawLorry.replaceAll(RegExp(r'[^0-9]'), '');
      if (cleanLorry.isEmpty) {
        cleanLorry = '00';
      } else if (cleanLorry.length == 1) {
        cleanLorry = cleanLorry.padLeft(2, '0');
      } else if (cleanLorry.length > 4) {
        cleanLorry = cleanLorry.substring(cleanLorry.length - 4);
      }

      final key = '$docType|$financialSite|$cleanLorry|$yearMonth';
      final prev = deduped[key];
      if (prev == null || serverSeq > prev.seq) {
        deduped[key] = (
          docType: docType,
          financialSite: financialSite,
          lorryCode: cleanLorry,
          yearMonth: yearMonth,
          seq: serverSeq,
        );
      }
    }

    final db = await database;
    int initializedCount = 0;
    int advancedCount = 0;
    int purgedLegacyCount = 0;

    await db.transaction((txn) async {
      // 2. Load existing rows ONCE (replaces thousands of per-row SELECTs that locked SQLite)
      final existingRows = await txn.query(
        tableDocumentSequences,
        columns: ['docType', 'financialSite', 'lorryCode', 'yearMonth', 'lastSequence'],
      );

      final Map<String, int> existingMap = {};
      final batch = txn.batch();

      for (final row in existingRows) {
        final dType = (row['docType'] ?? '').toString().trim().toUpperCase();
        final fSite = (row['financialSite'] ?? '').toString().trim().toUpperCase();
        final lorry = (row['lorryCode'] ?? '').toString().trim();
        final ym = (row['yearMonth'] ?? '').toString().trim();
        final seq = (row['lastSequence'] as num?)?.toInt() ?? 0;

        // Clean up any previously inserted bogus legacy rows (e.g. financialSite='0SJ200825' or yearMonth='1425')
        if (!_validDocTypes.contains(dType) ||
            !_validFinSiteRegex.hasMatch(fSite) ||
            !_validHipoYearMonthRegex.hasMatch(ym)) {
          batch.delete(
            tableDocumentSequences,
            where: 'docType = ? AND financialSite = ? AND lorryCode = ? AND yearMonth = ?',
            whereArgs: [row['docType'], row['financialSite'], row['lorryCode'], row['yearMonth']],
          );
          purgedLegacyCount++;
          continue;
        }

        existingMap['$dType|$fSite|$lorry|$ym'] = seq;
      }

      final nowIso = DateTime.now().toIso8601String();

      // 3. Queue all inserts/updates into a single batched commit (< 50ms total)
      for (final entry in deduped.entries) {
        final item = entry.value;
        final localSeq = existingMap[entry.key];

        if (localSeq == null) {
          batch.insert(
            tableDocumentSequences,
            {
              'docType': item.docType,
              'financialSite': item.financialSite,
              'lorryCode': item.lorryCode,
              'deviceTag': '0',
              'yearMonth': item.yearMonth,
              'lastSequence': item.seq,
              'updatedAt': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          initializedCount++;
        } else if (item.seq > localSeq) {
          batch.update(
            tableDocumentSequences,
            {
              'lastSequence': item.seq,
              'updatedAt': nowIso,
            },
            where: 'docType = ? AND financialSite = ? AND lorryCode = ? AND yearMonth = ?',
            whereArgs: [item.docType, item.financialSite, item.lorryCode, item.yearMonth],
          );
          advancedCount++;
        }
      }

      if (initializedCount > 0 || advancedCount > 0 || purgedLegacyCount > 0) {
        await batch.commit(noResult: true);
      }
    });

    debugPrint(
      'LocalDatabaseHelper: Document sequences synced in batch — '
      'initialized=$initializedCount, advanced=$advancedCount, '
      'skippedLegacy=$skippedLegacy, purgedLegacy=$purgedLegacyCount.',
    );
  }

  /// Computes the signed physical cash in hand for [date] across spot cash invoices,
  /// open invoice cash collections, and cash refunds (may be negative if refunds exceed cash received).
  static Future<double> computePhysicalCashInHandForDate(
    DatabaseExecutor db,
    DateTime date,
  ) async {
    final yyyy = date.year.toString().padLeft(4, '0');
    final mm = date.month.toString().padLeft(2, '0');
    final dd = date.day.toString().padLeft(2, '0');
    final startDate = '$yyyy-$mm-${dd}T00:00:00';
    final endDate = '$yyyy-$mm-${dd}T23:59:59';

    double invoiceCash = 0.0;
    try {
      final rows = await db.rawQuery('''
        SELECT COALESCE(SUM(P.amount), 0) AS totalCash
        FROM $tableSiPayments P
        INNER JOIN $tableSiInvoices I ON P.invoiceId = I.invoiceId
        WHERE UPPER(P.method) = 'CASH'
          AND I.transactionType = 'INVOICE'
          AND COALESCE(P.createdAt, I.createdAt) >= ?
          AND COALESCE(P.createdAt, I.createdAt) <= ?
      ''', [startDate, endDate]);
      invoiceCash = (rows.first['totalCash'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    double collectionCash = 0.0;
    try {
      final rows = await db.rawQuery('''
        SELECT COALESCE(SUM(amount), 0) AS totalCash
        FROM $tableSiOpenInvoicePayments
        WHERE UPPER(paymentMethod) = 'CASH'
          AND createdAt >= ? AND createdAt <= ?
      ''', [startDate, endDate]);
      collectionCash = (rows.first['totalCash'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    double refundedCash = 0.0;
    try {
      final rows = await db.rawQuery('''
        SELECT COALESCE(SUM(R.amount), 0) AS totalCashRefund
        FROM $tableSiCreditNoteRefunds R
        LEFT JOIN $tableSiCreditNotes CN ON R.creditNoteId = CN.creditNoteId
        WHERE UPPER(R.method) = 'CASH'
          AND COALESCE(R.createdAt, CN.createdAt) >= ?
          AND COALESCE(R.createdAt, CN.createdAt) <= ?
      ''', [startDate, endDate]);
      refundedCash = (rows.first['totalCashRefund'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    return invoiceCash + collectionCash - refundedCash;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // UNIVERSAL DOCUMENT PRINT COUNTER (FOR DUPLICATE STAMP ON 2ND+ PRINTOUT)
  // ═══════════════════════════════════════════════════════════════════════════

  Future<void> _ensureDocumentPrintLogTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableDocumentPrintLog (
        documentKey TEXT PRIMARY KEY,
        documentType TEXT NOT NULL DEFAULT 'DOCUMENT',
        printCount INTEGER NOT NULL DEFAULT 0,
        firstPrintedAt TEXT,
        lastPrintedAt TEXT,
        lastPrintedBy TEXT
      )
    ''');
  }

  /// Returns how many times [documentKey] has been successfully printed on this device.
  Future<int> getDocumentPrintCount(String documentKey) async {
    final cleanKey = documentKey.trim().toUpperCase();
    if (cleanKey.isEmpty) return 0;
    try {
      final db = await database;
      await _ensureDocumentPrintLogTable(db);
      final rows = await db.query(
        tableDocumentPrintLog,
        columns: ['printCount'],
        where: 'documentKey = ?',
        whereArgs: [cleanKey],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      return (rows.first['printCount'] as num?)?.toInt() ?? 0;
    } catch (e) {
      debugPrint('LocalDatabaseHelper.getDocumentPrintCount warning: $e');
      return 0;
    }
  }

  /// Atomically records a successful print for [documentKey] and returns the new total printCount.
  Future<int> recordDocumentPrint({
    required String documentKey,
    String documentType = 'DOCUMENT',
    String? printedBy,
  }) async {
    final cleanKey = documentKey.trim().toUpperCase();
    if (cleanKey.isEmpty) return 0;
    try {
      final db = await database;
      await _ensureDocumentPrintLogTable(db);
      final nowIso = DateTime.now().toIso8601String();
      return await db.transaction<int>((txn) async {
        final rows = await txn.query(
          tableDocumentPrintLog,
          columns: ['printCount'],
          where: 'documentKey = ?',
          whereArgs: [cleanKey],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert(tableDocumentPrintLog, {
            'documentKey': cleanKey,
            'documentType': documentType,
            'printCount': 1,
            'firstPrintedAt': nowIso,
            'lastPrintedAt': nowIso,
            'lastPrintedBy': printedBy ?? '',
          });
          return 1;
        }
        final nextCount = ((rows.first['printCount'] as num?)?.toInt() ?? 0) + 1;
        await txn.update(
          tableDocumentPrintLog,
          {
            'printCount': nextCount,
            'lastPrintedAt': nowIso,
            'lastPrintedBy': printedBy ?? '',
          },
          where: 'documentKey = ?',
          whereArgs: [cleanKey],
        );
        return nextCount;
      });
    } catch (e) {
      debugPrint('LocalDatabaseHelper.recordDocumentPrint warning: $e');
      return 1;
    }
  }

  /// Advances local printCount to at least [minPrintCount] (used to stay in sync with backend EOD print lock).
  Future<void> syncDocumentPrintCount({
    required String documentKey,
    String documentType = 'EOD',
    required int minPrintCount,
    String? printedBy,
  }) async {
    final cleanKey = documentKey.trim().toUpperCase();
    if (cleanKey.isEmpty || minPrintCount <= 0) return;
    try {
      final db = await database;
      await _ensureDocumentPrintLogTable(db);
      final nowIso = DateTime.now().toIso8601String();
      final rows = await db.query(
        tableDocumentPrintLog,
        columns: ['printCount'],
        where: 'documentKey = ?',
        whereArgs: [cleanKey],
        limit: 1,
      );
      if (rows.isEmpty) {
        await db.insert(tableDocumentPrintLog, {
          'documentKey': cleanKey,
          'documentType': documentType,
          'printCount': minPrintCount,
          'firstPrintedAt': nowIso,
          'lastPrintedAt': nowIso,
          'lastPrintedBy': printedBy ?? '',
        });
      } else {
        final current = (rows.first['printCount'] as num?)?.toInt() ?? 0;
        if (minPrintCount > current) {
          await db.update(
            tableDocumentPrintLog,
            {
              'printCount': minPrintCount,
              'lastPrintedAt': nowIso,
              'lastPrintedBy': printedBy ?? '',
            },
            where: 'documentKey = ?',
            whereArgs: [cleanKey],
          );
        }
      }
    } catch (e) {
      debugPrint('LocalDatabaseHelper.syncDocumentPrintCount warning: $e');
    }
  }
}


