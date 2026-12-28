import 'package:intl/intl.dart';
import '../../../../core/services/device_info_service.dart';
import '../../data/local/local_database_helper.dart';

class ZgasDeviceLine {
  final String sourceTable; // SI_PAYMENT | CREDIT_NOTE_REFUND | OPEN_INVOICE_PAYMENT
  final String localPaymentId;
  final String documentType; // INVOICE | CREDIT_NOTE | OPEN_INVOICE_COLLECTION
  final String documentId;
  final String x3InvoiceDocumentId;
  final String customerCode;
  final String customerName;
  final String paymentMethod;
  final double amount;
  final String currency;
  final String financialSite;
  final String chequeNumber;
  final String qrTransactionRef;
  final String? blockedReason;

  const ZgasDeviceLine({
    required this.sourceTable,
    required this.localPaymentId,
    required this.documentType,
    required this.documentId,
    required this.x3InvoiceDocumentId,
    required this.customerCode,
    required this.customerName,
    required this.paymentMethod,
    required this.amount,
    this.currency = 'MUR',
    required this.financialSite,
    this.chequeNumber = '',
    this.qrTransactionRef = '',
    this.blockedReason,
  });

  bool get isBlocked => blockedReason != null && blockedReason!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'sourceTable': sourceTable,
        'localPaymentId': localPaymentId,
        'documentType': documentType,
        'documentId': documentId,
        'x3InvoiceDocumentId': x3InvoiceDocumentId,
        'customerCode': customerCode,
        'customerName': customerName,
        'paymentMethod': paymentMethod,
        'amount': double.parse(amount.toStringAsFixed(2)),
        'chequeNumber': chequeNumber.isNotEmpty ? chequeNumber : null,
        'qrTransactionRef': qrTransactionRef.isNotEmpty ? qrTransactionRef : null,
      };
}

class ZgasDeviceBatch {
  final String transactionType; // INVOICE_RECEIPT | OPEN_INVOICE_COLLECTION | CREDIT_NOTE_REFUND
  final String financialSite;
  final String currency;
  final String clientBatchKey;
  final List<ZgasDeviceLine> lines;
  final String previewIFile;

  const ZgasDeviceBatch({
    required this.transactionType,
    required this.financialSite,
    required this.currency,
    required this.clientBatchKey,
    required this.lines,
    required this.previewIFile,
  });

  double get totalAmount =>
      double.parse(lines.fold<double>(0.0, (sum, l) => sum + l.amount).toStringAsFixed(2));

  String get displayTitle {
    switch (transactionType.toUpperCase()) {
      case 'INVOICE_RECEIPT':
        return 'Invoice Receipts';
      case 'OPEN_INVOICE_COLLECTION':
        return 'Open-Invoice Collections';
      case 'CREDIT_NOTE_REFUND':
        return 'Cash / Cheque Refunds';
      default:
        return transactionType;
    }
  }

  Map<String, dynamic> toJson() => {
        'transactionType': transactionType,
        'financialSite': financialSite,
        'currency': currency,
        'clientBatchKey': clientBatchKey,
        'lines': lines.map((l) => l.toJson()).toList(),
      };
}

class ZgasLocalPreviewResult {
  final String eodDate;
  final String deviceId;
  final List<ZgasDeviceBatch> readyBatches;
  final List<ZgasDeviceLine> blockedLines;

  const ZgasLocalPreviewResult({
    required this.eodDate,
    required this.deviceId,
    required this.readyBatches,
    required this.blockedLines,
  });

  int get readyLineCount => readyBatches.fold<int>(0, (s, b) => s + b.lines.length);
  double get readyTotalAmount =>
      double.parse(readyBatches.fold<double>(0.0, (s, b) => s + b.totalAmount).toStringAsFixed(2));
  double get blockedTotalAmount =>
      double.parse(blockedLines.fold<double>(0.0, (s, l) => s + l.amount).toStringAsFixed(2));
}

/// Builds per-device ZGAS batches & preview I_FILE templates directly from local SQLite.
/// Enforces the hard X3 gate: payments/refunds for Invoices, Credit Notes, and Returns
/// are ONLY eligible when their parent document has successfully integrated in Sage X3
/// (`isSynced = 1` and non-empty `x3DocumentId`).
class ZgasBatchBuilderService {
  final LocalDatabaseHelper _dbHelper;

  ZgasBatchBuilderService({LocalDatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? LocalDatabaseHelper.instance;

  static String _normalizeMethod(String raw) {
    final m = raw.trim().toUpperCase();
    if (m == 'CASH' || m == 'CSH') return 'CASH';
    if (m == 'CHEQUE' || m == 'CHQ') return 'CHEQUE';
    if (m == 'JUICE') return 'JUICE';
    if (m == 'BLINK') return 'BLINK';
    if (m == 'MYT MONEY' || m == 'MYTMONEY') return 'MYT MONEY';
    if (m == 'BANK_TRANSFER' || m == 'BTR' || m == 'QR' || m == 'QR CODE' || m == 'CARD' || m == 'ONLINE') {
      return 'BANK_TRANSFER';
    }
    return m;
  }

  static String _normalizeYyyyMmDd(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 8) return digits.substring(0, 8);
    final dt = DateTime.tryParse(raw);
    if (dt != null) return DateFormat('yyyyMMdd').format(dt);
    return '';
  }

  static String _buildPreviewIFile({
    required String transactionType,
    required String financialSite,
    required String currency,
    required String eodDate,
    required List<ZgasDeviceLine> lines,
  }) {
    final isRefund = transactionType == 'CREDIT_NOTE_REFUND';
    final catShort = isRefund
        ? 'REF'
        : (transactionType == 'OPEN_INVOICE_COLLECTION' ? 'COLL' : 'INV');
    final buf = StringBuffer();
    buf.write('G;{TYP};;$financialSite;{JOU};$eodDate;EOD $catShort;$currency|');

    final Map<String, double> methodTotals = {};
    final Map<String, int> methodCounts = {};
    for (final l in lines) {
      methodTotals[l.paymentMethod] = (methodTotals[l.paymentMethod] ?? 0.0) + l.amount;
      methodCounts[l.paymentMethod] = (methodCounts[l.paymentMethod] ?? 0) + 1;
    }

    int lineNo = 1;
    if (!isRefund) {
      for (final entry in methodTotals.entries) {
        final cnt = methodCounts[entry.key] ?? 1;
        buf.write('D;$lineNo;{LEDTYP};$financialSite;;{GL_${entry.key}};;EOD ${entry.key} $catShort ${cnt} TXNS;1;${entry.value.toStringAsFixed(2)}|');
        lineNo++;
      }
      for (final l in lines) {
        buf.write('D;$lineNo;{LEDTYP};$financialSite;{SAC};{AR_ACC};${l.customerCode};$catShort ${l.x3InvoiceDocumentId};-1;${l.amount.toStringAsFixed(2)}|');
        lineNo++;
      }
    } else {
      for (final l in lines) {
        buf.write('D;$lineNo;{LEDTYP};$financialSite;{SAC};{AR_ACC};${l.customerCode};REF ${l.x3InvoiceDocumentId};1;${l.amount.toStringAsFixed(2)}|');
        lineNo++;
      }
      for (final entry in methodTotals.entries) {
        final cnt = methodCounts[entry.key] ?? 1;
        buf.write('D;$lineNo;{LEDTYP};$financialSite;;{GL_${entry.key}};;EOD ${entry.key} REF ${cnt} TXNS;-1;${entry.value.toStringAsFixed(2)}|');
        lineNo++;
      }
    }
    buf.write('END');
    return buf.toString();
  }

  Future<ZgasLocalPreviewResult> buildForDate(DateTime date) async {
    final eodDate = DateFormat('yyyyMMdd').format(date);
    final deviceId = DeviceInfoService.instance.deviceId;
    final defaultSite = DeviceInfoService.instance.resolveEffectiveSiteCode();
    final db = await _dbHelper.database;

    final List<ZgasDeviceLine> readyLines = [];
    final List<ZgasDeviceLine> blockedLines = [];

    // 1. Invoice Receipts (tbl_si_payments JOIN tbl_si_invoices)
    try {
      final invRows = await db.rawQuery('''
        SELECT
          P.paymentId,
          P.invoiceId,
          P.method,
          P.amount,
          P.chequeNumber,
          P.qrTransactionRef,
          COALESCE(P.salesSite, I.salesSite, '') AS salesSite,
          COALESCE(P.customerCode, I.customerCode, '') AS customerCode,
          COALESCE(I.customerName, '') AS customerName,
          COALESCE(P.createdAt, I.createdAt, '') AS createdAt,
          COALESCE(I.isSynced, 0) AS parentIsSynced,
          COALESCE(I.x3DocumentId, '') AS parentX3DocId
        FROM ${LocalDatabaseHelper.tableSiPayments} P
        INNER JOIN ${LocalDatabaseHelper.tableSiInvoices} I ON P.invoiceId = I.invoiceId
        WHERE UPPER(COALESCE(P.method, '')) != 'CREDIT'
          AND COALESCE(P.amount, 0) > 0
          AND COALESCE(I.isReversed, 0) = 0
          AND COALESCE(P.isPostedToX3, 0) = 0
      ''');

      for (final r in invRows) {
        if (_normalizeYyyyMmDd(r['createdAt']?.toString()) != eodDate) continue;
        final method = _normalizeMethod(r['method']?.toString() ?? '');
        if (method == 'CREDIT' || method.isEmpty) continue;
        final parentSynced = ((r['parentIsSynced'] as num?)?.toInt() ?? 0) == 1;
        final parentX3 = (r['parentX3DocId'] ?? '').toString().trim();
        final rawSite = (r['salesSite'] ?? '').toString().trim();
        final finSite = await _dbHelper.getFinancialSiteForSalesSite(rawSite.isNotEmpty ? rawSite : defaultSite);

        final line = ZgasDeviceLine(
          sourceTable: 'SI_PAYMENT',
          localPaymentId: (r['paymentId'] ?? '').toString(),
          documentType: 'INVOICE',
          documentId: (r['invoiceId'] ?? '').toString(),
          x3InvoiceDocumentId: parentX3,
          customerCode: (r['customerCode'] ?? '').toString(),
          customerName: (r['customerName'] ?? '').toString(),
          paymentMethod: method,
          amount: (r['amount'] as num?)?.toDouble() ?? 0.0,
          financialSite: finSite,
          chequeNumber: (r['chequeNumber'] ?? '').toString(),
          qrTransactionRef: (r['qrTransactionRef'] ?? '').toString(),
          blockedReason: (!parentSynced || parentX3.isEmpty)
              ? 'Invoice not yet integrated into Sage X3'
              : null,
        );
        if (line.isBlocked) {
          blockedLines.add(line);
        } else {
          readyLines.add(line);
        }
      }
    } catch (_) {}

    // 2. Credit Note & Return Refunds (tbl_si_credit_note_refunds JOIN tbl_si_credit_notes)
    try {
      final crnRows = await db.rawQuery('''
        SELECT
          R.refundId,
          R.creditNoteId,
          R.method,
          R.amount,
          R.chequeNumber,
          COALESCE(R.salesSite, CN.salesSite, '') AS salesSite,
          COALESCE(R.customerCode, CN.customerCode, '') AS customerCode,
          COALESCE(CN.customerName, '') AS customerName,
          COALESCE(R.createdAt, CN.createdAt, '') AS createdAt,
          COALESCE(CN.isSynced, 0) AS parentIsSynced,
          COALESCE(CN.x3DocumentId, '') AS parentX3DocId
        FROM ${LocalDatabaseHelper.tableSiCreditNoteRefunds} R
        INNER JOIN ${LocalDatabaseHelper.tableSiCreditNotes} CN ON R.creditNoteId = CN.creditNoteId
        WHERE UPPER(COALESCE(R.method, '')) IN ('CASH', 'CHEQUE', 'CSH', 'CHQ')
          AND COALESCE(R.amount, 0) > 0
          AND COALESCE(R.isPostedToX3, 0) = 0
      ''');

      for (final r in crnRows) {
        if (_normalizeYyyyMmDd(r['createdAt']?.toString()) != eodDate) continue;
        final method = _normalizeMethod(r['method']?.toString() ?? '');
        final parentSynced = ((r['parentIsSynced'] as num?)?.toInt() ?? 0) == 1;
        final parentX3 = (r['parentX3DocId'] ?? '').toString().trim();
        final rawSite = (r['salesSite'] ?? '').toString().trim();
        final finSite = await _dbHelper.getFinancialSiteForSalesSite(rawSite.isNotEmpty ? rawSite : defaultSite);

        final line = ZgasDeviceLine(
          sourceTable: 'CREDIT_NOTE_REFUND',
          localPaymentId: (r['refundId'] ?? '').toString(),
          documentType: 'CREDIT_NOTE',
          documentId: (r['creditNoteId'] ?? '').toString(),
          x3InvoiceDocumentId: parentX3,
          customerCode: (r['customerCode'] ?? '').toString(),
          customerName: (r['customerName'] ?? '').toString(),
          paymentMethod: method,
          amount: (r['amount'] as num?)?.toDouble() ?? 0.0,
          financialSite: finSite,
          chequeNumber: (r['chequeNumber'] ?? '').toString(),
          blockedReason: (!parentSynced || parentX3.isEmpty)
              ? 'Credit note / return not yet integrated into Sage X3'
              : null,
        );
        if (line.isBlocked) {
          blockedLines.add(line);
        } else {
          readyLines.add(line);
        }
      }
    } catch (_) {}

    // 3. Open Invoice Collections (tbl_si_open_invoice_payments)
    try {
      final colRows = await db.query(
        LocalDatabaseHelper.tableSiOpenInvoicePayments,
        where: 'COALESCE(isPostedToX3, 0) = 0 AND COALESCE(amount, 0) > 0',
      );

      for (final r in colRows) {
        if (_normalizeYyyyMmDd(r['createdAt']?.toString()) != eodDate) continue;
        final method = _normalizeMethod(r['paymentMethod']?.toString() ?? '');
        if (method == 'CREDIT' || method == 'CN_OFFSET' || method.isEmpty) continue;
        final docNo = (r['documentNo'] ?? '').toString().trim();
        final rawSite = (r['siteCode'] ?? '').toString().trim();
        final finSite = await _dbHelper.getFinancialSiteForSalesSite(rawSite.isNotEmpty ? rawSite : defaultSite);

        final line = ZgasDeviceLine(
          sourceTable: 'OPEN_INVOICE_PAYMENT',
          localPaymentId: (r['paymentId'] ?? '').toString(),
          documentType: 'OPEN_INVOICE_COLLECTION',
          documentId: docNo,
          x3InvoiceDocumentId: docNo,
          customerCode: (r['customerNo'] ?? '').toString(),
          customerName: '',
          paymentMethod: method,
          amount: (r['amount'] as num?)?.toDouble() ?? 0.0,
          financialSite: finSite,
          chequeNumber: (r['chequeNumber'] ?? '').toString(),
          qrTransactionRef: (r['qrTransactionRef'] ?? '').toString(),
          blockedReason: docNo.isEmpty ? 'Missing Sage X3 invoice reference' : null,
        );
        if (line.isBlocked) {
          blockedLines.add(line);
        } else {
          readyLines.add(line);
        }
      }
    } catch (_) {}

    // Group ready lines into 1 batch per (transactionType, financialSite, currency)
    final Map<String, List<ZgasDeviceLine>> grouped = {};
    for (final l in readyLines) {
      final txType = l.documentType == 'CREDIT_NOTE'
          ? 'CREDIT_NOTE_REFUND'
          : (l.documentType == 'OPEN_INVOICE_COLLECTION'
              ? 'OPEN_INVOICE_COLLECTION'
              : 'INVOICE_RECEIPT');
      final key = '$txType|${l.financialSite}|${l.currency}';
      grouped.putIfAbsent(key, () => []).add(l);
    }

    int rank(String t) {
      switch (t) {
        case 'INVOICE_RECEIPT':
          return 1;
        case 'OPEN_INVOICE_COLLECTION':
          return 2;
        case 'CREDIT_NOTE_REFUND':
          return 3;
        default:
          return 9;
      }
    }

    final batches = grouped.entries.map((entry) {
      final parts = entry.key.split('|');
      final txType = parts[0];
      final finSite = parts[1];
      final currency = parts[2];
      return ZgasDeviceBatch(
        transactionType: txType,
        financialSite: finSite,
        currency: currency,
        clientBatchKey: '$eodDate|$deviceId|$txType|$finSite|$currency',
        lines: entry.value,
        previewIFile: _buildPreviewIFile(
          transactionType: txType,
          financialSite: finSite,
          currency: currency,
          eodDate: eodDate,
          lines: entry.value,
        ),
      );
    }).toList()
      ..sort((a, b) => rank(a.transactionType).compareTo(rank(b.transactionType)));

    return ZgasLocalPreviewResult(
      eodDate: eodDate,
      deviceId: deviceId,
      readyBatches: batches,
      blockedLines: blockedLines,
    );
  }
}
