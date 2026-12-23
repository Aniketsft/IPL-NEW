import 'package:flutter/foundation.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:intl/intl.dart';
import 'package:enterprise_auth_mobile/core/secure_storage_service.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/local/local_database_helper.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/entities/pricing_result.dart';

/// Helper model to track candidate rule evaluation steps for terminal debugging.
class _CandidateRuleEval {
  final String pli;
  final int priority;
  final int ruleType;
  final String matchKey1;
  final String matchKey2;
  final double basePrice;
  final double discountPct;
  final double discountAmt;
  final String validFrom;
  final String validTo;
  final String status;

  _CandidateRuleEval({
    required this.pli,
    required this.priority,
    required this.ruleType,
    required this.matchKey1,
    required this.matchKey2,
    required this.basePrice,
    required this.discountPct,
    required this.discountAmt,
    this.validFrom = '',
    this.validTo = '',
    required this.status,
  });
}

class PricingEngineService {
  final LocalDatabaseHelper _dbHelper = LocalDatabaseHelper.instance;

  /// Gate verbose 60-line ASCII matrix logging (off by default to prevent debug logcat stalls on tablets).
  static bool verbosePricingLogs = false;

  static int _cachedTodayDayKey = -1;
  static String _cachedTodayStr = '';

  static String _getTodayStr() {
    final now = DateTime.now();
    final dayKey = now.year * 10000 + now.month * 100 + now.day;
    if (dayKey != _cachedTodayDayKey) {
      _cachedTodayDayKey = dayKey;
      _cachedTodayStr = DateFormat('yyyy-MM-dd').format(now);
    }
    return _cachedTodayStr;
  }

  /// In-memory cache of raw candidate X3 rules for a given (customer, sku, siteCode, isFacility).
  /// Candidate rules from SQLite are strictly independent of quantity; quantity brackets
  /// and FOC tiers are evaluated synchronously in memory against these exact X3 rows.
  static final Map<String, List<Map<String, dynamic>>> _candidateRulesCache = {};
  static const int _maxCacheEntries = 200;

  static void _cachePut(String key, List<Map<String, dynamic>> rows) {
    if (_candidateRulesCache.length >= _maxCacheEntries) {
      _candidateRulesCache.remove(_candidateRulesCache.keys.first);
    }
    _candidateRulesCache[key] = rows;
  }

  /// Clears the in-memory candidate rules cache.
  static void clearCache() {
    _candidateRulesCache.clear();
  }

  static int _toInt(dynamic v, [int fallback = 0]) {
    if (v == null) return fallback;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim()) ?? fallback;
  }

  static double _toDouble(dynamic v, [double fallback = 0.0]) {
    if (v == null) return fallback;
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim()) ?? fallback;
  }

  static String _buildCacheKey({
    required bool isFacility,
    required String customerCode,
    required String bcgcod,
    required String tsccod,
    required String customerBpcsho,
    required String sku,
    required String effectiveSite,
  }) {
    if (isFacility) {
      return 'FACILITY|$customerCode|$sku|$effectiveSite|$customerBpcsho';
    }
    return 'COMMERCIAL|$customerCode|$sku|$effectiveSite|$bcgcod|$tsccod|$customerBpcsho';
  }

  /// Evaluates price, discount, and FOC tiers 100% synchronously from the in-memory
  /// candidate-rule cache (< 0.2 ms). Returns `null` on cold cache miss so the caller
  /// can fall back to the async [resolvePrice] method once.
  PricingResult? resolvePriceSyncFromCache({
    required String customerCode,
    required String bcgcod,
    required String tsccod,
    String? bpcsho,
    int? facilityFlag,
    required String sku,
    required double qty,
    String? siteCode,
  }) {
    final String customerBpcsho = (bpcsho ?? '').trim();
    final String effectiveSite = (siteCode ?? '').trim();
    final bool isFacility = (facilityFlag == 2) || (bcgcod.trim().toUpperCase() == 'INTER');
    final String cacheKey = _buildCacheKey(
      isFacility: isFacility,
      customerCode: customerCode,
      bcgcod: bcgcod,
      tsccod: tsccod,
      customerBpcsho: customerBpcsho,
      sku: sku,
      effectiveSite: effectiveSite,
    );

    final cachedRows = _candidateRulesCache[cacheKey];
    if (cachedRows == null) return null;

    final String todayStr = _getTodayStr();
    if (isFacility) {
      return _evaluateFacilityRules(
        cachedRows,
        customerCode: customerCode,
        bcgcod: bcgcod,
        effectiveSite: effectiveSite,
        facilityFlag: facilityFlag,
        sku: sku,
        qty: qty,
        todayStr: todayStr,
      );
    }
    return _evaluateCommercialRules(
      cachedRows,
      customerCode: customerCode,
      bcgcod: bcgcod,
      tsccod: tsccod,
      customerBpcsho: customerBpcsho,
      effectiveSite: effectiveSite,
      facilityFlag: facilityFlag,
      sku: sku,
      qty: qty,
      todayStr: todayStr,
    );
  }

  Future<PricingResult> resolvePrice({
    required String customerCode,
    required String bcgcod,
    required String tsccod,
    String? bpcsho,
    int? facilityFlag,
    required String sku,
    required double qty,
    String? siteCode,
    Database? database,
    bool forceRefresh = false,
  }) async {
    final String todayStr = _getTodayStr();
    final String customerBpcsho = (bpcsho ?? '').trim();
    final String effectiveSite = ((siteCode != null && siteCode.isNotEmpty)
        ? siteCode
        : (await SecureStorageService().getSiteCode() ?? '')).trim();

    // Step 1: Inter-site / Facility Override
    // Condition: If Customer BETFCY_0 == 2 OR BCGCOD == 'INTER'.
    // Action: Bypass standard logic. Query the local matrix strictly for Price List T40.
    final bool isFacility = (facilityFlag == 2) || (bcgcod.trim().toUpperCase() == 'INTER');
    final String cacheKey = _buildCacheKey(
      isFacility: isFacility,
      customerCode: customerCode,
      bcgcod: bcgcod,
      tsccod: tsccod,
      customerBpcsho: customerBpcsho,
      sku: sku,
      effectiveSite: effectiveSite,
    );

    if (isFacility) {
      List<Map<String, dynamic>> t40Results;
      if (!forceRefresh && _candidateRulesCache.containsKey(cacheKey)) {
        t40Results = _candidateRulesCache[cacheKey]!;
      } else {
        final db = database ?? await _dbHelper.database;
        t40Results = await db.rawQuery('''
        WITH cand AS (
          SELECT * FROM ${LocalDatabaseHelper.tablePriceLists} WHERE pliCode = 'T40' AND matchKey2 = ?
          UNION
          SELECT * FROM ${LocalDatabaseHelper.tablePriceLists} WHERE pliCode = 'T40' AND matchKey1 = ?
        )
        SELECT * FROM cand
        WHERE (
            (fld0 = 'FCY' AND fld1 = 'ITMREF' AND (
               matchKey1 = ? OR ? LIKE matchKey1 || '%' OR
               matchKey1 = ? OR ? LIKE matchKey1 || '%'
             ) AND matchKey2 = ?)
            OR (UPPER(TRIM(fld0)) = 'BPCNUM' AND UPPER(TRIM(fld1)) = 'ITMREF' AND (matchKey1 = ? OR ? LIKE matchKey1 || '%') AND matchKey2 = ?)
            OR (fld0 = 'BPCSHO' AND fld1 = 'ITMREF' AND (matchKey1 = ? OR ? LIKE matchKey1 || '%') AND matchKey2 = ?)
            OR (fld0 = 'ITMREF' AND matchKey1 = ?)
          )
        ORDER BY priority ASC, reasonType ASC, basePrice ASC
      ''', [
        sku,
        sku,
        effectiveSite, effectiveSite, customerCode, customerCode, sku,
        customerCode, customerCode, sku,
        customerBpcsho, customerBpcsho, sku,
        sku,
      ]);
        _cachePut(cacheKey, t40Results);
      }

      return _evaluateFacilityRules(
        t40Results,
        customerCode: customerCode,
        bcgcod: bcgcod,
        effectiveSite: effectiveSite,
        facilityFlag: facilityFlag,
        sku: sku,
        qty: qty,
        todayStr: todayStr,
      );
    }

    // Step 2: Pre-Filtering (Eligibility) for Standard Commercial Customers
    List<Map<String, dynamic>> results;
    if (!forceRefresh && _candidateRulesCache.containsKey(cacheKey)) {
      results = _candidateRulesCache[cacheKey]!;
    } else {
      final db = database ?? await _dbHelper.database;
      // Indexed candidate pre-fetch via idx_pl_mk2, idx_pl_mk1, and partial idx_pl_no_fld1
      // avoids full-table scan across encrypted SQLCipher pages while preserving 100% exact rule matching.
      results = await db.rawQuery('''
      WITH cand AS (
        SELECT * FROM ${LocalDatabaseHelper.tablePriceLists} WHERE matchKey2 = ?
        UNION
        SELECT * FROM ${LocalDatabaseHelper.tablePriceLists} WHERE matchKey1 = ?
        UNION
        SELECT * FROM ${LocalDatabaseHelper.tablePriceLists} WHERE fld1 IS NULL OR fld1 = ''
      )
      SELECT * FROM cand
      WHERE pliCode != 'T40'
        AND (
          (UPPER(TRIM(fld0)) = 'BCGCOD' AND UPPER(TRIM(fld1)) = 'ITMREF' AND matchKey1 = ? AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) = 'TSCCOD' AND UPPER(TRIM(fld1)) = 'ITMREF' AND matchKey1 = ? AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) = 'BPCNUM' AND UPPER(TRIM(fld1)) = 'ITMREF' AND (matchKey1 = ? OR ? LIKE matchKey1 || '%') AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) = 'BPCSHO' AND UPPER(TRIM(fld1)) = 'ITMREF' AND (matchKey1 = ? OR matchKey1 = ?) AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) IN ('SALFCY', 'STOFCY', 'FCY') AND UPPER(TRIM(fld1)) = 'ITMREF' AND (matchKey1 = ? OR ? LIKE matchKey1 || '%') AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) = 'ITMREF' AND (fld1 IS NULL OR TRIM(fld1) = '') AND matchKey1 = ?)
          OR (UPPER(TRIM(fld0)) = 'BPCNUM' AND (fld1 IS NULL OR TRIM(fld1) = '') AND (matchKey1 = ? OR ? LIKE matchKey1 || '%'))
          OR (UPPER(TRIM(fld0)) = 'BPCSHO' AND (fld1 IS NULL OR TRIM(fld1) = '') AND (matchKey1 = ? OR matchKey1 = ?))
          OR (UPPER(TRIM(fld0)) IN ('SALFCY', 'STOFCY', 'FCY') AND (fld1 IS NULL OR TRIM(fld1) = '') AND (matchKey1 = ? OR ? LIKE matchKey1 || '%'))
          OR (UPPER(TRIM(fld0)) = 'BCGCOD' AND (fld1 IS NULL OR TRIM(fld1) = '') AND matchKey1 = ?)
          OR (UPPER(TRIM(fld0)) = 'TSCCOD' AND (fld1 IS NULL OR TRIM(fld1) = '') AND matchKey1 = ?)
          OR (UPPER(TRIM(fld0)) = 'ITMREF' AND UPPER(TRIM(fld1)) = 'BCGCOD' AND matchKey1 = ? AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) = 'ITMREF' AND UPPER(TRIM(fld1)) = 'TSCCOD' AND matchKey1 = ? AND matchKey2 = ?)
          OR (UPPER(TRIM(fld0)) = 'ITMREF' AND UPPER(TRIM(fld1)) = 'BPCNUM' AND matchKey1 = ? AND (matchKey2 = ? OR ? LIKE matchKey2 || '%'))
          OR (UPPER(TRIM(fld0)) = 'ITMREF' AND UPPER(TRIM(fld1)) = 'BPCSHO' AND matchKey1 = ? AND (matchKey2 = ? OR matchKey2 = ?))
          OR (UPPER(TRIM(fld0)) = 'ITMREF' AND UPPER(TRIM(fld1)) IN ('SALFCY', 'STOFCY', 'FCY') AND matchKey1 = ? AND (matchKey2 = ? OR ? LIKE matchKey2 || '%'))
        )
      ORDER BY priority ASC, reasonType ASC, basePrice ASC, discountPct DESC, discountAmt DESC
    ''', [
      sku,
      sku,
      bcgcod, sku,
      tsccod, sku,
      customerCode, customerCode, sku,
      customerBpcsho, customerCode, sku,
      effectiveSite, effectiveSite, sku,
      sku,
      customerCode, customerCode,
      customerBpcsho, customerCode,
      effectiveSite, effectiveSite,
      bcgcod,
      tsccod,
      sku, bcgcod,
      sku, tsccod,
      sku, customerCode, customerCode,
      sku, customerBpcsho, customerCode,
      sku, effectiveSite, effectiveSite,
    ]);
      _cachePut(cacheKey, results);
    }

    return _evaluateCommercialRules(
      results,
      customerCode: customerCode,
      bcgcod: bcgcod,
      tsccod: tsccod,
      customerBpcsho: customerBpcsho,
      effectiveSite: effectiveSite,
      facilityFlag: facilityFlag,
      sku: sku,
      qty: qty,
      todayStr: todayStr,
    );
  }

  PricingResult _evaluateFacilityRules(
    List<Map<String, dynamic>> t40Results, {
    required String customerCode,
    required String bcgcod,
    required String effectiveSite,
    required int? facilityFlag,
    required String sku,
    required double qty,
    required String todayStr,
  }) {
      Map<String, dynamic>? winningT40Row;
      PricingResult? facilityResult;

      for (var row in t40Results) {
        final String? validFrom = row['validFrom']?.toString()?.trim();
        final String? validTo = row['validTo']?.toString()?.trim();
        // 1. Date Validity Gate (Primary Filter)
        if (validFrom != null && validFrom.isNotEmpty && validFrom != '1753-01-01' && validFrom != '1900-01-01' && validFrom.compareTo(todayStr) > 0) continue;
        if (validTo != null && validTo.isNotEmpty && validTo != '1753-01-01' && validTo != '1900-01-01' && validTo.compareTo(todayStr) < 0) continue;

        final int isQtyBased = _toInt(row['isQtyBased'], 1);
        final double minQty = _toDouble(row['minQty']);
        final double maxQty = _toDouble(row['maxQty'], 999999.0);
        final double mQty = maxQty <= 0 ? 999999.0 : maxQty;

        if (isQtyBased == 2) {
          if (qty < minQty || qty > mQty) continue;
        }

        final double basePrice = _toDouble(row['basePrice']);
        final double discountPct = _toDouble(row['discountPct']);
        final double discountAmt = _toDouble(row['discountAmt']);
        final int reasonType = _toInt(row['reasonType'], 0);
        final int focType = _toInt(row['focType'], 1);

        bool hasFoc = false;
        String focSku = '';
        double focQuantity = 0.0;

        if (focType == 2 || focType == 3) {
          final double focQtyMin = _toDouble(row['focQtyMin']);
          final double focQtyBkt = _toDouble(row['focQtyBkt'], 1.0);
          final double ruleFocQty = _toDouble(row['focQty']);
          final String ruleFocSku = row['focItmRef']?.toString()?.trim() ?? '';

          final double effectiveMinQty = focQtyMin > 0 ? focQtyMin : focQtyBkt;
          if (effectiveMinQty > 0 && focQtyBkt > 0 && qty >= effectiveMinQty) {
            final double buckets = (qty / focQtyBkt).floorToDouble();
            if (buckets > 0) {
              focQuantity = buckets * (ruleFocQty > 0 ? ruleFocQty : 1.0);
              hasFoc = focQuantity > 0;
              focSku = ruleFocSku.isEmpty ? sku : ruleFocSku;
            }
          }
        }

        if (basePrice > 0) {
          winningT40Row = row;
          facilityResult = PricingResult(
            basePrice: basePrice,
            discountPct: discountPct,
            discountAmt: 0.0,
            discountAmountFlat: discountAmt,
            source: 'T40',
            priceListCode: 'T40',
            reasonType: reasonType,
            hasFoc: hasFoc,
            focItemSku: focSku,
            focQuantity: focQuantity,
          );
          break;
        }
      }

      final finalResult = facilityResult ?? PricingResult.empty();
      if (kDebugMode && verbosePricingLogs) {
        _printFacilityMatrix(
          customerCode: customerCode,
          bcgcod: bcgcod,
          siteCode: effectiveSite,
          facilityFlag: facilityFlag,
          sku: sku,
          qty: qty,
          todayStr: todayStr,
          rawT40Rules: t40Results,
          winningRule: winningT40Row,
          finalResult: finalResult,
        );
      }

      return finalResult;
  }

  PricingResult _evaluateCommercialRules(
    List<Map<String, dynamic>> results, {
    required String customerCode,
    required String bcgcod,
    required String tsccod,
    required String customerBpcsho,
    required String effectiveSite,
    required int? facilityFlag,
    required String sku,
    required double qty,
    required String todayStr,
  }) {
    final bool logMatrix = kDebugMode && verbosePricingLogs;
    final List<_CandidateRuleEval>? candidateLogs = logMatrix ? <_CandidateRuleEval>[] : null;

    if (results.isEmpty) {
      if (logMatrix) {
        _printCommercialMatrix(
          customerCode: customerCode,
          bcgcod: bcgcod,
          tsccod: tsccod,
          bpcsho: customerBpcsho,
          siteCode: effectiveSite,
          facilityFlag: facilityFlag,
          sku: sku,
          qty: qty,
          todayStr: todayStr,
          evaluations: candidateLogs!,
          winningBasePrice: null,
          winningBasePricePriority: null,
          candidateDiscount: null,
          candidateDiscountPriority: null,
          discountProtectionPassed: false,
          finalResult: PricingResult.empty(),
        );
      }
      return PricingResult.empty();
    }

    PricingResult? bestBasePrice;
    int? bestBasePricePriority;
    
    PricingResult? bestDiscount;
    int? bestDiscountPriority;

    bool bestHasFoc = false;
    String bestFocSku = '';
    double bestFocQuantity = 0.0;
    int? bestFocPriority;
    String? bestFocSource;

    double fallbackBasePrice = 0.0;
    for (var r in results) {
      final p = _toDouble(r['basePrice']);
      if (p > 0) {
        fallbackBasePrice = p;
        break;
      }
    }

    for (var row in results) {
      final String pliCode = row['pliCode']?.toString() ?? '';
      final int priority = _toInt(row['priority'], 999);
      final int ruleType = _toInt(row['ruleType'], 0);
      final String matchKey1 = row['matchKey1']?.toString() ?? '';
      final String matchKey2 = row['matchKey2']?.toString() ?? '';

      final double basePrice = _toDouble(row['basePrice']);
      final double discountPct = _toDouble(row['discountPct']);
      final double discountAmt = _toDouble(row['discountAmt']);
      final int reasonType = _toInt(row['reasonType'], 0);
      final int focType = _toInt(row['focType'], 1);

      final String? validFrom = row['validFrom']?.toString()?.trim();
      final String? validTo = row['validTo']?.toString()?.trim();
      // 1. Date Validity Gate (Primary Filter)
      if (validFrom != null && validFrom.isNotEmpty && validFrom != '1753-01-01' && validFrom != '1900-01-01' && validFrom.compareTo(todayStr) > 0) {
        if (candidateLogs != null) {
          candidateLogs.add(_CandidateRuleEval(
            pli: pliCode,
            priority: priority,
            ruleType: ruleType,
            matchKey1: matchKey1,
            matchKey2: matchKey2,
            basePrice: basePrice,
            discountPct: discountPct,
            discountAmt: discountAmt,
            validFrom: validFrom,
            validTo: validTo ?? '',
            status: '[SKIP] Inactive future rule (validFrom: $validFrom > $todayStr)',
          ));
        }
        continue;
      }
      if (validTo != null && validTo.isNotEmpty && validTo != '1753-01-01' && validTo != '1900-01-01' && validTo.compareTo(todayStr) < 0) {
        if (candidateLogs != null) {
          candidateLogs.add(_CandidateRuleEval(
            pli: pliCode,
            priority: priority,
            ruleType: ruleType,
            matchKey1: matchKey1,
            matchKey2: matchKey2,
            basePrice: basePrice,
            discountPct: discountPct,
            discountAmt: discountAmt,
            validFrom: validFrom ?? '',
            validTo: validTo,
            status: '[SKIP] Expired rule (validTo: $validTo < $todayStr)',
          ));
        }
        continue;
      }

      final int isQtyBased = _toInt(row['isQtyBased'], 1);
      final double minQty = _toDouble(row['minQty']);
      final double maxQty = _toDouble(row['maxQty'], 999999.0);
      final double mQty = maxQty <= 0 ? 999999.0 : maxQty;

      if (isQtyBased == 2) {
        if (qty < minQty || qty > mQty) {
          if (candidateLogs != null) {
            candidateLogs.add(_CandidateRuleEval(
              pli: pliCode,
              priority: priority,
              ruleType: ruleType,
              matchKey1: matchKey1,
              matchKey2: matchKey2,
              basePrice: basePrice,
              discountPct: discountPct,
              discountAmt: discountAmt,
              validFrom: validFrom ?? '',
              validTo: validTo ?? '',
              status: '[SKIP] Qty $qty outside bracket [$minQty - $mQty]',
            ));
          }
          continue;
        }
      }

      bool hasFoc = false;
      String focSku = '';
      double focQuantity = 0.0;

      // FOC Logic (Step 6 / FOCPRO_0 = 2 or 3)
      if (focType == 2 || focType == 3) {
        final double focQtyMin = _toDouble(row['focQtyMin']);
        final double focQtyBkt = _toDouble(row['focQtyBkt'], 1.0);
        final double focAmtMin = _toDouble(row['focAmtMin']);
        final double focAmtBkt = _toDouble(row['focAmtBkt'], 1.0);
        final double ruleFocQty = _toDouble(row['focQty']);
        final String ruleFocSku = row['focItmRef']?.toString()?.trim() ?? '';

        bool criteriaMet = false;
        double buckets = 0;

        final double effectiveMinQty = focQtyMin > 0 ? focQtyMin : focQtyBkt;
        if (effectiveMinQty > 0 && focQtyBkt > 0 && qty >= effectiveMinQty) {
          criteriaMet = true;
          buckets = (qty / focQtyBkt).floorToDouble();
        }
        
        // Amount-based FOC implementation (FOCAMTMIN_0 / FOCAMTBKT_0)
        final double effectiveBasePrice = basePrice > 0 ? basePrice : (bestBasePrice?.basePrice ?? fallbackBasePrice);
        final double lineAmount = qty * effectiveBasePrice; 
        final double effectiveMinAmt = focAmtMin > 0 ? focAmtMin : focAmtBkt;
        if (!criteriaMet && effectiveMinAmt > 0 && focAmtBkt > 0 && lineAmount >= effectiveMinAmt) {
          criteriaMet = true;
          buckets = (lineAmount / focAmtBkt).floorToDouble();
        }

        if (criteriaMet && buckets > 0) {
          focQuantity = buckets * (ruleFocQty > 0 ? ruleFocQty : 1.0);
          hasFoc = focQuantity > 0;
          focSku = ruleFocSku.isEmpty ? sku : ruleFocSku;
        }
      }

      if (hasFoc && focQuantity > 0) {
        if (bestFocPriority == null || priority < bestFocPriority! || (priority == bestFocPriority! && focQuantity > bestFocQuantity)) {
          bestHasFoc = true;
          bestFocSku = focSku;
          bestFocQuantity = focQuantity;
          bestFocPriority = priority;
          bestFocSource = pliCode;
        }
      }

      // X3 PRIPRO_0 evaluation: 2 = Value (Price), 1 = No (Discount)
      final bool isPriceRule = (ruleType == 2) || (ruleType == 0 && basePrice > 0);
      final bool isDiscountRule = (ruleType == 1) || (ruleType == 0 && basePrice == 0 && (discountPct > 0 || discountAmt > 0 || hasFoc));

      final List<String>? matchStatuses = logMatrix ? <String>[] : null;

      // 1. Evaluate Base Price (PRIPRO = 2)
      if (isPriceRule && basePrice > 0) {
        if (bestBasePrice == null) {
          bestBasePricePriority = priority;
          bestBasePrice = PricingResult(
            basePrice: basePrice,
            discountPct: discountPct,
            discountAmt: 0.0,
            discountAmountFlat: discountAmt,
            source: pliCode,
            priceListCode: pliCode,
            reasonType: reasonType,
            hasFoc: hasFoc,
            focItemSku: focSku,
            focQuantity: focQuantity,
          );
          matchStatuses?.add('[WINNING BASE] Rs ${basePrice.toStringAsFixed(2)} (Prio: $priority)');
        } else if (priority == bestBasePricePriority) {
          // Priority Tie-breaker for Price: Pick the minimum price
          if (basePrice < bestBasePrice.basePrice) {
            bestBasePrice = PricingResult(
              basePrice: basePrice,
              discountPct: discountPct,
              discountAmt: 0.0,
              discountAmountFlat: discountAmt,
              source: pliCode,
              priceListCode: pliCode,
              reasonType: reasonType,
              hasFoc: hasFoc,
              focItemSku: focSku,
              focQuantity: focQuantity,
            );
            matchStatuses?.add('[WINNING BASE] Min-price tie-break won (Rs ${basePrice.toStringAsFixed(2)} < Rs ${bestBasePrice.basePrice.toStringAsFixed(2)})');
          } else {
            matchStatuses?.add('[SKIP BASE] Equal prio ($priority) but higher/equal price');
          }
        } else {
          matchStatuses?.add('[SKIP BASE] Lower prio ($priority > $bestBasePricePriority)');
        }
      }

      // 2. Evaluate Discount (PRIPRO = 1 or standalone promotion)
      if (isDiscountRule || discountPct > 0 || discountAmt > 0 || hasFoc) {
        // Only consider if not already using this exact rule as base price
        if (bestBasePrice == null || bestBasePrice.priceListCode != pliCode || basePrice == 0) {
          if (bestDiscount == null) {
            bestDiscountPriority = priority;
            bestDiscount = PricingResult(
              basePrice: 0.0,
              discountPct: discountPct,
              discountAmt: 0.0,
              discountAmountFlat: discountAmt,
              source: pliCode,
              priceListCode: pliCode,
              reasonType: reasonType,
              hasFoc: hasFoc,
              focItemSku: focSku,
              focQuantity: focQuantity,
            );
            matchStatuses?.add('[CANDIDATE DISC] ${discountPct > 0 ? '$discountPct%' : 'Rs $discountAmt'}${hasFoc ? ' + FOC' : ''} (Prio: $priority)');
          } else if (priority == bestDiscountPriority) {
            // Priority Tie-breaker for Discount: Pick the highest discount
            final double currentBestMaxDisc = bestDiscount.discountPct > 0 ? bestDiscount.discountPct : bestDiscount.discountAmountFlat;
            final double thisMaxDisc = discountPct > 0 ? discountPct : discountAmt;
            if (thisMaxDisc > currentBestMaxDisc) {
              bestDiscount = PricingResult(
                basePrice: 0.0,
                discountPct: discountPct,
                discountAmt: 0.0,
                discountAmountFlat: discountAmt,
                source: pliCode,
                priceListCode: pliCode,
                reasonType: reasonType,
                hasFoc: hasFoc,
                focItemSku: focSku,
                focQuantity: focQuantity,
              );
              matchStatuses?.add('[CANDIDATE DISC] Max-discount tie-break won');
            } else {
              matchStatuses?.add('[SKIP DISC] Equal prio ($priority) but lower discount');
            }
          } else if (bestDiscountPriority != null && priority > bestDiscountPriority) {
            matchStatuses?.add('[SKIP DISC] Lower prio ($priority > $bestDiscountPriority)');
          }
        }
      }

      if (candidateLogs != null) {
        candidateLogs.add(_CandidateRuleEval(
          pli: pliCode,
          priority: priority,
          ruleType: ruleType,
          matchKey1: matchKey1,
          matchKey2: matchKey2,
          basePrice: basePrice,
          discountPct: discountPct,
          discountAmt: discountAmt,
          validFrom: validFrom ?? '',
          validTo: validTo ?? '',
          status: (matchStatuses == null || matchStatuses.isEmpty) ? '[EVALUATED]' : matchStatuses.join(' | '),
        ));
      }
    }

    // A valid base price is mandatory (discount-only matches without a base price cannot form an invoice line).
    if (bestBasePrice == null) {
      if (logMatrix) {
        _printCommercialMatrix(
          customerCode: customerCode,
          bcgcod: bcgcod,
          tsccod: tsccod,
          bpcsho: customerBpcsho,
          siteCode: effectiveSite,
          facilityFlag: facilityFlag,
          sku: sku,
          qty: qty,
          todayStr: todayStr,
          evaluations: candidateLogs!,
          winningBasePrice: null,
          winningBasePricePriority: null,
          candidateDiscount: null,
          candidateDiscountPriority: null,
          discountProtectionPassed: false,
          finalResult: PricingResult.empty(),
        );
      }
      return PricingResult.empty();
    }

    double finalBasePrice = bestBasePrice.basePrice;
    double finalDiscPct = bestBasePrice.discountPct;
    double finalDiscAmt = bestBasePrice.discountAmountFlat;
    String finalSource = bestBasePrice.source;
    String finalPliCode = bestBasePrice.priceListCode;
    int finalReasonType = bestBasePrice.reasonType;
    
    bool finalHasFoc = bestBasePrice.hasFoc;
    String finalFocSku = bestBasePrice.focItemSku;
    double finalFocQty = bestBasePrice.focQuantity;
    bool discountProtectionPassed = false;

    // Apply discount protection: Discount priority must be <= Winning Base Price priority
    if (bestDiscount != null && bestDiscountPriority != null && bestBasePricePriority != null) {
       if (bestDiscountPriority <= bestBasePricePriority) {
          discountProtectionPassed = true;
          if (bestDiscount.discountPct > 0) finalDiscPct = bestDiscount.discountPct;
          if (bestDiscount.discountAmountFlat > 0) finalDiscAmt = bestDiscount.discountAmountFlat;
          if (bestDiscount.hasFoc && !finalHasFoc) {
             finalHasFoc = true;
             finalFocSku = bestDiscount.focItemSku;
             finalFocQty = bestDiscount.focQuantity;
          }
          if (bestDiscount.source != finalSource) {
             finalSource = "$finalSource & ${bestDiscount.source}";
          }
       }
    }

    // Apply FOC independently: FOC is an earned promotion and is never suppressed by commercial discount protection
    if (bestHasFoc && bestFocQuantity > 0) {
      finalHasFoc = true;
      finalFocSku = bestFocSku;
      finalFocQty = bestFocQuantity;
      if (bestFocSource != null && !finalSource.contains(bestFocSource!)) {
        finalSource = "$finalSource & ${bestFocSource!} [FOC]";
      }
    } else if (bestBasePrice.hasFoc) {
      finalHasFoc = true;
      finalFocSku = bestBasePrice.focItemSku;
      finalFocQty = bestBasePrice.focQuantity;
    } else if (bestDiscount != null && bestDiscount.hasFoc) {
      finalHasFoc = true;
      finalFocSku = bestDiscount.focItemSku;
      finalFocQty = bestDiscount.focQuantity;
    }

    final finalResult = PricingResult(
      basePrice: finalBasePrice,
      discountPct: finalDiscPct,
      discountAmt: 0.0,
      discountAmountFlat: finalDiscAmt,
      source: finalSource,
      priceListCode: finalPliCode,
      reasonType: finalReasonType,
      hasFoc: finalHasFoc,
      focItemSku: finalFocSku,
      focQuantity: finalFocQty,
    );

    if (logMatrix) {
      _printCommercialMatrix(
        customerCode: customerCode,
        bcgcod: bcgcod,
        tsccod: tsccod,
        bpcsho: customerBpcsho,
        siteCode: effectiveSite,
        facilityFlag: facilityFlag,
        sku: sku,
        qty: qty,
        todayStr: todayStr,
        evaluations: candidateLogs!,
        winningBasePrice: bestBasePrice,
        winningBasePricePriority: bestBasePricePriority,
        candidateDiscount: bestDiscount,
        candidateDiscountPriority: bestDiscountPriority,
        discountProtectionPassed: discountProtectionPassed,
        finalResult: finalResult,
      );
    }

    return finalResult;
  }

  void _printFacilityMatrix({
    required String customerCode,
    required String bcgcod,
    String? siteCode,
    required int? facilityFlag,
    required String sku,
    required double qty,
    required String todayStr,
    required List<Map<String, dynamic>> rawT40Rules,
    required Map<String, dynamic>? winningRule,
    required PricingResult finalResult,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('');
    buffer.writeln('========================================================================================================');
    buffer.writeln('                      [SAGE X3 PRICING ENGINE - CALCULATION MATRIX]');
    buffer.writeln('========================================================================================================');
    buffer.writeln(' CUSTOMER CONTEXT (INTER-SITE / FACILITY TRANSFER):');
    buffer.writeln('   * Customer Code : $customerCode');
    buffer.writeln('   * Category (BCG): $bcgcod');
    buffer.writeln('   * Site Code     : ${(siteCode != null && siteCode.isNotEmpty) ? siteCode : "(None)"}');
    buffer.writeln('   * Facility Flag : ${facilityFlag ?? 1} (BETFCY = 2 or BCGCOD = INTER -> Bypass standard pricing)');
    buffer.writeln(' ITEM CONTEXT:');
    buffer.writeln('   * SKU (ITMREF)  : $sku');
    buffer.writeln('   * Order Qty     : $qty');
    buffer.writeln('   * Evaluation Dt : $todayStr');
    buffer.writeln('');
    buffer.writeln(' FACILITY RESOLUTION (STRICT T40 SEARCH):');
    if (winningRule != null) {
      final prio = winningRule['priority'];
      final bp = (winningRule['basePrice'] as num?)?.toDouble() ?? 0.0;
      final dp = (winningRule['discountPct'] as num?)?.toDouble() ?? 0.0;
      buffer.writeln('   * Matched T40 Rule    : PLI=T40 | Priority=$prio | BasePrice=Rs ${bp.toStringAsFixed(2)} | Disc=${dp.toStringAsFixed(1)}% | Status=[WINNING RULE]');
    } else {
      buffer.writeln('   * Matched T40 Rule    : NONE (No active/valid T40 price found for facility transfer)');
    }
    buffer.writeln('');
    buffer.writeln(' FINAL SELECTED OUTCOME:');
    buffer.writeln('   * Selected Price Code : ${finalResult.priceListCode.isEmpty ? "(None)" : finalResult.priceListCode}');
    buffer.writeln('   * Source Trace        : ${finalResult.source.isEmpty ? "(None)" : finalResult.source}');
    buffer.writeln('   * Base Unit Price     : Rs ${finalResult.basePrice.toStringAsFixed(2)}');
    buffer.writeln('   * Final Net Unit Price: Rs ${finalResult.basePrice.toStringAsFixed(2)} / unit');
    buffer.writeln('========================================================================================================');
    debugPrint(buffer.toString());
  }

  void _printCommercialMatrix({
    required String customerCode,
    required String bcgcod,
    required String tsccod,
    String? bpcsho,
    String? siteCode,
    required int? facilityFlag,
    required String sku,
    required double qty,
    required String todayStr,
    required List<_CandidateRuleEval> evaluations,
    required PricingResult? winningBasePrice,
    required int? winningBasePricePriority,
    required PricingResult? candidateDiscount,
    required int? candidateDiscountPriority,
    required bool discountProtectionPassed,
    required PricingResult finalResult,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('');
    buffer.writeln('========================================================================================================');
    buffer.writeln('                      [SAGE X3 PRICING ENGINE - CALCULATION MATRIX]');
    buffer.writeln('========================================================================================================');
    buffer.writeln(' CUSTOMER CONTEXT:');
    buffer.writeln('   * Customer Code : $customerCode');
    buffer.writeln('   * Category (BCG): $bcgcod');
    buffer.writeln('   * Stat Group    : ${tsccod.isEmpty ? "(None)" : tsccod}');
    buffer.writeln('   * Short/Group   : ${(bpcsho != null && bpcsho.isNotEmpty) ? bpcsho : "(None)"} (BPCSHO)');
    buffer.writeln('   * Site Code     : ${(siteCode != null && siteCode.isNotEmpty) ? siteCode : "(None)"}');
    buffer.writeln('   * Facility Flag : ${facilityFlag ?? 1} (Standard Commercial)');
    buffer.writeln(' ITEM CONTEXT:');
    buffer.writeln('   * SKU (ITMREF)  : $sku');
    buffer.writeln('   * Order Qty     : $qty');
    buffer.writeln('   * Evaluation Dt : $todayStr');
    buffer.writeln('');
    buffer.writeln(' CANDIDATE RULES EVALUATION:');
    buffer.writeln(' | PLI       | PRIO | TYPE | MATCH_KEY1           | MATCH_KEY2      | BASE_PRICE | DISC_% | DISC_AMT | VALID_FROM | VALID_TO   | EVALUATION STATUS');
    buffer.writeln(' |-----------|------|------|----------------------|-----------------|------------|--------|----------|------------|------------|----------------------------------------');
    
    if (evaluations.isEmpty) {
      buffer.writeln(' | (No eligible candidate rules returned from local database query)                                     |');
    } else {
      for (final ev in evaluations) {
        final pli = ev.pli.padRight(9);
        final prio = ev.priority.toString().padLeft(4);
        final type = (ev.ruleType == 2 ? 'PRICE' : (ev.ruleType == 1 ? 'DISC' : 'ANY')).padRight(4);
        final k1 = ev.matchKey1.padRight(20);
        final k2 = (ev.matchKey2.isEmpty ? '-' : ev.matchKey2).padRight(15);
        final bp = ev.basePrice.toStringAsFixed(2).padLeft(10);
        final dp = '${ev.discountPct.toStringAsFixed(1)}%'.padLeft(6);
        final da = ev.discountAmt.toStringAsFixed(2).padLeft(8);
        final vf = (ev.validFrom.isEmpty || ev.validFrom == '1753-01-01' || ev.validFrom == '1900-01-01' ? '          ' : ev.validFrom).padRight(10);
        final vt = (ev.validTo.isEmpty || ev.validTo == '1753-01-01' || ev.validTo == '1900-01-01' ? '(open)    ' : ev.validTo).padRight(10);
        buffer.writeln(' | $pli | $prio | $type | $k1 | $k2 | $bp | $dp | $da | $vf | $vt | ${ev.status}');
      }
    }

    buffer.writeln('');
    buffer.writeln(' PRECEDENCE RESOLUTION:');
    if (winningBasePrice != null) {
      buffer.writeln('   * Winning Base Price : ${winningBasePrice.priceListCode} (Price: Rs ${winningBasePrice.basePrice.toStringAsFixed(2)}, Priority: $winningBasePricePriority)');
    } else {
      buffer.writeln('   * Winning Base Price : NONE');
    }

    if (candidateDiscount != null && candidateDiscountPriority != null && winningBasePricePriority != null) {
      final discDesc = candidateDiscount.discountPct > 0
          ? '${candidateDiscount.discountPct.toStringAsFixed(1)}%'
          : 'Rs ${candidateDiscount.discountAmountFlat.toStringAsFixed(2)}';
      if (discountProtectionPassed) {
        buffer.writeln('   * Applied Discount   : ${candidateDiscount.priceListCode} ($discDesc) [PROTECTION PASSED: Prio $candidateDiscountPriority <= $winningBasePricePriority]');
      } else {
        buffer.writeln('   * Applied Discount   : REJECTED ${candidateDiscount.priceListCode} ($discDesc) [BLOCKED: Prio $candidateDiscountPriority > Winning Prio $winningBasePricePriority]');
      }
    } else if (winningBasePrice != null && winningBasePrice.discountPct > 0) {
      buffer.writeln('   * Applied Discount   : Inherited from ${winningBasePrice.priceListCode} (${winningBasePrice.discountPct.toStringAsFixed(1)}%)');
    } else {
      buffer.writeln('   * Applied Discount   : None');
    }

    if (finalResult.hasFoc) {
      buffer.writeln('   * FOC Awarded        : YES -> ${finalResult.focQuantity.toStringAsFixed(1)} x SKU: ${finalResult.focItemSku}');
    } else {
      buffer.writeln('   * FOC Awarded        : None');
    }

    buffer.writeln('');
    buffer.writeln(' FINAL SELECTED OUTCOME:');
    buffer.writeln('   * Selected Price Code : ${finalResult.priceListCode.isEmpty ? "(None)" : finalResult.priceListCode}');
    buffer.writeln('   * Source Trace        : ${finalResult.source.isEmpty ? "(None)" : finalResult.source}');
    buffer.writeln('   * Base Unit Price     : Rs ${finalResult.basePrice.toStringAsFixed(2)}');
    buffer.writeln('   * Discount            : ${finalResult.discountPct.toStringAsFixed(1)}% (Rs ${finalResult.discountAmountFlat.toStringAsFixed(2)})');
    
    double netPrice = finalResult.basePrice;
    if (finalResult.discountPct > 0) {
      netPrice = netPrice * (1.0 - (finalResult.discountPct / 100.0));
    }
    if (finalResult.discountAmountFlat > 0) {
      netPrice = (netPrice - finalResult.discountAmountFlat).clamp(0.0, double.infinity);
    }
    buffer.writeln('   * Final Net Unit Price: Rs ${netPrice.toStringAsFixed(2)} / unit');
    buffer.writeln('========================================================================================================');
    debugPrint(buffer.toString());
  }
}
