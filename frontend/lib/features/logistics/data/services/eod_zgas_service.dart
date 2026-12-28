import 'package:dio/dio.dart';
import 'package:intl/intl.dart';
import '../../../../core/network_service.dart';
import '../../../../core/services/device_info_service.dart';
import '../local/local_database_helper.dart';
import '../repositories/sales_invoice_sync_repository.dart';
import '../../domain/services/zgas_batch_builder_service.dart';

class EodZgasMethodBreakdown {
  final String method;
  final String glAccount;
  final int count;
  final double amount;

  const EodZgasMethodBreakdown({
    required this.method,
    required this.glAccount,
    required this.count,
    required this.amount,
  });

  factory EodZgasMethodBreakdown.fromJson(Map<String, dynamic> json) {
    return EodZgasMethodBreakdown(
      method: json['method']?.toString() ?? '',
      glAccount: json['glAccount']?.toString() ?? '',
      count: (json['count'] as num?)?.toInt() ?? 0,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class EodZgasPendingLine {
  final int paymentId;
  final String documentId;
  final String? x3InvoiceDocumentId;
  final String customerCode;
  final String? customerName;
  final String paymentMethod;
  final String glAccount;
  final double amount;
  final String? chequeNumber;

  const EodZgasPendingLine({
    required this.paymentId,
    required this.documentId,
    this.x3InvoiceDocumentId,
    required this.customerCode,
    this.customerName,
    required this.paymentMethod,
    required this.glAccount,
    required this.amount,
    this.chequeNumber,
  });

  factory EodZgasPendingLine.fromJson(Map<String, dynamic> json) {
    return EodZgasPendingLine(
      paymentId: (json['paymentId'] as num?)?.toInt() ?? 0,
      documentId: json['documentId']?.toString() ?? '',
      x3InvoiceDocumentId: json['x3InvoiceDocumentId']?.toString(),
      customerCode: json['customerCode']?.toString() ?? '',
      customerName: json['customerName']?.toString(),
      paymentMethod: json['paymentMethod']?.toString() ?? '',
      glAccount: json['glAccount']?.toString() ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      chequeNumber: json['chequeNumber']?.toString(),
    );
  }
}

class EodZgasPendingBatch {
  final String groupKey;
  final String transactionType;
  final String entryType;
  final String journal;
  final String financialSite;
  final String currency;
  final int transactionCount;
  final double totalAmount;
  final List<EodZgasMethodBreakdown> methodBreakdown;
  final List<EodZgasPendingLine> lines;

  const EodZgasPendingBatch({
    required this.groupKey,
    required this.transactionType,
    required this.entryType,
    required this.journal,
    required this.financialSite,
    required this.currency,
    required this.transactionCount,
    required this.totalAmount,
    required this.methodBreakdown,
    required this.lines,
  });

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

  factory EodZgasPendingBatch.fromJson(Map<String, dynamic> json) {
    return EodZgasPendingBatch(
      groupKey: json['groupKey']?.toString() ?? '',
      transactionType: json['transactionType']?.toString() ?? '',
      entryType: json['entryType']?.toString() ?? '',
      journal: json['journal']?.toString() ?? '',
      financialSite: json['financialSite']?.toString() ?? '',
      currency: json['currency']?.toString() ?? '',
      transactionCount: (json['transactionCount'] as num?)?.toInt() ?? 0,
      totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0.0,
      methodBreakdown: ((json['methodBreakdown'] as List?) ?? const [])
          .map((e) => EodZgasMethodBreakdown.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      lines: ((json['lines'] as List?) ?? const [])
          .map((e) => EodZgasPendingLine.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }
}

class EodZgasBatchResult {
  final String groupKey;
  final String transactionType;
  final String entryType;
  final String journal;
  final String financialSite;
  final String currency;
  final int transactionCount;
  final double totalAmount;
  final String status;
  final String? x3JournalDocId;
  final String? soapRequestNumber;
  final String? errorMessage;
  final String? processedAtUtc;

  const EodZgasBatchResult({
    required this.groupKey,
    required this.transactionType,
    required this.entryType,
    required this.journal,
    required this.financialSite,
    required this.currency,
    required this.transactionCount,
    required this.totalAmount,
    required this.status,
    this.x3JournalDocId,
    this.soapRequestNumber,
    this.errorMessage,
    this.processedAtUtc,
  });

  bool get isSuccess => status.toUpperCase() == 'SUCCESS';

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

  factory EodZgasBatchResult.fromJson(Map<String, dynamic> json) {
    return EodZgasBatchResult(
      groupKey: json['groupKey']?.toString() ?? '',
      transactionType: json['transactionType']?.toString() ?? '',
      entryType: json['entryType']?.toString() ?? '',
      journal: json['journal']?.toString() ?? '',
      financialSite: json['financialSite']?.toString() ?? '',
      currency: json['currency']?.toString() ?? '',
      transactionCount: (json['transactionCount'] as num?)?.toInt() ?? 0,
      totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'PENDING',
      x3JournalDocId: json['x3JournalDocId']?.toString(),
      soapRequestNumber: json['soapRequestNumber']?.toString(),
      errorMessage: json['errorMessage']?.toString(),
      processedAtUtc: json['processedAtUtc']?.toString(),
    );
  }
}

class EodZgasStatusModel {
  final String eodDate;
  final String deviceId;
  final String status; // NOT_STARTED | IN_PROGRESS | PARTIAL_FAILED | COMPLETED
  final bool canRunSoap;
  final bool hasPrinted;
  final int printCount;
  final String? printedAtUtc;
  final String? printedBy;
  final String? lastReprintedAtUtc;
  final String? lastReprintedBy;
  final bool canPrintOriginal;
  final bool canReprint;
  final bool hasReprintPermission;
  final String? completedAtUtc;
  final String? triggeredBy;
  final String? errorSummary;
  final List<String> validationErrors;
  final int pendingBatchCount;
  final int pendingTransactionCount;
  final double pendingTotalAmount;
  final List<EodZgasPendingBatch> pendingBatches;
  final List<EodZgasBatchResult> batches;

  const EodZgasStatusModel({
    required this.eodDate,
    required this.deviceId,
    required this.status,
    required this.canRunSoap,
    required this.hasPrinted,
    required this.printCount,
    this.printedAtUtc,
    this.printedBy,
    this.lastReprintedAtUtc,
    this.lastReprintedBy,
    required this.canPrintOriginal,
    required this.canReprint,
    required this.hasReprintPermission,
    this.completedAtUtc,
    this.triggeredBy,
    this.errorSummary,
    required this.validationErrors,
    required this.pendingBatchCount,
    required this.pendingTransactionCount,
    required this.pendingTotalAmount,
    required this.pendingBatches,
    required this.batches,
  });

  bool get isCompleted => status.toUpperCase() == 'COMPLETED';
  bool get isPartialFailed => status.toUpperCase() == 'PARTIAL_FAILED';

  factory EodZgasStatusModel.fromJson(Map<String, dynamic> json) {
    return EodZgasStatusModel(
      eodDate: json['eodDate']?.toString() ?? '',
      deviceId: json['deviceId']?.toString() ?? '',
      status: json['status']?.toString() ?? 'NOT_STARTED',
      canRunSoap: json['canRunSoap'] == true,
      hasPrinted: json['hasPrinted'] == true,
      printCount: (json['printCount'] as num?)?.toInt() ?? 0,
      printedAtUtc: json['printedAtUtc']?.toString(),
      printedBy: json['printedBy']?.toString(),
      lastReprintedAtUtc: json['lastReprintedAtUtc']?.toString(),
      lastReprintedBy: json['lastReprintedBy']?.toString(),
      canPrintOriginal: json['canPrintOriginal'] == true,
      canReprint: json['canReprint'] == true,
      hasReprintPermission: json['hasReprintPermission'] == true,
      completedAtUtc: json['completedAtUtc']?.toString(),
      triggeredBy: json['triggeredBy']?.toString(),
      errorSummary: json['errorSummary']?.toString(),
      validationErrors: ((json['validationErrors'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      pendingBatchCount: (json['pendingBatchCount'] as num?)?.toInt() ?? 0,
      pendingTransactionCount: (json['pendingTransactionCount'] as num?)?.toInt() ?? 0,
      pendingTotalAmount: (json['pendingTotalAmount'] as num?)?.toDouble() ?? 0.0,
      pendingBatches: ((json['pendingBatches'] as List?) ?? const [])
          .map((e) => EodZgasPendingBatch.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      batches: ((json['batches'] as List?) ?? const [])
          .map((e) => EodZgasBatchResult.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }
}

class EodZgasRunResponse {
  final bool success;
  final String status;
  final int totalBatches;
  final int succeededBatches;
  final int failedBatches;
  final int totalTransactions;
  final bool canPrintOriginal;
  final bool hasPrinted;
  final int printCount;
  final String? errorSummary;
  final List<EodZgasBatchResult> batches;
  final List<Map<String, dynamic>> blockedLines;

  const EodZgasRunResponse({
    required this.success,
    required this.status,
    required this.totalBatches,
    required this.succeededBatches,
    required this.failedBatches,
    required this.totalTransactions,
    required this.canPrintOriginal,
    required this.hasPrinted,
    required this.printCount,
    this.errorSummary,
    required this.batches,
    this.blockedLines = const [],
  });

  /// Converts ZGAS SOAP run output into the app's standard [SyncBatchResult]
  /// so all SOAP results and errors render through [SyncSoapErrorModal].
  SyncBatchResult toSyncBatchResult() {
    final List<SyncEntityReport> reports = [];
    final List<String> successes = [];
    final List<String> failures = [];

    for (final b in batches) {
      if (b.isSuccess) {
        final docId = (b.x3JournalDocId ?? '').trim().isNotEmpty ? b.x3JournalDocId!.trim() : b.displayTitle;
        successes.add(docId);
        reports.add(SyncEntityReport(
          entityName: b.displayTitle,
          direction: SyncDirection.upload,
          status: SyncStatus.success,
          count: b.transactionCount,
          documentId: docId,
          messages: [
            'Journal: $docId (TYP: ${b.entryType}, JOU: ${b.journal}, FCY: ${b.financialSite})',
          ],
        ));
      } else {
        final err = (b.errorMessage ?? 'ZGAS SOAP import failed.').trim();
        failures.add('${b.displayTitle}: $err');
        reports.add(SyncEntityReport(
          entityName: b.displayTitle,
          direction: SyncDirection.upload,
          status: SyncStatus.failed,
          count: b.transactionCount,
          errorCode: 'ERR_UPLOAD_ZGAS',
          userMessage: err,
          technicalDetails: err,
          messages: [err],
        ));
      }
    }

    for (final bl in blockedLines) {
      final docType = (bl['documentType'] ?? 'DOCUMENT').toString();
      final docId = (bl['documentId'] ?? '').toString();
      final reason = (bl['reason'] ?? 'Parent document not yet integrated in Sage X3.').toString();
      reports.add(SyncEntityReport(
        entityName: '$docType $docId',
        direction: SyncDirection.upload,
        status: SyncStatus.skipped,
        errorCode: 'ERR_PARENT_NOT_IN_X3',
        userMessage: reason,
        technicalDetails: reason,
        messages: [reason],
      ));
    }

    if (reports.isEmpty) {
      reports.add(const SyncEntityReport(
        entityName: 'End of Day (ZGAS)',
        direction: SyncDirection.upload,
        status: SyncStatus.success,
        count: 0,
        messages: ['No ready GL lines to post today.'],
      ));
    }

    return SyncBatchResult(
      successes: successes,
      failures: failures,
      errorMessage: errorSummary,
      reports: reports,
    );
  }

  /// Wraps any unexpected transport/API failure into a standard [SyncBatchResult].
  static SyncBatchResult errorToSyncBatchResult(Object error) {
    final msg = error.toString().replaceFirst('Exception: ', '').trim();
    return SyncBatchResult(
      failures: [msg],
      errorMessage: msg,
      reports: [
        SyncEntityReport(
          entityName: 'End of Day (ZGAS)',
          direction: SyncDirection.upload,
          status: SyncStatus.failed,
          errorCode: 'ERR_ZGAS_REQUEST',
          userMessage: msg,
          technicalDetails: msg,
          messages: [msg],
        ),
      ],
    );
  }

  factory EodZgasRunResponse.fromJson(Map<String, dynamic> json) {
    return EodZgasRunResponse(
      success: json['success'] == true,
      status: json['status']?.toString() ?? '',
      totalBatches: (json['totalBatches'] as num?)?.toInt() ?? 0,
      succeededBatches: (json['succeededBatches'] as num?)?.toInt() ?? 0,
      failedBatches: (json['failedBatches'] as num?)?.toInt() ?? 0,
      totalTransactions: (json['totalTransactions'] as num?)?.toInt() ?? 0,
      canPrintOriginal: json['canPrintOriginal'] == true,
      hasPrinted: json['hasPrinted'] == true,
      printCount: (json['printCount'] as num?)?.toInt() ?? 0,
      errorSummary: json['errorSummary']?.toString(),
      batches: ((json['batches'] as List?) ?? const [])
          .map((e) => EodZgasBatchResult.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      blockedLines: ((json['blockedLines'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
  }
}

class EodZgasService {
  final NetworkService _networkService;

  EodZgasService(this._networkService);

  String _formatDate(DateTime? date) =>
      DateFormat('yyyyMMdd').format(date ?? DateTime.now());

  String _resolveDeviceId() => DeviceInfoService.instance.deviceId;

  Future<EodZgasStatusModel> fetchStatus({DateTime? date}) async {
    final eodDate = _formatDate(date);
    final deviceId = _resolveDeviceId();
    final response = await _networkService.dio.get(
      'SalesInvoice/eod-zgas/status',
      queryParameters: {
        'eodDate': eodDate,
        if (deviceId.isNotEmpty) 'deviceId': deviceId,
      },
    );
    return EodZgasStatusModel.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  Future<EodZgasRunResponse> submitDeviceBatches({
    required DateTime date,
    required List<ZgasDeviceBatch> batches,
  }) async {
    final eodDate = _formatDate(date);
    final deviceId = _resolveDeviceId();
    try {
      final response = await _networkService.dio.post(
        'SalesInvoice/eod-zgas/submit-device-batches',
        data: {
          'eodDate': eodDate,
          if (deviceId.isNotEmpty) 'deviceId': deviceId,
          'batches': batches.map((b) => b.toJson()).toList(),
        },
      );
      final map = Map<String, dynamic>.from(response.data as Map);
      final postedLines = ((map['postedLines'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (postedLines.isNotEmpty) {
        await LocalDatabaseHelper.instance.markLocalZgasLinesPosted(postedLines);
      }
      return EodZgasRunResponse.fromJson(map);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map && data['error'] != null) {
        throw Exception(data['error'].toString());
      }
      rethrow;
    }
  }

  Future<EodZgasRunResponse> runEodZgas({DateTime? date}) async {
    final eodDate = _formatDate(date);
    final deviceId = _resolveDeviceId();
    try {
      final response = await _networkService.dio.post(
        'SalesInvoice/eod-zgas/run',
        data: {
          'eodDate': eodDate,
          if (deviceId.isNotEmpty) 'deviceId': deviceId,
        },
      );
      return EodZgasRunResponse.fromJson(Map<String, dynamic>.from(response.data as Map));
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map && data['error'] != null) {
        throw Exception(data['error'].toString());
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> markPrinted({
    DateTime? date,
    bool isReprint = false,
  }) async {
    final eodDate = _formatDate(date);
    final deviceId = _resolveDeviceId();
    try {
      final response = await _networkService.dio.post(
        'SalesInvoice/eod-zgas/mark-printed',
        data: {
          'eodDate': eodDate,
          if (deviceId.isNotEmpty) 'deviceId': deviceId,
          'isReprint': isReprint,
        },
      );
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map && data['error'] != null) {
        throw Exception(data['error'].toString());
      }
      rethrow;
    }
  }
}
