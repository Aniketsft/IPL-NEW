import 'package:dio/dio.dart';
import 'package:enterprise_auth_mobile/core/error/api_error_handler.dart';
import 'dart:convert';
import 'package:enterprise_auth_mobile/core/network_service.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import '../../domain/entities/sales_order.dart';
import '../../domain/entities/sales_order_detail.dart';
import '../../domain/entities/site.dart';
import '../../domain/repositories/ilogistics_repository.dart';
import '../models/sales_order_dto.dart';
import '../models/sales_order_detail_dto.dart';
import '../models/location_lookup_dto.dart';
import '../models/lookup_dto.dart';
import '../models/lot_dto.dart';
import '../models/product_master_dto.dart';
import '../models/lorry_dto.dart';
import '../../domain/entities/sync_progress.dart';
import '../../domain/entities/customer.dart';
import '../../domain/entities/sales_rep.dart';
import '../../domain/entities/location_lookup.dart';
import '../local/local_database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:enterprise_auth_mobile/core/secure_storage_service.dart';
import 'package:enterprise_auth_mobile/core/utils/barcode_scanner/offline_barcode_processor.dart';
import 'package:enterprise_auth_mobile/features/settings/data/models/app_settings.dart';
import 'package:enterprise_auth_mobile/features/settings/data/models/company.dart';
import 'package:enterprise_auth_mobile/features/settings/data/models/site.dart'
    as settings_site;
import 'package:enterprise_auth_mobile/core/services/device_info_service.dart';

class DeliveryRepository implements ILogisticsRepository {
  final NetworkService _networkService;
  final SecureStorageService _storageService;
  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  DeliveryRepository({
    required NetworkService networkService,
    required SecureStorageService storageService,
  }) : _networkService = networkService,
       _storageService = storageService;

  Dio get _dio => _networkService.dio;

  @override
  Future<List<SalesOrderDetail>> getSalesOrderDetails(String soNumber) async {
    try {
      final maps = await LocalDatabaseHelper.instance.getReconciledDetails(
        soNumber,
      );

      return maps.map((map) {
        return SalesOrderDetail(
          soNumber: map[LocalDatabaseHelper.colDetSoNum] as String,
          itemCode: map[LocalDatabaseHelper.colDetItemCode] as String,
          description: map[LocalDatabaseHelper.colDetDescription] as String,
          barcodeType: map[LocalDatabaseHelper.colDetBarcodeType] as String,
          quantity: (map[LocalDatabaseHelper.colDetQuantity] as num).toDouble(),
          remaining: (map['reconciledRemaining'] as num).toDouble(),
          scannedQuantity: (map['reconciledProduced'] as num).toDouble(),
          manufacturedQuantity:
              (map['reconciledManufactured'] as num?)?.toDouble() ??
              (map['reconciledProduced'] as num).toDouble(),
          eaScannedQuantity:
              (map['reconciledEaQuantity'] as num?)?.toDouble() ?? 0.0,
          isPrepared: map[LocalDatabaseHelper.colDetIsPrepared] == 1,
          isValidated: map[LocalDatabaseHelper.colDetIsValidated] == 1,
          unit:
              map['masterUnit'] as String? ??
              map[LocalDatabaseHelper.colDetUnit] as String? ??
              'KG',
          headerIsClosed: map['headerStatus'] == 2,
          headerIsPreparedForShipment: map['headerIsPreparedForShipment'] == 1,
          isFpp: map[LocalDatabaseHelper.colDetIsFpp] == 1,
          customerName: map['customerName'] as String?,
          customerCode: map['customerCode'] as String?,
          lot: (map['latestLot'] as String?)?.isNotEmpty == true
              ? map['latestLot'] as String?
              : map[LocalDatabaseHelper.colDetLot] as String?,
          salesMan1: (map['salesmanName'] as String?)?.isNotEmpty == true
              ? map['salesmanName'] as String?
              : map['rep0'] as String?,
          salesMan2: map['rep1'] as String?,
        );
      }).toList();
    } catch (e) {
      throw 'Failed to fetch reconciled sales order details: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<SalesOrderDetail>> getProductionTracking({
    String? siteCode,
    String? customerCode,
    String? salesRepCode,
    DateTime? date,
  }) async {
    try {
      final db = await LocalDatabaseHelper.instance.database;

      List<String> filters = [
        'ord.${LocalDatabaseHelper.colOrderNum} NOT LIKE "BLK-%"',
        'ord.${LocalDatabaseHelper.colOrderNum} NOT LIKE "CUTS-%"',
        'ord.${LocalDatabaseHelper.colOrderNum} NOT LIKE "FPP-%"',
      ];
      if (siteCode != null && siteCode.isNotEmpty) {
        filters.add('ord.${LocalDatabaseHelper.colSite} = "$siteCode"');
      }
      if (customerCode != null && customerCode.isNotEmpty) {
        filters.add(
          'ord.${LocalDatabaseHelper.colCustomerCode} = "$customerCode"',
        );
      }
      if (salesRepCode != null && salesRepCode.isNotEmpty) {
        filters.add(
          '(ord.${LocalDatabaseHelper.colRep0} = "$salesRepCode" OR ord.${LocalDatabaseHelper.colRep1} = "$salesRepCode")',
        );
      }
      if (date != null) {
        final dateStr = DateFormat('yyyy-MM-dd').format(date);
        filters.add(
          'ord.${LocalDatabaseHelper.colDeliveryDate} LIKE "$dateStr%"',
        );
      }

      String filterClause = filters.isNotEmpty
          ? 'WHERE ${filters.join(' AND ')}'
          : '';

      final query =
          '''
        SELECT 
          det.*,
          COALESCE(det.${LocalDatabaseHelper.colDetCustomerName}, ord.${LocalDatabaseHelper.colCustomerName}) as customerName,
          COALESCE(det.${LocalDatabaseHelper.colDetCustomerCode}, ord.${LocalDatabaseHelper.colCustomerCode}) as customerCode,
          (COALESCE(det.${LocalDatabaseHelper.colDetScanned}, 0) + COALESCE(scn.totalScannedQty, 0)) as reconciledProduced,
          (COALESCE(det.${LocalDatabaseHelper.colDetScanned}, 0) + COALESCE(scn.totalManufacturedQty, 0)) as reconciledManufactured,
          (COALESCE(det.${LocalDatabaseHelper.colDetEaScanned}, 0) + COALESCE(scn.totalEaQty, 0)) as reconciledEaQuantity,
          (COALESCE(det.${LocalDatabaseHelper.colDetQuantity}, 0) - (COALESCE(det.${LocalDatabaseHelper.colDetScanned}, 0) + COALESCE(scn.totalManufacturedQty, 0))) as reconciledRemaining,
          ord.${LocalDatabaseHelper.colRep1} as rep1,
          ord.${LocalDatabaseHelper.colRep0} as rep0,
          ord.${LocalDatabaseHelper.colSalesman} as salesmanName
        FROM ${LocalDatabaseHelper.tableDetails} det
        INNER JOIN ${LocalDatabaseHelper.tableOrders} ord ON det.${LocalDatabaseHelper.colDetSoNum} = ord.${LocalDatabaseHelper.colOrderNum}
        LEFT JOIN (
          SELECT 
            ${LocalDatabaseHelper.columnSoNumber}, 
            ${LocalDatabaseHelper.columnProductCode}, 
            SUM(${LocalDatabaseHelper.columnQuantity}) as totalScannedQty,
            SUM(${LocalDatabaseHelper.columnManufacturedQuantity}) as totalManufacturedQty,
            SUM(${LocalDatabaseHelper.columnEaQuantity}) as totalEaQty
          FROM ${LocalDatabaseHelper.tableScans}
          WHERE ${LocalDatabaseHelper.columnIsReflected} = 0
          GROUP BY ${LocalDatabaseHelper.columnSoNumber}, ${LocalDatabaseHelper.columnProductCode}
        ) scn ON det.${LocalDatabaseHelper.colDetSoNum} = scn.${LocalDatabaseHelper.columnSoNumber} 
          AND det.${LocalDatabaseHelper.colDetItemCode} = scn.${LocalDatabaseHelper.columnProductCode}
        $filterClause
      ''';

      final maps = await db.rawQuery(query);

      return maps.map((map) {
        return SalesOrderDetail(
          soNumber: map[LocalDatabaseHelper.colDetSoNum] as String,
          itemCode: map[LocalDatabaseHelper.colDetItemCode] as String,
          description: map[LocalDatabaseHelper.colDetDescription] as String,
          barcodeType: map[LocalDatabaseHelper.colDetBarcodeType] as String,
          quantity: (map[LocalDatabaseHelper.colDetQuantity] as num).toDouble(),
          remaining: (map['reconciledRemaining'] as num).toDouble(),
          scannedQuantity: (map['reconciledProduced'] as num).toDouble(),
          manufacturedQuantity: (map['reconciledManufactured'] as num)
              .toDouble(),
          eaScannedQuantity:
              (map['reconciledEaQuantity'] as num?)?.toDouble() ?? 0.0,
          isPrepared: map[LocalDatabaseHelper.colDetIsPrepared] == 1,
          isValidated: map[LocalDatabaseHelper.colDetIsValidated] == 1,
          unit: map[LocalDatabaseHelper.colDetUnit] as String? ?? 'KG',
          customerName: map['customerName'] as String?,
          customerCode: map['customerCode'] as String?,
          salesMan1: (map['salesmanName'] as String?)?.isNotEmpty == true
              ? map['salesmanName'] as String?
              : map['rep0'] as String?,
          salesMan2: map['rep1'] as String?,
        );
      }).toList();
    } catch (e) {
      throw 'Failed to fetch production tracking: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<SalesOrder>> fetchSalesOrders({
    DateTime? date,
    String? siteCode,
  }) async {
    try {
      final queryParams = <String, dynamic>{};
      if (date != null) {
        queryParams['deliveryDate'] = DateFormat('yyyy-MM-dd').format(date);
      }
      if (siteCode != null && siteCode.isNotEmpty) {
        queryParams['site'] = siteCode;
      }

      final response = await _dio.get(
        'Logistics/consolidated-orders',
        queryParameters: queryParams,
      );
      final data = response.data as List;
      return data.map((json) {
        final dto = SalesOrderDto.fromJson(json);
        return SalesOrder(
          id: dto.soNumber,
          orderNumber: dto.soNumber,
          customerCode: dto.customerCode,
          customerName: dto.customerName,
          deliveryDate: dto.deliveryDate,
          date: DateTime.tryParse(dto.deliveryDate) ?? DateTime.now(),
          purchaseOrderNumber: dto.poNo,
          salesManCode1: dto.rep0 ?? '',
          salesManCode2: (dto.salesman != null && dto.salesman!.isNotEmpty)
              ? ''
              : (dto.rep1 ?? ''),
          salesmanName: dto.salesman,
          deliveryNo: null, // Placeholder for delivery specific logic
          deliveryFrom: null,
          deliveryLorry: null,
          deliverySalesman: null,
          soLorry: null,
          originalSoLorry: null,
          site: dto.site,
          isPreparedForShipment: dto.isPreparedForShipment,
          isProcessed: dto.isProcessed,
        );
      }).toList();
    } catch (e) {
      throw 'Failed to fetch sales orders: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  /// Fetches order-header level data for ViewSalesOrderScreen.
  /// Calls GET /api/Logistics/sales-order-headers with optional filters.
  @override
  Future<List<SalesOrder>> fetchSalesOrderHeaders({
    String status = 'all',
    DateTime? date,
    String? siteCode,
    String? customerCode,
    String? locationCode,
    String? rep0,
    String? rep1,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      String whereClause = '1=1';
      List<dynamic> whereArgs = [];

      if (siteCode != null && siteCode.isNotEmpty) {
        whereClause += ' AND ${LocalDatabaseHelper.colSite} = ?';
        whereArgs.add(siteCode);
      }

      if (status == 'open') {
        whereClause +=
            ' AND (${LocalDatabaseHelper.colStatus} IS NULL OR ${LocalDatabaseHelper.colStatus} != ?)';
        whereArgs.add(2);
      } else if (status == 'closed') {
        whereClause += ' AND ${LocalDatabaseHelper.colStatus} = ?';
        whereArgs.add(2);
      }

      if (date != null) {
        final dateStr = DateFormat('yyyy-MM-dd').format(date);
        whereClause += ' AND ${LocalDatabaseHelper.colDeliveryDate} LIKE ?';
        whereArgs.add('$dateStr%');
      }

      if (customerCode != null && customerCode.isNotEmpty) {
        whereClause += ' AND ${LocalDatabaseHelper.colCustomerCode} = ?';
        whereArgs.add(customerCode);
      }

      if (rep0 != null && rep0.isNotEmpty) {
        whereClause += ' AND ${LocalDatabaseHelper.colRep0} = ?';
        whereArgs.add(rep0);
      }

      if (rep1 != null && rep1.isNotEmpty) {
        whereClause +=
            ' AND (TRIM(${LocalDatabaseHelper.colRep1}) = ? OR ${LocalDatabaseHelper.colSalesman} = ?)';
        whereArgs.add(rep1);
        whereArgs.add(rep1);
      }

      if (locationCode != null && locationCode.isNotEmpty) {
        whereClause +=
            ' AND EXISTS (SELECT 1 FROM ${LocalDatabaseHelper.tableDetails} d '
            ' WHERE d.${LocalDatabaseHelper.colDetSoNum} = ${LocalDatabaseHelper.tableOrders}.${LocalDatabaseHelper.colOrderNum} '
            ' AND d.${LocalDatabaseHelper.colDetLocation} = ?)';
        whereArgs.add(locationCode);
      }

      // Use rawQuery to support LEFT JOIN for salesman name
      final String orderTable = LocalDatabaseHelper.tableOrders;
      final String repTable = LocalDatabaseHelper.tableReps;

      String sql =
          '''
        SELECT o.*, r.${LocalDatabaseHelper.colName} AS salesmanName
        FROM $orderTable o
        LEFT JOIN $repTable r ON o.${LocalDatabaseHelper.colRep1} = r.${LocalDatabaseHelper.colCode}
        WHERE $whereClause
        GROUP BY o.${LocalDatabaseHelper.colOrderNum}
        ORDER BY o.${LocalDatabaseHelper.colOrderDate} DESC
        LIMIT $limit OFFSET $offset
      ''';

      final maps = await db.rawQuery(sql, whereArgs);

      return maps.map((m) => _mapLocalHeaderToEntity(m)).toList();
    } catch (e) {
      throw 'Failed to fetch sales order headers from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  /// SCAN-TO-LOAD MANIFEST LOGIC
  /// ----------------------------------------

  Future<void> addDeliveryScan(List<String> soNumbers, String rawData) async {
    final db = await LocalDatabaseHelper.instance.database;

    for (var so in soNumbers) {
      so = so.trim();
      if (so.isEmpty) continue;

      final res = await db.query(
        LocalDatabaseHelper.tableOrders,
        where: '${LocalDatabaseHelper.colOrderNum} = ?',
        whereArgs: [so],
      );

      if (res.isEmpty) {
        throw 'Order $so not found on this device. Sync required.';
      }

      final status = res.first[LocalDatabaseHelper.colStatus] as int?;
      if (status != 2) {
        throw 'Order $so is still open in production and cannot be dispatched.';
      }
    }

    // If all are valid, push to SQLite table
    await LocalDatabaseHelper.instance.insertDeliveryScan(rawData, soNumbers);
  }

  Future<List<String>> getScannedDeliveryOrderNumbers() async {
    return await LocalDatabaseHelper.instance.getScannedDeliveryOrders();
  }

  Future<void> clearDeliveryScans() async {
    await LocalDatabaseHelper.instance.clearDeliveryScans();
  }

  Future<List<SalesOrder>> fetchSalesOrderHeadersByNumbers(
    List<String> soNumbers,
  ) async {
    if (soNumbers.isEmpty) return [];
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final String orderTable = LocalDatabaseHelper.tableOrders;
      final String repTable = LocalDatabaseHelper.tableReps;

      final placeholders = List.filled(soNumbers.length, '?').join(',');

      String sql =
          '''
        SELECT o.*, r.${LocalDatabaseHelper.colName} AS salesmanName
        FROM $orderTable o
        LEFT JOIN $repTable r ON o.${LocalDatabaseHelper.colRep1} = r.${LocalDatabaseHelper.colCode}
        WHERE o.${LocalDatabaseHelper.colOrderNum} IN ($placeholders)
        GROUP BY o.${LocalDatabaseHelper.colOrderNum}
        ORDER BY o.${LocalDatabaseHelper.colOrderDate} DESC
      ''';

      final maps = await db.rawQuery(sql, soNumbers);
      return maps.map((m) => _mapLocalHeaderToEntity(m)).toList();
    } catch (e) {
      throw 'Failed to fetch delivery sales orders: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<void> closeOrder(String soNumber, String closedBy) async {
    try {
      // 1. Update local DB FIRST (Offline-First)
      await LocalDatabaseHelper.instance.updateOrderStatus(soNumber, 2);

      // Removed immediate background push attempt to enforce strict offline-first sync architecture.
    } catch (e) {
      throw 'Failed to close order locally: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<Site>> getSites() async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final maps = await db.query(
        LocalDatabaseHelper.tableSites,
        orderBy: LocalDatabaseHelper.colName,
      );
      return maps
          .map(
            (m) => Site(
              code: (m[LocalDatabaseHelper.colCode] ?? '').toString(),
              name: (m[LocalDatabaseHelper.colName] ?? '').toString(),
            ),
          )
          .toList();
    } catch (e) {
      throw 'Failed to fetch sites from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<Customer>> getCustomers() async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final maps = await db.query(
        LocalDatabaseHelper.tableCustomers,
        orderBy: LocalDatabaseHelper.colName,
      );
      return maps
          .map(
            (m) => Customer(
              code: (m[LocalDatabaseHelper.colCode] ?? '').toString(),
              name: (m[LocalDatabaseHelper.colName] ?? '').toString(),
            ),
          )
          .toList();
    } catch (e) {
      throw 'Failed to fetch customers from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<SalesRep>> getSalesReps() async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final maps = await db.query(
        LocalDatabaseHelper.tableReps,
        orderBy: LocalDatabaseHelper.colName,
      );
      return maps
          .map(
            (m) => SalesRep(
              code: (m[LocalDatabaseHelper.colCode] ?? '').toString(),
              name: (m[LocalDatabaseHelper.colName] ?? '').toString(),
            ),
          )
          .toList();
    } catch (e) {
      throw 'Failed to fetch sales representatives from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<String>> getProductionSites() async {
    try {
      final sites = await LocalDatabaseHelper.instance.getSites();
      if (sites.isNotEmpty) {
        return sites
            .map((s) => s[LocalDatabaseHelper.colCode] as String)
            .toList();
      }

      // Fallback to API if local is empty (e.g., first run)
      final response = await _dio.get('Logistics/production-sites');
      return (response.data as List).map((s) => s.toString()).toList();
    } catch (e) {
      debugPrint(
        'Production Sites: Local fetch failed, falling back to basic list. Error: $e',
      );
      return ['IPL', 'INTERNAL']; // Safe defaults for Innodis
    }
  }

  @override
  Future<List<String>> getLots(String itemCode, String siteCode) async {
    try {
      final lots = await LocalDatabaseHelper.instance.getLotsForItemAndSite(
        itemCode,
        siteCode,
      );
      if (lots.isNotEmpty) return lots;

      // Fallback to API
      final response = await _dio.get(
        'Logistics/lots',
        queryParameters: {'itemCode': itemCode, 'siteCode': siteCode},
      );
      return (response.data as List).map((s) => s.toString()).toList();
    } catch (e) {
      debugPrint('Lots: Local fetch failed for $itemCode at $siteCode: $e');
      return [];
    }
  }

  Future<List<SalesOrderDetail>> fetchSalesOrderDetails(String soNumber) async {
    return getSalesOrderDetails(soNumber);
  }

  Future<SalesOrderDetail?> fetchProductionTrackingInfo(
    String soNumber,
    String productCode,
  ) async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final maps = await db.query(
        LocalDatabaseHelper.tableDetails,
        where:
            '${LocalDatabaseHelper.colDetSoNum} = ? AND ${LocalDatabaseHelper.colDetItemCode} = ?',
        whereArgs: [soNumber, productCode],
      );
      if (maps.isEmpty) return null;
      return _mapLocalDetailToEntity(maps.first);
    } catch (e) {
      throw 'Failed to fetch tracking info from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  // --- PRODUCT & SO LOOKUP ---

  Future<List<Map<String, String>>> getProducts() async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final rows = await db.query(LocalDatabaseHelper.tableProducts);
      return rows
          .map(
            (r) => {
              'code': r[LocalDatabaseHelper.colProdCode]?.toString() ?? '',
              'name': r[LocalDatabaseHelper.colProdDesc]?.toString() ?? '',
              'unit': r[LocalDatabaseHelper.colProdStu]?.toString() ?? 'KG',
            },
          )
          .toList();
    } catch (e) {
      throw 'Failed to fetch products from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  Future<List<Map<String, String>>> getExistingCutBulkSOs() async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final rows = await db.query(
        LocalDatabaseHelper.tableOrders,
        where: "${LocalDatabaseHelper.colOrderNum} LIKE 'CB-%'",
        orderBy: '${LocalDatabaseHelper.colOrderNum} DESC',
      );
      return rows
          .map(
            (r) => {
              'code': r[LocalDatabaseHelper.colOrderNum]?.toString() ?? '',
              'name':
                  '${r[LocalDatabaseHelper.colCustomerName] ?? ''} (${r[LocalDatabaseHelper.colOrderDate]?.toString().substring(0, 10) ?? ''})',
            },
          )
          .toList();
    } catch (e) {
      throw 'Failed to fetch existing Cut/Bulk SOs: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  // --- CUT/BULK SAVE ---

  Future<String> saveCutBulkEntry(Map<String, dynamic> entry) async {
    final db = await LocalDatabaseHelper.instance.database;
    final today = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(today);

    try {
      final String entryNo;
      final existingSo = entry['existingSoNumber'] as String?;

      if (existingSo != null && existingSo.isNotEmpty) {
        entryNo = existingSo;
        // Mark existing order as unsynced so changes are pushed
        await db.update(
          LocalDatabaseHelper.tableOrders,
          {
            LocalDatabaseHelper.columnIsSynced: 0,
            LocalDatabaseHelper.colRep0: entry['salesman1Code'],
            LocalDatabaseHelper.colRep1: entry['salesman2Code'],
          },
          where: '${LocalDatabaseHelper.colOrderNum} = ?',
          whereArgs: [entryNo],
        );
      } else {
        // Generate new SO number based on type
        final prefix = entry['type'] == 'Cuts' ? 'CUTS-' : 'BLK-';
        final existingCount =
            sqflite.Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${LocalDatabaseHelper.tableOrders} WHERE ${LocalDatabaseHelper.colOrderNum} LIKE ?',
                ['$prefix$dateStr%'],
              ),
            ) ??
            0;
        entryNo =
            '$prefix$dateStr-${(existingCount + 1).toString().padLeft(4, '0')}';

        final String formattedDate = entry['date'] != null
            ? DateFormat('yyyy-MM-dd').format(DateTime.parse(entry['date']))
            : DateFormat('yyyy-MM-dd').format(today);

        // Insert header for new SO
        await db.insert(LocalDatabaseHelper.tableOrders, {
          LocalDatabaseHelper.colOrderNum: entryNo,
          LocalDatabaseHelper.colOrderDate: formattedDate,
          LocalDatabaseHelper.colDeliveryDate: formattedDate,
          LocalDatabaseHelper.colCustomerCode: entry['customerCode'],
          LocalDatabaseHelper.colCustomerName: entry['customerName'],
          LocalDatabaseHelper.colRep0: entry['salesman1Code'],
          LocalDatabaseHelper.colRep1: entry['salesman2Code'],
          LocalDatabaseHelper.colSite: 'IPL',
          LocalDatabaseHelper.colStatus: 1,
          LocalDatabaseHelper.colSource: 'Internal',
          LocalDatabaseHelper.colStatusLabel: 'Open',
          LocalDatabaseHelper.columnIsSynced: 0,
        });
      }

      final List? products = entry['products'] as List?;

      if (products != null && products.isNotEmpty) {
        for (final product in products) {
          final productCode = product['code'];
          final productName = product['name'];
          final scans = product['scans'] as List? ?? [];
          final totalWeight = scans.fold(
            0.0,
            (sum, s) => sum + (s['weight'] as num).toDouble(),
          );

          // Fix: For EA/PCS items, the ordered quantity should be the piece count, not weight.
          final String productUnit = (product['unit'] ?? 'KG')
              .toString()
              .toUpperCase();
          final bool isUnitBased = productUnit == 'EA' || productUnit == 'PCS';
          final double totalPieces = scans.fold(
            0.0,
            (sum, s) => sum + (s['scannedQty'] as num).toDouble(),
          );

          final double orderedQty = isUnitBased ? totalPieces : totalWeight;

          // Extract lot and location from first scan for the detail line
          final firstScan = scans.isNotEmpty ? scans.first : null;
          final String? summaryLot = firstScan != null
              ? (firstScan['lot']?.toString() ??
                    firstScan['lotNumber']?.toString())
              : null;
          final String? summaryLocation = firstScan != null
              ? (firstScan['location']?.toString() ??
                    firstScan['locationCode']?.toString())
              : null;

          // Check if detail line already exists
          final existingDetails = await db.query(
            LocalDatabaseHelper.tableDetails,
            where:
                '${LocalDatabaseHelper.colDetSoNum} = ? AND ${LocalDatabaseHelper.colDetItemCode} = ?',
            whereArgs: [entryNo, productCode],
          );

          if (existingDetails.isNotEmpty) {
            // Update existing detail line by adding orderedQty to colDetQuantity
            final existingQuantity =
                (existingDetails.first[LocalDatabaseHelper.colDetQuantity]
                        as num?)
                    ?.toDouble() ??
                0.0;
            await db.update(
              LocalDatabaseHelper.tableDetails,
              {
                LocalDatabaseHelper.colDetQuantity:
                    existingQuantity + orderedQty,
                LocalDatabaseHelper.columnIsSynced: 0,
              },
              where:
                  '${LocalDatabaseHelper.colDetSoNum} = ? AND ${LocalDatabaseHelper.colDetItemCode} = ?',
              whereArgs: [entryNo, productCode],
            );
          } else {
            // Insert new detail line with colDetScanned set to 0.0 to prevent double-counting
            await db.insert(LocalDatabaseHelper.tableDetails, {
              LocalDatabaseHelper.colDetSoNum: entryNo,
              LocalDatabaseHelper.colDetItemCode: productCode,
              LocalDatabaseHelper.colDetDescription: productName,
              LocalDatabaseHelper.colDetBarcodeType: 'Variable Weight',
              LocalDatabaseHelper.colDetQuantity: orderedQty,
              LocalDatabaseHelper.colDetScanned: 0.0,
              LocalDatabaseHelper.colDetUnit: productUnit,
              LocalDatabaseHelper.colDetLot: summaryLot,
              LocalDatabaseHelper.colDetLocation: summaryLocation,
              LocalDatabaseHelper.colDetCreatedAt: DateTime.now()
                  .toIso8601String(),
              LocalDatabaseHelper.columnIsSynced: 0,
            });
          }

          // Insert scans
          for (final scan in scans) {
            await db.insert(LocalDatabaseHelper.tableScans, {
              LocalDatabaseHelper.columnSoNumber: entryNo,
              LocalDatabaseHelper.columnProductCode: productCode,
              LocalDatabaseHelper.columnQuantity:
                  scan['scannedQty'] ?? scan['weight'],
              LocalDatabaseHelper.columnManufacturedQuantity: scan['weight'],
              LocalDatabaseHelper.columnEaQuantity:
                  (scan['unit'] == 'EA' || scan['unit'] == 'PCS')
                  ? (scan['scannedQty'] ?? 0.0)
                  : 0.0,
              LocalDatabaseHelper.columnTimestamp:
                  scan['timestamp'] ?? DateTime.now().toIso8601String(),
              LocalDatabaseHelper.columnSyncId:
                  scan['syncId'] ?? const Uuid().v4(),
              LocalDatabaseHelper.columnIsSynced: 0,
              LocalDatabaseHelper.columnItemStatus: 'A',
              LocalDatabaseHelper.columnSite:
                  scan['site']?.toString() ??
                  scan['siteId']?.toString() ??
                  'IPL',
              LocalDatabaseHelper.columnLocationCode:
                  scan['location']?.toString() ??
                  scan['locationCode']?.toString(),
              LocalDatabaseHelper.columnLot: scan['lot']?.toString(),
              LocalDatabaseHelper.columnBarcode: scan['barcode']?.toString(),
              LocalDatabaseHelper.columnPcs:
                  (scan['pcs'] as num?)?.toInt() ?? 0,
              LocalDatabaseHelper.columnExcludeFromEod: 
                  (scan['excludeFromEod'] == true || scan['excludeFromEod'] == 1) ? 1 : 0,
            });
          }
        }
      } else {
        throw StateError(
          "A valid product is strictly required to create a Cut/Bulk entry.",
        );
      }

      // Mark order as unsynced if it was previously synced (adding new detail)
      if (existingSo != null && existingSo.isNotEmpty) {
        await db.update(
          LocalDatabaseHelper.tableOrders,
          {LocalDatabaseHelper.columnIsSynced: 0},
          where: '${LocalDatabaseHelper.colOrderNum} = ?',
          whereArgs: [entryNo],
        );
      }

      // NOTE: No optimistic API call here.
      // Cut/Bulk entries are pushed exclusively through the Sync/push pipeline
      // during manual sync. This prevents the dual-write race condition
      // that caused manufactured quantities to double when online.
      debugPrint(
        "Offline-First: Cut/Bulk entry $entryNo saved locally. Will sync via Sync/push.",
      );

      try {
        await LocalDatabaseHelper.instance.insertOfflineAuditLog(
          entity: 'CutBulk',
          action: 'CREATE',
          payload: jsonEncode({
            'entryNo': entryNo,
            'customerCode': entry['customerCode'],
            'customerName': entry['customerName'],
            'type':
                entry['type'] ?? (entryNo.contains('CUT') ? 'Cuts' : 'Bulks'),
            'productCount': products?.length ?? 1,
            'timestamp': DateTime.now().toIso8601String(),
          }),
        );
      } catch (auditEx) {
        debugPrint("Failed to log Cut/Bulk creation audit: $auditEx");
      }

      return entryNo;
    } catch (e) {
      throw 'Failed to save Cut/Bulk entry locally: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  // --- SYNC ORCHESTRATION ---

  @override
  Future<void> synchronize({String? siteCode}) async {
    if (_isSyncing) {
      debugPrint(
        "Sync: Operation already in progress. Skipping redundant request.",
      );
      return;
    }
    _isSyncing = true;
    final stopwatch = Stopwatch()..start();
    Map<String, int> counts = {};
    final activeSite = siteCode ?? 'IPL';

    try {
      // 1. Push Unsynced Work (Scans + Cut/Bulk)
      final unsyncedScans = await LocalDatabaseHelper.instance
          .getUnsyncedScans();
      final unsyncedOrders = await LocalDatabaseHelper.instance
          .getUnsyncedInternalOrders();
      final unsyncedLabels = await LocalDatabaseHelper.instance
          .getUnsyncedLabelAudits();
      final unsyncedSettingsRows = await LocalDatabaseHelper.instance
          .getUnsyncedGlobalSettings();
      final unsyncedStatuses = await LocalDatabaseHelper.instance
          .getUnsyncedPreparationStatuses();
      final unsyncedShipments = await LocalDatabaseHelper.instance
          .getUnsyncedShipmentPreparation();
      final unsyncedStagingEod = await LocalDatabaseHelper.instance
          .getUnsyncedStagingEod();

      if (unsyncedScans.isNotEmpty ||
          unsyncedOrders.isNotEmpty ||
          unsyncedLabels.isNotEmpty ||
          unsyncedSettingsRows.isNotEmpty ||
          unsyncedStatuses.isNotEmpty ||
          unsyncedShipments.isNotEmpty ||
          unsyncedStagingEod.isNotEmpty) {
        // Transform settings rows into authoritative author payload structure
        final settingsPayload = unsyncedSettingsRows
            .map(
              (row) => {
                'settingKey': row[LocalDatabaseHelper.colSettingKey],
                'settingValue': row[LocalDatabaseHelper.colSettingValue],
                'updatedBy': row[LocalDatabaseHelper.colSettingUpdatedBy],
              },
            )
            .toList();

        final payload = {
          'scans': unsyncedScans
              .map(
                (s) => {
                  'soNumber': s['soNumber']?.toString(),
                  'itemCode': s['productCode']?.toString(),
                  'scanAmountKg': s['manufactured_quantity'] ?? s['quantity'],
                  'eaQuantity': s['ea_quantity'] ?? 0.0,
                  'pcs': (s[LocalDatabaseHelper.columnPcs] as num?)?.toInt() ?? 0,
                  'itemStatus': s['itemStatus'] ?? 'Q',
                  'location': s['location']?.toString(),
                  'syncId': s['sync_id']?.toString(),
                  'lot': s['lot']?.toString(),
                  'barcode': s['barcode']?.toString(),
                },
              )
              .toList(),
          'shipmentPreparationUpdates':
              (await LocalDatabaseHelper.instance
                      .getUnsyncedShipmentPreparation())
                  .map(
                    (o) => {
                      'soNumber': o[LocalDatabaseHelper.colOrderNum],
                      'isPreparedForShipment':
                          o[LocalDatabaseHelper.colIsPreparedForShipment] == 1,
                    },
                  )
                  .toList(),
          'orderStatusUpdates':
              (await LocalDatabaseHelper.instance.getUnsyncedOrderClosures())
                  .map(
                    (o) => {
                      'soNumber': o[LocalDatabaseHelper.colOrderNum],
                      'status': o[LocalDatabaseHelper.colStatus],
                    },
                  )
                  .toList(),
          'cutBulkEntries': (await Future.wait(
            unsyncedOrders.map((o) async {
              final soNum = o[LocalDatabaseHelper.colOrderNum] as String;
              final details = await LocalDatabaseHelper.instance
                  .getReconciledDetails(soNum);

              return details
                  .map(
                    (d) => {
                      'entryNumber': soNum,
                      'type': soNum.toUpperCase().contains('CUT')
                          ? 'Cuts'
                          : 'Bulks',
                      'customerCode': o[LocalDatabaseHelper.colCustomerCode],
                      'customerName': o[LocalDatabaseHelper.colCustomerName],
                      'date': o[LocalDatabaseHelper.colOrderDate],
                      'poNumber': o[LocalDatabaseHelper.colPoNum],
                      'salesman1Code': o[LocalDatabaseHelper.colRep0],
                      'salesman2Code': o[LocalDatabaseHelper.colRep1],
                      'amountKg': (d['reconciledManufactured'] as num)
                          .toDouble(),
                      'itemCode': d[LocalDatabaseHelper.colDetItemCode]
                          ?.toString(),
                      'productName': d[LocalDatabaseHelper.colDetDescription]
                          ?.toString(),
                    },
                  )
                  .toList();
            }),
          )).expand((x) => x).toList(),
          'preparationStatusUpdates':
              (await LocalDatabaseHelper.instance
                      .getUnsyncedPreparationStatuses())
                  .map(
                    (u) => {
                      'soNumber': u[LocalDatabaseHelper.colDetSoNum],
                      'itemCode': u[LocalDatabaseHelper.colDetItemCode],
                      'isPrepared':
                          u[LocalDatabaseHelper.colDetIsPrepared] == 1,
                      'isValidated':
                          u[LocalDatabaseHelper.colDetIsValidated] == 1,
                    },
                  )
                  .toList(),
          'labelAudits': unsyncedLabels
              .map(
                (l) => {
                  'labelId': l[LocalDatabaseHelper.colLabelId],
                  'referenceNumber': l[LocalDatabaseHelper.colReferenceNumber],
                  'labelType': l[LocalDatabaseHelper.colLabelType],
                  'productCode': l[LocalDatabaseHelper.colProductCode],
                  'customerName': l[LocalDatabaseHelper.colCustomerName],
                  'totalWeight': l[LocalDatabaseHelper.columnQuantity],
                  'manifestJson': l[LocalDatabaseHelper.colManifestJson],
                  'printedBy': l[LocalDatabaseHelper.colPrintedBy],
                  'createdAt': l[LocalDatabaseHelper.colCreatedAt],
                  'isOfflineCreated': true,
                },
              )
              .toList(),
          'deviceId': DeviceInfoService.instance.deviceInfo,
          'globalSettingsUpdates': settingsPayload,
          'stagingEodEntries': unsyncedStagingEod
              .map(
                (e) => {
                  'id': e['id'],
                  'workOrderNumber': e['soNumber'],
                  'productCode': e['productCode'],
                  'totalManufacturedQuantity': e['manufactured_quantity'],
                  'dateOfManufacturing': e['timestamp'],
                  'unit': e['unit'],
                  'location': e['location'],
                  'itemStatus': e['itemStatus'],
                  'expiryDate': e['expiryDate'],
                  'location2': e['location2'],
                  'location3': e['location3'],
                  'eaQuantity': e['ea_quantity'] ?? 0.0,
                  'createdAt': e['createdAt'],
                  'lotNumber': e['lot'],
                },
              )
              .toList(),
        };

        // Note: Refined sync payload construction
        debugPrint(
          "Sync: Pushing ${unsyncedScans.length} scans and ${unsyncedOrders.length} Cut/Bulk entries to API.",
        );

        try {
          await _dio.post('Sync/push', data: payload);
        } on DioException catch (e) {
          final fullUrl = '${_dio.options.baseUrl}${e.requestOptions.path}';
          debugPrint(
            "Sync: Push failed to $fullUrl. Error: ${e.error ?? e.message}",
          );
          rethrow;
        }

        // 1.1 Mark Everything as Synced locally EXCEPT Preparation Statuses (handled after refresh)
        if (unsyncedScans.isNotEmpty) {
          final ids = unsyncedScans.map((s) => s['id'] as int).toList();
          await LocalDatabaseHelper.instance.markAsSynced(ids);
        }
        if (unsyncedOrders.isNotEmpty) {
          final soNums = unsyncedOrders
              .map((o) => o[LocalDatabaseHelper.colOrderNum] as String)
              .toList();
          await LocalDatabaseHelper.instance.markOrdersAsSynced(soNums);
        }
        if (unsyncedLabels.isNotEmpty) {
          final labelIds = unsyncedLabels
              .map((l) => l[LocalDatabaseHelper.colLabelId] as String)
              .toList();
          await LocalDatabaseHelper.instance.markLabelAuditsSynced(labelIds);
          debugPrint(
            "Sync: Pushed and marked ${labelIds.length} label audits as synced.",
          );
        }

        if (unsyncedSettingsRows.isNotEmpty) {
          final keys = unsyncedSettingsRows
              .map((s) => s[LocalDatabaseHelper.colSettingKey] as String)
              .toList();
          await LocalDatabaseHelper.instance.markSettingsAsSynced(keys);
          debugPrint("Sync: ${keys.length} global settings marked as synced.");
        }

        if (unsyncedStagingEod.isNotEmpty) {
          final ids = unsyncedStagingEod.map((e) => e['id'] as String).toList();
          await LocalDatabaseHelper.instance.markStagingEodAsSynced(ids);
          debugPrint(
            "Sync: Pushed and marked ${ids.length} EOD entries as synced.",
          );
        }

        // Preparation statuses (Item level) and Shipment statuses (Order level)
        // are marked after refresh to ensure we don't drop dirty flags prematurely.
      }

      // 2. Refresh Mirror Data
      final response = await _dio.get(
        'Sync/refresh',
        queryParameters: {'site': activeSite},
      );
      final rawData = response.data;

      // PERFORMANCE: Move heavy mapping to an Isolate (Background Worker)
      final processedData = await compute(_parseAndSanitizeData, rawData);

      final orders = processedData['orders'] as List<Map<String, dynamic>>;
      final details = processedData['details'] as List<Map<String, dynamic>>;
      final customers =
          processedData['customers'] as List<Map<String, dynamic>>;
      final reps = processedData['reps'] as List<Map<String, dynamic>>;
      final locations =
          processedData['locations'] as List<Map<String, dynamic>>;
      final products = processedData['products'] as List<Map<String, dynamic>>;
      final sites = processedData['sites'] as List<Map<String, dynamic>>;

      counts = {
        'orders': orders.length,
        'details': details.length,
        'customers': customers.length,
        'reps': reps.length,
        'locations': locations.length,
        'products': products.length,
        'sites': sites.length,
      };

      // 2.1 Handle Synchronized Global Settings
      if (rawData['globalSettingsMap'] != null) {
        await _saveGlobalSettingsFromSync(
          Map<String, String>.from(rawData['globalSettingsMap']),
        );
      }

      await LocalDatabaseHelper.instance.refreshLogisticsData(
        orders: orders,
        details: details,
        customers: customers,
        reps: reps,
        locations: locations,
        products: products,
        sites: sites,
        lots: processedData['lots'] as List<Map<String, dynamic>>,
        eodProcessAudits:
            processedData['eodProcessAudits'] as List<Map<String, dynamic>>?,
      );

      // Prune all stale data outside the rolling window (TODAY-2 → TODAY+5)
      final pruned = await LocalDatabaseHelper.instance.pruneStaleData();
      debugPrint('Sync: Pruned stale data — $pruned');

      // 3. Mark preparation status updates as synced AFTER refresh
      // This combined with the "Dirty-Aware" refresh prevents stale server data overwrites.
      final updates = (await LocalDatabaseHelper.instance
          .getUnsyncedPreparationStatuses());
      if (updates.isNotEmpty) {
        await LocalDatabaseHelper.instance.markDetailsAsSynced(updates);
        debugPrint(
          "Sync: ${updates.length} preparation status updates marked as synced after refresh.",
        );
      }

      final shipmentUpdates = (await LocalDatabaseHelper.instance
          .getUnsyncedShipmentPreparation());
      if (shipmentUpdates.isNotEmpty) {
        await LocalDatabaseHelper.instance.markOrderPreparationAsSynced(
          shipmentUpdates
              .map((o) => {'soNumber': o[LocalDatabaseHelper.colOrderNum]})
              .toList(),
        );
        debugPrint(
          "Sync: ${shipmentUpdates.length} shipment preparation updates marked as synced after refresh.",
        );
      }

      // REFLECTION SYSTEM: Mark all synced scans as reflected now that we have a fresh mirror
      final syncedScans = await LocalDatabaseHelper.instance.database.then(
        (db) => db.query(
          LocalDatabaseHelper.tableScans,
          where:
              '${LocalDatabaseHelper.columnIsSynced} = 1 AND ${LocalDatabaseHelper.columnIsReflected} = 0',
        ),
      );
      if (syncedScans.isNotEmpty) {
        final ids = syncedScans.map((s) => s['id'] as int).toList();
        await LocalDatabaseHelper.instance.marksReflected(ids);
        debugPrint(
          'Reflection System: Marked ${ids.length} scans as reflected.',
        );
      }

      final duration = stopwatch.elapsedMilliseconds;
      await LocalDatabaseHelper.instance.insertSyncHistory(
        status: 'Success',
        message: 'Sync completed in ${duration}ms',
        site: activeSite,
        counts: counts,
      );
    } catch (e) {
      // Log Failure
      await LocalDatabaseHelper.instance.insertSyncHistory(
        status: 'Failed',
        message: 'Sync error: $e',
        site: activeSite,
        counts: counts.isNotEmpty ? counts : null,
      );
      debugPrint("Sync: Operation failed: $e");
      throw 'Sync failed: ${ApiErrorHandler.getErrorMessage(e)}';
    } finally {
      _isSyncing = false;
      stopwatch.stop();
      debugPrint(
        "Sync: Finished in ${stopwatch.elapsed.inSeconds}s. Updated: $counts",
      );
    }
  }

  @override
  Stream<SyncProgress> synchronizeWithProgress({String? siteCode}) async* {
    if (_isSyncing) {
      debugPrint(
        "Sync (Progress): Operation already in progress. Skipping redundant request.",
      );
      yield SyncProgress.error("Synchronization already in progress.");
      return;
    }
    _isSyncing = true;
    final stopwatch = Stopwatch()..start();
    Map<String, int> counts = {};
    final activeSite = siteCode ?? 'IPL';

    try {
      try {
        await LocalDatabaseHelper.instance.insertOfflineAuditLog(
          entity: 'Synchronization',
          action: 'PUSH',
          payload: jsonEncode({
            'timestamp': DateTime.now().toIso8601String(),
            'deviceId': DeviceInfoService.instance.deviceInfo,
          }),
        );
      } catch (auditEx) {
        debugPrint("Failed to log synchronization audit: $auditEx");
      }

      yield SyncProgress(status: 'Pushing local changes...', progress: 0.1);
      final unsyncedScans = await LocalDatabaseHelper.instance
          .getUnsyncedScans();
      final unsyncedOrders = await LocalDatabaseHelper.instance
          .getUnsyncedInternalOrders();
      final unsyncedStatuses = await LocalDatabaseHelper.instance
          .getUnsyncedPreparationStatuses();
      final unsyncedShipments = await LocalDatabaseHelper.instance
          .getUnsyncedShipmentPreparation();
      final unsyncedLabels = await LocalDatabaseHelper.instance
          .getUnsyncedLabelAudits();
      final unsyncedSettingsRows = await LocalDatabaseHelper.instance
          .getUnsyncedGlobalSettings();
      final unsyncedStagingEod = await LocalDatabaseHelper.instance
          .getUnsyncedStagingEod();
      final unsyncedAudits = await LocalDatabaseHelper.instance
          .getUnsyncedOfflineAudits();
      final unsyncedEodProcessAudits = await LocalDatabaseHelper.instance
          .getUnsyncedEodProcessAudits();
      final unsyncedOrderClosures = await LocalDatabaseHelper.instance
          .getUnsyncedOrderClosures();

      if (unsyncedScans.isNotEmpty ||
          unsyncedOrders.isNotEmpty ||
          unsyncedOrderClosures.isNotEmpty ||
          unsyncedStatuses.isNotEmpty ||
          unsyncedShipments.isNotEmpty ||
          unsyncedLabels.isNotEmpty ||
          unsyncedSettingsRows.isNotEmpty ||
          unsyncedStagingEod.isNotEmpty ||
          unsyncedAudits.isNotEmpty ||
          unsyncedEodProcessAudits.isNotEmpty) {
        final settingsPayload = unsyncedSettingsRows
            .map(
              (row) => {
                'settingKey': row[LocalDatabaseHelper.colSettingKey],
                'settingValue': row[LocalDatabaseHelper.colSettingValue],
                'updatedBy': row[LocalDatabaseHelper.colSettingUpdatedBy],
              },
            )
            .toList();

        final payload = {
          'scans': unsyncedScans
              .map(
                (s) => {
                  'soNumber': s['soNumber'],
                  'itemCode': s['productCode'],
                  'scanAmountKg': s['manufactured_quantity'] ?? s['quantity'],
                  'eaQuantity': s['ea_quantity'] ?? 0.0,
                  'pcs': (s[LocalDatabaseHelper.columnPcs] as num?)?.toInt() ?? 0,
                  'itemStatus': s['itemStatus'] ?? 'Q',
                  'location': s['location'],
                  'lot': s['lot'],
                  'barcode': s['barcode'],
                  'createdAt': s['timestamp'],
                  'syncId': s['sync_id'],
                  'deviceId': s['deviceId'],
                  'excludeFromEod':
                      s[LocalDatabaseHelper.columnExcludeFromEod] == 1,
                  'eodTransactionId': s['eodTransactionId'],
                  'isEodProcessed': s['isEodProcessed'] == 1,
                },
              )
              .toList(),
          'cutBulkEntries': (await Future.wait(
            unsyncedOrders.map((o) async {
              final soNum = o[LocalDatabaseHelper.colOrderNum] as String;
              final details = await LocalDatabaseHelper.instance
                  .getReconciledDetails(soNum);
              double amount = details.isNotEmpty
                  ? (details.first['reconciledProduced'] as num).toDouble()
                  : 0;
              return {
                'entryNumber': soNum,
                'type': soNum.toUpperCase().contains('CUT') ? 'Cuts' : 'Bulks',
                'customerCode': o[LocalDatabaseHelper.colCustomerCode],
                'customerName': o[LocalDatabaseHelper.colCustomerName],
                'date': o[LocalDatabaseHelper.colOrderDate],
                'poNumber': o[LocalDatabaseHelper.colPoNum],
                'salesman1Code': o[LocalDatabaseHelper.colRep0],
                'salesman2Code': o[LocalDatabaseHelper.colRep1],
                'amountKg': amount,
                'deviceId': o['deviceId'],
              };
            }),
          )),
          'labelAudits': unsyncedLabels
              .map(
                (l) => {
                  'labelId': l[LocalDatabaseHelper.colLabelId],
                  'referenceNumber': l[LocalDatabaseHelper.colReferenceNumber],
                  'labelType': l[LocalDatabaseHelper.colLabelType],
                  'productCode': l[LocalDatabaseHelper.colProductCode],
                  'customerName': l[LocalDatabaseHelper.colCustomerName],
                  'totalWeight': l[LocalDatabaseHelper.columnQuantity] ?? 0.0,
                  'manifestJson': l[LocalDatabaseHelper.colManifestJson],
                  'printedBy': l[LocalDatabaseHelper.colPrintedBy],
                  'createdAt': l[LocalDatabaseHelper.colCreatedAt],
                  'deviceId': l['deviceId'],
                },
              )
              .toList(),
          'globalSettingsUpdates': settingsPayload,
          'preparationStatusUpdates': unsyncedStatuses
              .map(
                (u) => {
                  'soNumber': u[LocalDatabaseHelper.colDetSoNum],
                  'itemCode': u[LocalDatabaseHelper.colDetItemCode],
                  'isPrepared': u[LocalDatabaseHelper.colDetIsPrepared] == 1,
                  'isValidated': u[LocalDatabaseHelper.colDetIsValidated] == 1,
                  'deviceId': u['deviceId'],
                },
              )
              .toList(),
          'shipmentPreparationUpdates': unsyncedShipments
              .map(
                (o) => {
                  'soNumber': o[LocalDatabaseHelper.colOrderNum],
                  'isPreparedForShipment':
                      o[LocalDatabaseHelper.colIsPreparedForShipment] == 1,
                },
              )
              .toList(),
          'orderStatusUpdates': unsyncedOrderClosures
              .map(
                (o) => {
                  'soNumber': o[LocalDatabaseHelper.colOrderNum],
                  'status': o[LocalDatabaseHelper.colStatus],
                  'excludeFromEod':
                      o[LocalDatabaseHelper.colExcludeFromEod] == 1,
                },
              )
              .toList(),
          'deviceId': DeviceInfoService.instance.deviceInfo,
          'stagingEodEntries': unsyncedStagingEod
              .map(
                (e) => {
                  'id': e['id'],
                  'workOrderNumber': e['soNumber'],
                  'productCode': e['productCode'],
                  'totalManufacturedQuantity': e['manufactured_quantity'],
                  'dateOfManufacturing': e['timestamp'],
                  'unit': e['unit'],
                  'location': e['location'],
                  'itemStatus': e['itemStatus'],
                  'expiryDate': e['expiryDate'],
                  'location2': e['location2'],
                  'location3': e['location3'],
                  'eaQuantity': e['ea_quantity'] ?? 0.0,
                  'createdAt': e['createdAt'],
                  'lotNumber': e['lot'],
                  'lorryShortCode': e[LocalDatabaseHelper.colStagingLorryShort],
                  'deviceId': e['deviceId'],
                  'eodTransactionId': e['eodTransactionId'],
                },
              )
              .toList(),
          'offlineAudits': unsyncedAudits
              .map(
                (a) => {
                  'entity': a['entity'],
                  'action': a['action'],
                  'payload': a['payload'],
                  'timestamp': a['timestamp'],
                  'deviceId': a['deviceId'],
                },
              )
              .toList(),
          'eodProcessAudits': unsyncedEodProcessAudits
              .map(
                (e) => {
                  'id': e['id'],
                  'eodDate': e['eodDate'],
                  'workOrderNumber': e['workOrderNumber'],
                  'triggeredBy': e['triggeredBy'],
                  'deviceId': e['deviceId'],
                  'createdAt': e['timestamp'],
                  'isDeactivated': e['isDeactivated'] == 1,
                },
              )
              .toList(),
        };

        await _dio.post('Sync/push', data: payload);

        if (unsyncedScans.isNotEmpty) {
          await LocalDatabaseHelper.instance.markAsSynced(
            unsyncedScans.map((s) => s['id'] as int).toList(),
          );
        }
        if (unsyncedOrders.isNotEmpty) {
          await LocalDatabaseHelper.instance.markOrdersAsSynced(
            unsyncedOrders
                .map((o) => o[LocalDatabaseHelper.colOrderNum] as String)
                .toList(),
          );
        }
        if (unsyncedLabels.isNotEmpty) {
          final labelIds = unsyncedLabels
              .map((l) => l[LocalDatabaseHelper.colLabelId] as String)
              .toList();
          await LocalDatabaseHelper.instance.markLabelAuditsSynced(labelIds);
        }
        if (unsyncedSettingsRows.isNotEmpty) {
          final keys = unsyncedSettingsRows
              .map((s) => s[LocalDatabaseHelper.colSettingKey] as String)
              .toList();
          await LocalDatabaseHelper.instance.markSettingsAsSynced(keys);
        }

        if (unsyncedStagingEod.isNotEmpty) {
          final ids = unsyncedStagingEod.map((e) => e['id'] as String).toList();
          await LocalDatabaseHelper.instance.markStagingEodAsSynced(ids);
        }

        if (unsyncedAudits.isNotEmpty) {
          final ids = unsyncedAudits.map((a) => a['id'] as int).toList();
          await LocalDatabaseHelper.instance.markOfflineAuditsAsSynced(ids);
        }

        if (unsyncedEodProcessAudits.isNotEmpty) {
          final ids = unsyncedEodProcessAudits
              .map((e) => e['id'] as String)
              .toList();
          await LocalDatabaseHelper.instance.markEodProcessAuditsSynced(ids);
        }
      }

      yield SyncProgress(status: 'Fetching updates...', progress: 0.3);

      // 2. Refresh Mirror Data (Incremental)
      final prefs = await SharedPreferences.getInstance();
      final lastSync = prefs.getString('last_sync_timestamp');

      final response = await _dio.get(
        'Sync/refresh',
        queryParameters: {
          'site': activeSite,
          if (lastSync != null) 'since': lastSync,
        },
      );

      final rawData = response.data;
      final serverTimestamp = rawData['timestamp'] as String?;

      yield SyncProgress(status: 'Processing data...', progress: 0.6);
      final processedData = await compute(_parseAndSanitizeData, rawData);

      final tables = [
        'orders',
        'details',
        'customers',
        'reps',
        'locations',
        'products',
        'sites',
        'lots',
      ];
      for (var i = 0; i < tables.length; i++) {
        final table = tables[i];
        final data = processedData[table] as List<Map<String, dynamic>>? ?? [];
        counts[table] = data.length;
        yield SyncProgress(
          status: 'Updating $table (${data.length} items)...',
          progress: 0.6 + (0.3 * (i / tables.length)),
        );
      }

      await LocalDatabaseHelper.instance.refreshLogisticsData(
        orders: processedData['orders'] as List<Map<String, dynamic>>,
        details: processedData['details'] as List<Map<String, dynamic>>,
        customers: processedData['customers'] as List<Map<String, dynamic>>,
        reps: processedData['reps'] as List<Map<String, dynamic>>,
        locations: processedData['locations'] as List<Map<String, dynamic>>,
        products: processedData['products'] as List<Map<String, dynamic>>,
        sites: processedData['sites'] as List<Map<String, dynamic>>,
        lots: processedData['lots'] as List<Map<String, dynamic>>,
        eodProcessAudits:
            processedData['eodProcessAudits'] as List<Map<String, dynamic>>?,
      );

      // Prune all stale data outside the rolling window (TODAY-2 → TODAY+5)
      final pruned = await LocalDatabaseHelper.instance.pruneStaleData();
      debugPrint('Sync: Pruned stale data — $pruned');

      // 3. Mark preparation status updates as synced AFTER refresh
      // We re-fetch from DB to get the current list of what was dirty BEFORE refresh (and preserved)
      if (unsyncedSettingsRows.isNotEmpty) {
        final keys = unsyncedSettingsRows
            .map((s) => s[LocalDatabaseHelper.colSettingKey] as String)
            .toList();
        await LocalDatabaseHelper.instance.markSettingsAsSynced(keys);
        debugPrint(
          "Sync (Progress): ${keys.length} global settings marked as synced.",
        );
      }

      if (unsyncedStatuses.isNotEmpty) {
        await LocalDatabaseHelper.instance.markDetailsAsSynced(
          unsyncedStatuses,
        );
        debugPrint(
          "Sync (Progress): ${unsyncedStatuses.length} preparation status updates marked as synced after refresh.",
        );
      }

      if (unsyncedShipments.isNotEmpty) {
        await LocalDatabaseHelper.instance.markOrderPreparationAsSynced(
          unsyncedShipments
              .map((o) => {'soNumber': o[LocalDatabaseHelper.colOrderNum]})
              .toList(),
        );
        debugPrint(
          "Sync (Progress): ${unsyncedShipments.length} shipment preparation updates marked as synced after refresh.",
        );
      }

      if (unsyncedOrderClosures.isNotEmpty) {
        await LocalDatabaseHelper.instance.markOrdersAsSynced(
          unsyncedOrderClosures
              .map((o) => o[LocalDatabaseHelper.colOrderNum] as String)
              .toList(),
        );
        debugPrint(
          "Sync (Progress): ${unsyncedOrderClosures.length} order closure updates marked as synced after refresh.",
        );
      }

      // Save new timestamp
      if (serverTimestamp != null) {
        await prefs.setString('last_sync_timestamp', serverTimestamp);
      }

      // Reflection
      final syncedScans = await LocalDatabaseHelper.instance.database.then(
        (db) => db.query(
          LocalDatabaseHelper.tableScans,
          where:
              '${LocalDatabaseHelper.columnIsSynced} = 1 AND ${LocalDatabaseHelper.columnIsReflected} = 0',
        ),
      );
      if (syncedScans.isNotEmpty) {
        final Map<String, dynamic> firstRow = syncedScans.first;
        if (firstRow.containsKey('id')) {
          await LocalDatabaseHelper.instance.marksReflected(
            syncedScans.map((s) => s['id'] as int).toList(),
          );
        }
      }

      final duration = stopwatch.elapsedMilliseconds;
      await LocalDatabaseHelper.instance.insertSyncHistory(
        status: 'Success',
        message: 'Sync completed in ${duration}ms',
        site: activeSite,
        counts: counts,
      );
    } catch (e) {
      await LocalDatabaseHelper.instance.insertSyncHistory(
        status: 'Failed',
        message: 'Sync error: $e',
        site: activeSite,
        counts: counts.isNotEmpty ? counts : null,
      );
      yield SyncProgress.error(e.toString());
    } finally {
      _isSyncing = false;
      stopwatch.stop();
      debugPrint(
        "Sync (Progress): Finished in ${stopwatch.elapsed.inSeconds}s. Updated: $counts",
      );
    }
  }

  // --- PRIVATE MAPPERS ---

  SalesOrder _mapLocalHeaderToEntity(Map<String, dynamic> row) {
    return SalesOrder(
      id: row[LocalDatabaseHelper.colOrderNum] ?? '',
      orderNumber: row[LocalDatabaseHelper.colOrderNum] ?? '',
      customerCode: row[LocalDatabaseHelper.colCustomerCode] ?? '',
      customerName: row[LocalDatabaseHelper.colCustomerName] ?? '',
      deliveryDate: row[LocalDatabaseHelper.colDeliveryDate] ?? '',
      date:
          DateTime.tryParse(row[LocalDatabaseHelper.colDeliveryDate] ?? '') ??
          DateTime.now(),
      purchaseOrderNumber: row[LocalDatabaseHelper.colPoNum],
      salesManCode1: row[LocalDatabaseHelper.colRep0] ?? '',
      salesManCode2:
          (row[LocalDatabaseHelper.colSalesman] != null &&
              (row[LocalDatabaseHelper.colSalesman] as String).isNotEmpty)
          ? '' // If we have the unified name, don't use the code separately to avoid doubling
          : (row[LocalDatabaseHelper.colRep1] ?? ''),
      salesmanName: row[LocalDatabaseHelper.colSalesman] ?? row['salesmanName'],
      site: row[LocalDatabaseHelper.colSite],
      source: row[LocalDatabaseHelper.colSource],
      isClosed: row[LocalDatabaseHelper.colStatus] == 2,
      isEditable: true,
      isPreparedForShipment:
          row[LocalDatabaseHelper.colIsPreparedForShipment] == 1,
      isProcessed: row[LocalDatabaseHelper.colIsProcessed] == 1,
      isRolledOver: row[LocalDatabaseHelper.colIsRolledOver] == 1,
      excludeFromEod: row[LocalDatabaseHelper.colExcludeFromEod] == 1,
      targetLorry: row[LocalDatabaseHelper.colTargetLorry]?.toString(),
      hasFppProducts: row[LocalDatabaseHelper.colHasFppProducts] == 1,
    );
  }

  SalesOrderDetail _mapLocalDetailToEntity(Map<String, dynamic> row) {
    final qty =
        (row[LocalDatabaseHelper.colDetQuantity] as num?)?.toDouble() ?? 0.0;
    final manufactured =
        (row[LocalDatabaseHelper.colDetScanned] as num?)?.toDouble() ?? 0.0;
    final eaScanned =
        (row[LocalDatabaseHelper.colDetEaScanned] as num?)?.toDouble() ?? 0.0;
    final remaining =
        (row['reconciledRemaining'] as num?)?.toDouble() ??
        (qty - manufactured);

    return SalesOrderDetail(
      soNumber: row[LocalDatabaseHelper.colDetSoNum] ?? '',
      itemCode: row[LocalDatabaseHelper.colDetItemCode] ?? '',
      description: row[LocalDatabaseHelper.colDetDescription] ?? '',
      barcodeType:
          row[LocalDatabaseHelper.colDetBarcodeType] ?? 'Variable Weight',
      quantity: qty,
      remaining: remaining,
      scannedQuantity: manufactured,
      manufacturedQuantity: manufactured,
      eaScannedQuantity: eaScanned,
      site: row[LocalDatabaseHelper.colDetSite],
      location: row[LocalDatabaseHelper.colDetLocation],
      lot: row[LocalDatabaseHelper.colDetLot],
      warehouse: row[LocalDatabaseHelper.colDetWarehouse],
      warehouseName: row[LocalDatabaseHelper.colDetWarehouseName],
      locationType: row[LocalDatabaseHelper.colDetLocationType],
      locationTypeName: row[LocalDatabaseHelper.colDetLocationTypeName],
      isPrepared: row[LocalDatabaseHelper.colDetIsPrepared] == 1,
      isValidated: row[LocalDatabaseHelper.colDetIsValidated] == 1,
      isFpp: row[LocalDatabaseHelper.colDetIsFpp] == 1,
      unit: row[LocalDatabaseHelper.colDetUnit] as String? ?? 'KG',
    );
  }

  @override
  Future<void> updateSalesOrder(SalesOrder order) async {
    // Note: Update logic for Innodis might be different
    await Future.delayed(const Duration(milliseconds: 500));
  }

  @override
  Future<void> syncScans(
    List<Map<String, dynamic>> scans, {
    String? siteCode,
  }) async {
    try {
      final payload = scans
          .map(
            (s) => {
              'soNumber': s['soNumber'],
              'itemCode': s['itemCode'] ?? s['productCode'],
              'quantity': s['quantity'],
              'manufacturedQuantity':
                  s['manufactured_quantity'] ?? s['quantity'],
              'eaQuantity': s['ea_quantity'] ?? 0.0,
              'pcs': (s[LocalDatabaseHelper.columnPcs] as num?)?.toInt() ?? 0,
              'scanTimestamp': s['timestamp'],
              'site': siteCode ?? s['site'],
              'lot': s[LocalDatabaseHelper.columnLot],
            },
          )
          .toList();

      await _dio.post('Logistics/sync-scans', data: payload);
    } catch (e) {
      throw 'Failed to sync scans: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<bool> isValidProduct(String code) async {
    return await LocalDatabaseHelper.instance.isValidProduct(code);
  }

  Future<void> saveProductionScan(Map<String, dynamic> scan) async {
    try {
      final syncId = const Uuid().v4();

      // 1. Map UI payload to SQLite schema
      final localRow = {
        LocalDatabaseHelper.columnSoNumber: scan['soNumber'] ?? '',
        LocalDatabaseHelper.columnProductCode: scan['itemCode'] ?? '',
        LocalDatabaseHelper.columnQuantity: (scan['scanAmountKg'] ?? 0.0)
            .toDouble(),
        LocalDatabaseHelper.columnManufacturedQuantity:
            (scan['manufacturedQty'] ?? scan['scanAmountKg'] ?? 0.0).toDouble(),
        LocalDatabaseHelper.columnEaQuantity: (scan['scannedQty'] ?? 0.0)
            .toDouble(),
        LocalDatabaseHelper.columnPcs: (scan['pcs'] as num?)?.toInt() ?? 0,
        LocalDatabaseHelper.columnTimestamp: DateTime.now().toIso8601String(),
        LocalDatabaseHelper.columnItemStatus: scan['itemStatus'] ?? 'Q',
        LocalDatabaseHelper.columnLocationCode: scan['location'] ?? '',
        LocalDatabaseHelper.columnSyncId: syncId,
        LocalDatabaseHelper.columnIsSynced: 0,
      };
      // 2. Persist to Local DB IMMEDIATELY (offline-first)
      final id = await LocalDatabaseHelper.instance.insertScan(localRow);
      debugPrint(
        "Offline-First: Scan saved locally with ID $id. Will sync via Sync/push.",
      );
    } catch (e) {
      debugPrint("CRITICAL: Local persistence failed for scan: $e");
      throw 'Failed to save scan: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  Future<List<Map<String, dynamic>>> getProductionScans(
    String soNumber,
    String itemCode,
  ) async {
    List<Map<String, dynamic>> remoteScans = [];
    try {
      final response = await _dio.get(
        'Logistics/production-scans/$soNumber/$itemCode',
      );
      final data = response.data as List;
      remoteScans = data
          .map((json) => Map<String, dynamic>.from(json as Map))
          .toList();
    } catch (e) {
      debugPrint('getProductionScans: Failed to fetch history from API: $e');
    }

    try {
      final localScans = await LocalDatabaseHelper.instance
          .getLocalProductionScans(soNumber, itemCode);

      final Map<String, Map<String, dynamic>> merged = {};

      for (var scan in remoteScans) {
        final syncId = scan['syncId']?.toString();
        final barcode = scan['barcode']?.toString();

        final key = syncId ?? barcode;
        if (key != null) merged[key] = scan;
      }

      for (var scan in localScans) {
        final syncId = scan[LocalDatabaseHelper.columnSyncId]?.toString();
        final barcode = scan[LocalDatabaseHelper.columnBarcode]?.toString();

        final key = syncId ?? barcode;
        if (key != null) {
          merged[key] = {
            'barcode': scan[LocalDatabaseHelper.columnBarcode],
            'syncId': scan[LocalDatabaseHelper.columnSyncId],
            'itemCode': scan[LocalDatabaseHelper.columnProductCode],
            'scanAmountKg':
                scan[LocalDatabaseHelper.columnManufacturedQuantity] ??
                scan[LocalDatabaseHelper.columnQuantity],
            'eaQuantity': scan[LocalDatabaseHelper.columnEaQuantity],
            'pcs': (scan[LocalDatabaseHelper.columnPcs] as num?)?.toInt() ?? 0,
            'createdAt': scan[LocalDatabaseHelper.columnTimestamp],
            'itemStatus': scan[LocalDatabaseHelper.columnItemStatus],
            'location': scan[LocalDatabaseHelper.columnLocationCode],
            'lot': scan[LocalDatabaseHelper.columnLot],
          };
        }
      }

      final mergedList = merged.values.toList();
      mergedList.sort((a, b) {
        final aTime =
            DateTime.tryParse(a['createdAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final bTime =
            DateTime.tryParse(b['createdAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime); // Descending
      });
      return mergedList;
    } catch (e) {
      debugPrint('getProductionScans: Failed to merge local history: $e');
      return remoteScans;
    }
  }

  /// Saves each scan individually to the local queue in a batch.
  /// Scans are strictly persisted offline so they can be pushed natively via the manual Sync button.
  Future<void> saveProductionScansBatch(
    List<Map<String, dynamic>> scans,
  ) async {
    for (final scan in scans) {
      try {
        final localRow = {
          LocalDatabaseHelper.columnSoNumber: scan['soNumber']?.toString(),
          LocalDatabaseHelper.columnProductCode: scan['productCode']
              ?.toString(),
          LocalDatabaseHelper.columnQuantity:
              (scan['scannedQty'] ??
              scan['manufacturedQty'] ??
              scan['weight'] ??
              0.0),
          LocalDatabaseHelper.columnTimestamp: scan['timestamp'],
          LocalDatabaseHelper.columnItemStatus: scan['status'] ?? 'A',
          LocalDatabaseHelper.columnLocationCode: scan['locationCode']
              ?.toString(),
          LocalDatabaseHelper.columnSite: scan['siteId']?.toString(),
          LocalDatabaseHelper.columnIsSynced: 0,
          LocalDatabaseHelper.columnIsReflected: 0,
          LocalDatabaseHelper.columnSyncId: scan['syncId']?.toString(),
          LocalDatabaseHelper.columnManufacturedQuantity:
              (scan['manufacturedQty'] ?? scan['weight'] ?? 0.0),
          LocalDatabaseHelper.columnEaQuantity:
              (scan['unit'] == 'EA' || scan['unit'] == 'PCS')
              ? (scan['scannedQty'] ?? 0.0)
              : 0.0,
          LocalDatabaseHelper.columnLot: scan['lot']?.toString(),
          LocalDatabaseHelper.columnBarcode: scan['barcode']?.toString(),
          LocalDatabaseHelper.columnPcs: (scan['pcs'] as num?)?.toInt() ?? 0,
        };
        await LocalDatabaseHelper.instance.insertScan(localRow);
      } catch (e) {
        debugPrint(
          "CRITICAL: Local persistence failed for batch scan background cache: $e",
        );
      }
    }
  }

  Future<void> ensureSalesOrderDetailExists(SalesOrderDetail detail) async {
    final db = await LocalDatabaseHelper.instance.database;
    final results = await db.query(
      LocalDatabaseHelper.tableDetails,
      where:
          '${LocalDatabaseHelper.colDetSoNum} = ? AND ${LocalDatabaseHelper.colDetItemCode} = ?',
      whereArgs: [detail.soNumber, detail.itemCode],
    );

    if (results.isEmpty) {
      await db.insert(LocalDatabaseHelper.tableDetails, {
        LocalDatabaseHelper.colDetSoNum: detail.soNumber,
        LocalDatabaseHelper.colDetItemCode: detail.itemCode,
        LocalDatabaseHelper.colDetDescription: detail.description,
        LocalDatabaseHelper.colDetBarcodeType: detail.barcodeType,
        LocalDatabaseHelper.colDetQuantity: detail.quantity,
        LocalDatabaseHelper.colDetScanned: 0.0,
        LocalDatabaseHelper.colDetSite: detail.site ?? 'INTERNAL',
        LocalDatabaseHelper.colDetLocation: detail.location,
        LocalDatabaseHelper.colDetLot: detail.lot,
        LocalDatabaseHelper.colDetWarehouse: detail.warehouse,
        LocalDatabaseHelper.colDetWarehouseName: detail.warehouseName,
        LocalDatabaseHelper.colDetUnit: detail.unit,
      });
    }
  }

  @override
  Future<List<Map<String, String>>> getOpenInternalOrders() async {
    try {
      final db = await LocalDatabaseHelper.instance.database;

      // Broader search: look for internal prefixes OR the explicit 'Internal' source tag
      final results = await db.query(
        LocalDatabaseHelper.tableOrders,
        where:
            "(${LocalDatabaseHelper.colOrderNum} LIKE 'BLK-%' OR "
            "${LocalDatabaseHelper.colOrderNum} LIKE 'CUTS-%' OR "
            "${LocalDatabaseHelper.colSource} = 'Internal')",
        orderBy: "${LocalDatabaseHelper.colOrderDate} DESC",
      );

      debugPrint('DEBUG: Found ${results.length} internal orders in database');

      return results.map((row) {
        final orderNum =
            row[LocalDatabaseHelper.colOrderNum]?.toString() ?? 'N/A';
        final custName =
            row[LocalDatabaseHelper.colCustomerName]?.toString() ?? 'Internal';
        return {
          'code': orderNum,
          'name': '$orderNum ($custName)',
          'date': row[LocalDatabaseHelper.colOrderDate]?.toString() ?? '',
        };
      }).toList();
    } catch (e) {
      debugPrint('CRITICAL ERROR fetching internal orders: $e');
      return [];
    }
  }

  @override
  Future<List<LocationLookup>> getLocationLookups(String site) async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final maps = await db.query(
        LocalDatabaseHelper.tableLocations,
        where: '${LocalDatabaseHelper.colLocSite} = ?',
        whereArgs: [site],
      );
      return maps
          .map(
            (m) => LocationLookup(
              site: m[LocalDatabaseHelper.colLocSite] as String,
              location: m[LocalDatabaseHelper.colLocCode] as String,
              warehouse: m[LocalDatabaseHelper.colLocWrh] as String?,
              warehouseName: m[LocalDatabaseHelper.colLocWrhName] as String?,
              locationType: m[LocalDatabaseHelper.colLocType] as String?,
              locationTypeName:
                  m[LocalDatabaseHelper.colLocTypeName] as String?,
            ),
          )
          .toList();
    } catch (e) {
      throw 'Failed to fetch location lookups from local DB: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  Future<Map<String, dynamic>?> decodeBarcode(String barcode) async {
    final processor = OfflineBarcodeProcessor();
    final result = await processor.processBarcode(barcode);

    if (result != null) {
      return {
        'productCode': result.itemCode,
        'weight': result.weight,
        'batchId': result.lotNumber,
      };
    }

    return null;
  }

  @override
  Future<List<LocationLookup>> getTargetLocations(
    String site,
    String itemCode,
  ) async {
    // 1. Read from SQLite first (already synced via refreshLogisticsData)
    final localLocations = await getLocationLookups(site);
    if (localLocations.isNotEmpty) {
      debugPrint(
        "Target locations loaded from SQLite cache (${localLocations.length} items)",
      );
      return localLocations;
    }

    // 2. Fallback: API call only if SQLite is empty (first run before sync)
    try {
      debugPrint("SQLite empty — falling back to API for target locations");
      final response = await _dio.get(
        'Logistics/target-locations',
        queryParameters: {'site': site, 'itemCode': itemCode},
      );

      final data = response.data as List;
      return data
          .map(
            (e) => LocationLookup(
              site: e['site'] as String?,
              location: e['location'] as String?,
              warehouse: e['warehouse'] as String?,
              warehouseName: e['warehouseName'] as String?,
              locationType: e['locationType'] as String?,
              locationTypeName: e['locationTypeName'] as String?,
            ),
          )
          .toList();
    } catch (e) {
      debugPrint("Failed to fetch target locations from API: $e");
      return [];
    }
  }

  @override
  Future<void> updateItemPreparationStatus({
    required String soNumber,
    required String itemCode,
    required bool isPrepared,
    bool isValidation = false,
  }) async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      final column = isValidation
          ? LocalDatabaseHelper.colDetIsValidated
          : LocalDatabaseHelper.colDetIsPrepared;

      await db.update(
        LocalDatabaseHelper.tableDetails,
        {column: isPrepared ? 1 : 0, LocalDatabaseHelper.columnIsSynced: 0},
        where:
            '${LocalDatabaseHelper.colDetSoNum} = ? AND ${LocalDatabaseHelper.colDetItemCode} = ?',
        whereArgs: [soNumber, itemCode],
      );
    } catch (e) {
      throw 'Failed to update item status: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  Future<void> bulkUpdateItemStatus({
    required String soNumber,
    required List<String> itemCodes,
    required bool status,
    bool isValidation = false,
  }) async {
    try {
      // 1. Offline Update First
      await LocalDatabaseHelper.instance.bulkUpdateItemStatus(
        soNumber: soNumber,
        itemCodes: itemCodes,
        status: status,
        isValidation: isValidation,
      );
    } catch (e) {
      throw 'Failed to bulk update status: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<void> updateShipmentPreparationStatus({
    required String soNumber,
    required bool isPrepared,
  }) async {
    try {
      final db = await LocalDatabaseHelper.instance.database;
      await db.update(
        LocalDatabaseHelper.tableOrders,
        {
          LocalDatabaseHelper.colIsPreparedForShipment: isPrepared ? 1 : 0,
          LocalDatabaseHelper.columnIsSynced: 0,
        },
        where: '${LocalDatabaseHelper.colOrderNum} = ?',
        whereArgs: [soNumber],
      );
    } catch (e) {
      throw 'Failed to update shipment preparation status: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<Map<String, dynamic>?> getProductByBarcode(String barcode) async {
    final processor = OfflineBarcodeProcessor();
    final result = await processor.processBarcode(barcode);

    if (result == null) return null;

    // Map ScanResult back to the legacy product map format expected by callers
    return {
      LocalDatabaseHelper.colProdCode: result.itemCode,
      LocalDatabaseHelper.colProdDesc: result.description,
      LocalDatabaseHelper.colProdBarcode: result.barcode,
      LocalDatabaseHelper.colProdStu: result.unit,
      LocalDatabaseHelper.colProdSau: result.unit,
      LocalDatabaseHelper.colProdStandardWeight: result.standardWeight,
    };
  }

  @override
  Future<List<Site>> getFilteredSites({required DateTime date}) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    final maps = await LocalDatabaseHelper.instance.getFilteredSites(dateStr);
    return maps
        .map(
          (m) => Site(
            code: m[LocalDatabaseHelper.colCode]?.toString() ?? '',
            name: m[LocalDatabaseHelper.colName]?.toString() ?? '',
          ),
        )
        .toList();
  }

  @override
  Future<List<SalesRep>> getFilteredSalesReps({
    required DateTime date,
    String? siteCode,
    String? poType,
  }) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    final maps = await LocalDatabaseHelper.instance.getFilteredSalesReps(
      dateStr,
      siteCode,
      poType,
    );
    return maps
        .map(
          (m) => SalesRep(
            code: m[LocalDatabaseHelper.colCode]?.toString() ?? '',
            name: m[LocalDatabaseHelper.colName]?.toString() ?? '',
          ),
        )
        .toList();
  }

  @override
  Future<List<Customer>> getFilteredCustomers({
    required DateTime date,
    String? siteCode,
    String? salesmanCode,
    String? poType,
  }) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    final maps = await LocalDatabaseHelper.instance.getFilteredCustomers(
      dateStr,
      siteCode,
      salesmanCode,
      poType,
    );
    return maps
        .map(
          (m) => Customer(
            code: m[LocalDatabaseHelper.colCode]?.toString() ?? '',
            name: m[LocalDatabaseHelper.colName]?.toString() ?? '',
          ),
        )
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getExcessByDateAndItem(
    DateTime deliveryDate,
    String itemCode,
  ) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(deliveryDate);
    return await LocalDatabaseHelper.instance.getExcessPools(
      dateStr: dateStr,
      itemCode: itemCode,
    );
  }

  @override
  Future<String> allocateExcess({
    required String sourceBulkSoNumber,
    required String targetSoNumber,
    required String itemCode,
    required double amount,
    String? lot,
    String? location,
    String? siteId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final username = prefs.getString('user_username') ?? 'system';

    // 1. Save locally with the physical location and lot
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final syncId = const Uuid().v4();

    // Query local DB to check if source bulk pool is excluded from EOD
    final db = await LocalDatabaseHelper.instance.database;
    final sourceOrderResult = await db.query(
      LocalDatabaseHelper.tableOrders,
      columns: [LocalDatabaseHelper.colExcludeFromEod],
      where: '${LocalDatabaseHelper.colOrderNum} = ?',
      whereArgs: [sourceBulkSoNumber],
    );
    int excludeFromEod = 0;
    if (sourceOrderResult.isNotEmpty) {
      excludeFromEod = sourceOrderResult.first[LocalDatabaseHelper.colExcludeFromEod] as int? ?? 0;
    }

    // 1. Save positive scan for the target order
    final scanRecord = {
      LocalDatabaseHelper.columnSoNumber: targetSoNumber,
      LocalDatabaseHelper.columnProductCode: itemCode,
      LocalDatabaseHelper.columnQuantity: amount,
      LocalDatabaseHelper.columnManufacturedQuantity: amount,
      LocalDatabaseHelper.columnTimestamp: DateTime.now().toIso8601String(),
      LocalDatabaseHelper.columnItemStatus: 'A',
      LocalDatabaseHelper.columnLocationCode: location ?? 'BULK-ALLOC',
      LocalDatabaseHelper.columnLot: lot,
      LocalDatabaseHelper.columnSite: siteId,
      LocalDatabaseHelper.columnBarcode: 'ALLOC-$sourceBulkSoNumber-$timestamp',
      LocalDatabaseHelper.columnIsSynced: 0,
      LocalDatabaseHelper.columnIsReflected: 0,
      LocalDatabaseHelper.columnSyncId: syncId,
      LocalDatabaseHelper.columnExcludeFromEod: excludeFromEod,
    };

    // 2. Save negative reconciliation scan for the dummy bulk order
    final negativeRecord = {
      LocalDatabaseHelper.columnSoNumber: sourceBulkSoNumber,
      LocalDatabaseHelper.columnProductCode: itemCode,
      LocalDatabaseHelper.columnQuantity: -amount,
      LocalDatabaseHelper.columnManufacturedQuantity: -amount,
      LocalDatabaseHelper.columnTimestamp: DateTime.now().toIso8601String(),
      LocalDatabaseHelper.columnItemStatus: 'A',
      LocalDatabaseHelper.columnLocationCode: location ?? 'BULK-ALLOC',
      LocalDatabaseHelper.columnLot: lot,
      LocalDatabaseHelper.columnSite: siteId,
      LocalDatabaseHelper.columnBarcode: 'ALLOC-OUT-$targetSoNumber-$timestamp',
      LocalDatabaseHelper.columnIsSynced: 0,
      LocalDatabaseHelper.columnIsReflected: 0,
      LocalDatabaseHelper.columnSyncId: const Uuid().v4(),
      LocalDatabaseHelper.columnExcludeFromEod: excludeFromEod,
    };

    await LocalDatabaseHelper.instance.insertScan(scanRecord);
    await LocalDatabaseHelper.instance.insertScan(negativeRecord);

    return syncId;
  }

  @override
  Future<Map<String, double>> getExcessPoolSummaries(DateTime date) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    return await LocalDatabaseHelper.instance.getExcessPoolSummaries(dateStr);
  }

  Future<List<LorryDto>> getLorries() async {
    final response = await _dio.get('Logistics/lorries');
    return (response.data as List)
        .map((e) => LorryDto.fromJson(e))
        .toList();
  }

  Future<void> updateTargetLorry({
    required String soNumber,
    required String lorryLanNum, // LANNUM_0 e.g. "3", "5"
  }) async {
    // Update local DB with LANNUM_0
    final db = await LocalDatabaseHelper.instance.database;
    await db.update(
      LocalDatabaseHelper.tableOrders,
      {LocalDatabaseHelper.colTargetLorry: lorryLanNum},
      where: '${LocalDatabaseHelper.colOrderNum} = ?',
      whereArgs: [soNumber],
    );
    // Sync LANNUM_0 to server
    await _dio.patch('Logistics/update-target-lorry/$soNumber', data: jsonEncode(lorryLanNum));
    // Offline Audit Log — UPDATE_LORRY
    await LocalDatabaseHelper.instance.insertOfflineAuditLog(
      entity: 'SalesOrder',
      action: 'UPDATE_LORRY',
      payload: jsonEncode({
        'soNumber': soNumber,
        'lorryLanNum': lorryLanNum,
        'timestamp': DateTime.now().toIso8601String(),
      }),
    );
  }

  @override
  Future<Set<String>> getOrdersWithExcessAvailable() async {
    return await LocalDatabaseHelper.instance.getOrdersWithExcessAvailable();
  }

  @override
  Future<String> logLabelAudit(Map<String, dynamic> auditData) async {
    try {
      // 1. Ensure printedBy and deviceId are set
      final prefs = await SharedPreferences.getInstance();
      final username = prefs.getString('username') ?? 'unknown';
      final deviceId = DeviceInfoService.instance.deviceInfo;

      auditData['deviceId'] = deviceId;
      auditData['printedBy'] = '$username on $deviceId';
      auditData['createdAt'] = DateTime.now().toIso8601String();

      // 2. OFFLINE QUEUE: Save locally with offline ID
      final todayStr = DateFormat('yyMMdd').format(DateTime.now());

      // Get today's local audit count for sequence
      final db = await LocalDatabaseHelper.instance.database;
      final count =
          sqflite.Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM ${LocalDatabaseHelper.tableLabelAudits} WHERE ${LocalDatabaseHelper.colCreatedAt} LIKE ?",
              ["${DateTime.now().toIso8601String().substring(0, 10)}%"],
            ),
          ) ??
          0;

      // Unique Offline ID: OFF-LBL-$todayStr-$username-${count + 1}
      final offlineId = "OFF-LBL-$todayStr-$username-${count + 1}";

      await LocalDatabaseHelper.instance.insertLabelAudit({
        LocalDatabaseHelper.colLabelId: offlineId,
        LocalDatabaseHelper.colReferenceNumber: auditData['referenceNumber'],
        LocalDatabaseHelper.colLabelType: auditData['labelType'],
        LocalDatabaseHelper.colProductCode: auditData['productCode'],
        LocalDatabaseHelper.colCustomerName: auditData['customerName'],
        LocalDatabaseHelper.columnQuantity: auditData['totalWeight'],
        LocalDatabaseHelper.colManifestJson: auditData['manifestJson'],
        LocalDatabaseHelper.colPrintedBy: auditData['printedBy'],
        LocalDatabaseHelper.colCreatedAt: auditData['createdAt'],
        LocalDatabaseHelper.colDeviceId: auditData['deviceId'],
        LocalDatabaseHelper.columnIsSynced: 0,
      });

      debugPrint(
        "Offline-Audit: Saved audit $offlineId locally for later sync.",
      );
      return offlineId;
    } catch (e) {
      debugPrint("CRITICAL: Failed to log label audit: $e");
      // Fallback to a dumb timestamp ID if even SQLite fails
      return "TMP-${DateTime.now().millisecondsSinceEpoch}";
    }
  }

  @override
  Future<Map<String, dynamic>> processEndOfDay() async {
    try {
      final response = await _dio.post('Logistics/end-of-day');
      return response.data as Map<String, dynamic>;
    } catch (e) {
      throw 'Failed to process End of Day: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<void> completeProductionEod(
    String workOrder,
    List<Map<String, dynamic>> items,
  ) async {
    try {
      await _dio.post(
        'Logistics/complete-eod',
        data: {'workOrder': workOrder, 'items': items},
      );
    } catch (e) {
      debugPrint('Failed to complete Production EOD via API: $e');
      throw 'Failed to complete Production EOD: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getProductionSummaryFromServer(
    DateTime date,
  ) async {
    try {
      final formatted = DateFormat('yyyy-MM-dd').format(date);
      final response = await _dio.get(
        'Logistics/production-summary',
        queryParameters: {'date': formatted},
      );

      if (response.statusCode == 200 && response.data is List) {
        return (response.data as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } else {
        throw 'Failed to fetch production summary (status: ${response.statusCode})';
      }
    } catch (e) {
      debugPrint('Failed to fetch production summary from server: $e');
      throw 'Failed to fetch production summary: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  Future<List<Map<String, dynamic>>> getStagingReportByDate(
    DateTime date,
  ) async {
    try {
      final formatted = DateFormat('yyyy-MM-dd').format(date);
      final response = await _dio.get(
        'Logistics/staging-report',
        queryParameters: {'date': formatted},
      );

      if (response.statusCode == 200 && response.data is List) {
        return (response.data as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } else {
        throw 'Failed to fetch staging report (status: ${response.statusCode})';
      }
    } catch (e) {
      debugPrint('Failed to fetch staging report from server: $e');
      throw 'Failed to fetch staging report: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  // --- APP SETTINGS REPOSITORY IMPLEMENTATION ---

  Future<AppSettings> getAppSettings() async {
    final localData = await LocalDatabaseHelper.instance.getAllGlobalSettings();
    final Map<String, String> localMap = {
      for (var row in localData)
        row[LocalDatabaseHelper.colSettingKey] as String:
            row[LocalDatabaseHelper.colSettingValue]?.toString() ?? '',
    };

    final schema = localMap['X3Schema'] ?? 'INLDRYRUN';
    final storedSchema = await _storageService.getSchema();
    if (storedSchema != schema) {
      await _storageService.saveSchema(schema);
    }

    return AppSettings(
      availableCompanies: Company.mockCompanies,
      availableSites: settings_site.Site.mockSites,
      decimalOptions: [0, 1, 2, 3],
      selectedCompanyId: Company.mockCompanies.first.id,
      selectedSiteId: settings_site.Site.mockSites.first.id,
      selectedQuantityDecimals: 2,
      dailyLotNumber: localMap['DailyLotNumber'],
      lastLotDate: localMap['LotNumberSetDate'],
      excessDefaultCustomer: localMap['ExcessDefaultCustomer'],
      excessDefaultSalesman: localMap['ExcessDefaultSalesman'],
      tolerancePercentage:
          double.tryParse(localMap['TolerancePercentage'] ?? '0.0') ?? 0.0,
      selectedSchema: schema,
    );
  }

  Future<void> updateAppSettings(AppSettings settings) async {
    try {
      final username = await _storageService.getUsername();

      if (settings.excessDefaultCustomer != null) {
        await LocalDatabaseHelper.instance.updateGlobalSetting(
          'ExcessDefaultCustomer',
          settings.excessDefaultCustomer!,
          updatedBy: username,
        );
      }
      if (settings.excessDefaultSalesman != null) {
        await LocalDatabaseHelper.instance.updateGlobalSetting(
          'ExcessDefaultSalesman',
          settings.excessDefaultSalesman!,
          updatedBy: username,
        );
      }
      if (settings.dailyLotNumber != null) {
        await LocalDatabaseHelper.instance.updateGlobalSetting(
          'DailyLotNumber',
          settings.dailyLotNumber!,
          updatedBy: username,
        );
      }
      if (settings.lastLotDate != null) {
        await LocalDatabaseHelper.instance.updateGlobalSetting(
          'LotNumberSetDate',
          settings.lastLotDate!,
          updatedBy: username,
        );
      }
      if (settings.tolerancePercentage != null) {
        await LocalDatabaseHelper.instance.updateGlobalSetting(
          'TolerancePercentage',
          settings.tolerancePercentage.toString(),
          updatedBy: username,
        );
      }
      if (settings.selectedSchema != null) {
        await LocalDatabaseHelper.instance.updateGlobalSetting(
          'X3Schema',
          settings.selectedSchema!,
          updatedBy: username,
        );
        await _storageService.saveSchema(settings.selectedSchema!);
      }
    } catch (e) {
      debugPrint("Failed to update app settings in SQLite: $e");
      throw 'Failed to update app settings: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }

  Future<void> _saveGlobalSettingsFromSync(Map<String, String> map) async {
    final db = LocalDatabaseHelper.instance;
    for (final entry in map.entries) {
      await db.updateGlobalSetting(entry.key, entry.value, isSynced: true);
    }
  }

  /// Fetches latest GlobalSettings directly from MSSQL via API and caches them locally.
  Future<Map<String, String>> fetchGlobalSettingsFromServer() async {
    try {
      final response = await _dio.get('Sync/global-settings');
      if (response.data is Map) {
        final map = <String, String>{};
        (response.data as Map).forEach((k, v) {
          if (k != null && v != null) {
            map[k.toString()] = v.toString();
          }
        });
        if (map.isNotEmpty) {
          await _saveGlobalSettingsFromSync(map);
        }
        return map;
      }
    } catch (e) {
      debugPrint('Failed to fetch global settings from server: $e');
    }
    return {};
  }

  @override
  Future<void> rolloverOrder(String soNumber, DateTime newDeliveryDate) async {
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(newDeliveryDate);
      final response = await _dio.post(
        'Logistics/rollover-order',
        data: {'soNumber': soNumber, 'userSelectedDate': dateStr},
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        // Optimistically update local database
        final db = await LocalDatabaseHelper.instance.database;
        await db.update(
          LocalDatabaseHelper.tableOrders,
          {
            LocalDatabaseHelper.colDeliveryDate: dateStr,
            'isRolledOver': 1,
            LocalDatabaseHelper.colExcludeFromEod: 1,
            LocalDatabaseHelper.columnIsSynced: 0,
          },
          where: '${LocalDatabaseHelper.colOrderNum} = ?',
          whereArgs: [soNumber],
        );
      }
    } catch (e) {
      throw 'Failed to rollover order: ${ApiErrorHandler.getErrorMessage(e)}';
    }
  }
}

/// Top-level background function for Isolate-based data processing.
/// This prevents large payload mapping from blocking the UI thread.
Map<String, List<Map<String, dynamic>>> _parseAndSanitizeData(dynamic data) {
  final orders = (data['orders'] as List)
      .map<Map<String, dynamic>>((j) => SalesOrderDto.fromJson(j).toSqlMap())
      .toList();

  final details = (data['details'] as List)
      .map<Map<String, dynamic>>(
        (j) => SalesOrderDetailDto.fromJson(j).toSqlMap(),
      )
      .toList();

  final customers = (data['customers'] as List)
      .map<Map<String, dynamic>>((j) => LookupDto.fromJson(j).toSqlMap())
      .toList();

  final reps = (data['reps'] as List)
      .map<Map<String, dynamic>>((j) => LookupDto.fromJson(j).toSqlMap())
      .toList();

  final locations = (data['locations'] as List)
      .map<Map<String, dynamic>>(
        (j) => LocationLookupDto.fromJson(j).toSqlMap(),
      )
      .toList();

  final products = (data['products'] as List)
      .map<Map<String, dynamic>>((j) => ProductMasterDto.fromJson(j).toSqlMap())
      .toList();

  final sites = (data['sites'] as List? ?? [])
      .map<Map<String, dynamic>>((j) => LookupDto.fromJson(j).toSqlMap())
      .toList();

  final lots = (data['lots'] as List? ?? [])
      .map<Map<String, dynamic>>((j) => LotDto.fromJson(j).toSqlMap())
      .toList();

  final eodProcessAudits = (data['eodProcessAudits'] as List? ?? [])
      .map<Map<String, dynamic>>(
        (j) => {
          'id': j['id'],
          'eodDate': j['eodDate'],
          'workOrderNumber': j['workOrderNumber'],
          'triggeredBy': j['triggeredBy'],
          'deviceId': j['deviceId'],
          'createdAt': j['createdAt'],
          'isDeactivated':
              (j['isDeactivated'] == true || j['isDeactivated'] == 1) ? 1 : 0,
        },
      )
      .toList();

  return {
    'orders': orders,
    'details': details,
    'customers': customers,
    'reps': reps,
    'locations': locations,
    'products': products,
    'sites': sites,
    'lots': lots,
    'eodProcessAudits': eodProcessAudits,
  };
}
