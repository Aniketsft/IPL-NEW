import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../../../core/network_service.dart';
import '../../../../../core/services/device_info_service.dart';
import '../../../../../core/services/printer_service.dart';
import '../../../../../core/utils/currency_formatter.dart';
import '../../../../../core/widgets/industrial_module_layout.dart';
import '../../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../../auth/presentation/bloc/auth_state.dart';
import '../../../data/local/local_database_helper.dart';
import '../../../data/repositories/transaction_history_repository.dart';
import '../../../data/services/eod_zgas_service.dart';
import '../../../domain/services/sales_report_pdf_service.dart';
import '../../../domain/services/zgas_batch_builder_service.dart';
import '../../widgets/sync_soap_error_modal.dart';

class EodZgasScreen extends StatefulWidget {
  final List<String> permissions;

  const EodZgasScreen({
    super.key,
    required this.permissions,
  });

  @override
  State<EodZgasScreen> createState() => _EodZgasScreenState();
}

class _EodZgasScreenState extends State<EodZgasScreen> {
  late final EodZgasService _service;
  final ZgasBatchBuilderService _batchBuilder = ZgasBatchBuilderService();
  final DateTime _today = DateTime.now();

  bool _isLoading = true;
  bool _isRunningSoap = false;
  bool _isPrinting = false;
  String? _loadError;

  EodZgasStatusModel? _status;
  ZgasLocalPreviewResult? _localPreview;

  @override
  void initState() {
    super.initState();
    _service = EodZgasService(context.read<NetworkService>());
    _loadData();
  }

  bool _hasReprintPermission() {
    final perms = Set<String>.from(widget.permissions);
    try {
      final authState = context.read<AuthBloc>().state;
      if (authState is Authenticated) {
        perms.addAll(authState.permissions);
      }
    } catch (_) {}
    return perms.any((p) =>
        p.toLowerCase() == 'logistics.sales.eod_reprint' ||
        p.toLowerCase().startsWith('logistics.sales.eod_reprint.') ||
        p == '*');
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final results = await Future.wait<dynamic>([
        _batchBuilder.buildForDate(_today),
        _service.fetchStatus(date: _today),
      ]);

      final localPreview = results[0] as ZgasLocalPreviewResult;
      final status = results[1] as EodZgasStatusModel;

      if (status.printCount > 0) {
        await LocalDatabaseHelper.instance.syncDocumentPrintCount(
          documentKey: _eodPrintKey(status.eodDate, status.deviceId),
          documentType: 'EOD',
          minPrintCount: status.printCount,
          printedBy: status.printedBy,
        );
      }

      if (!mounted) return;
      setState(() {
        _localPreview = localPreview;
        _status = status;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  String _eodPrintKey(String eodDate, String deviceId) =>
      'EOD:${eodDate.trim()}:${deviceId.trim()}';

  Future<void> _confirmAndRunEod() async {
    final preview = _localPreview;
    if (preview == null || _isRunningSoap || _isPrinting) return;

    final readyCount = preview.readyLineCount;
    final blockedCount = preview.blockedLines.length;
    final dateDisplay = DateFormat('dd MMM yyyy').format(_today);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Post End of Day (ZGAS)',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$dateDisplay • ${DeviceInfoService.instance.deviceName}'),
            const SizedBox(height: 10),
            Text(
              readyCount > 0
                  ? 'Ready: $readyCount line(s) • ${CurrencyFormatter.format(preview.readyTotalAmount)}'
                  : 'No ready GL lines today. This will close End of Day and unlock printing.',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (blockedCount > 0) ...[
              const SizedBox(height: 6),
              Text(
                '$blockedCount line(s) skipped (waiting for X3 integration).',
                style: const TextStyle(fontSize: 12, color: Colors.amber),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.black,
            ),
            child: const Text('POST NOW', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isRunningSoap = true);
    try {
      final runResult = await _service.submitDeviceBatches(
        date: _today,
        batches: preview.readyBatches,
      );
      await _loadData();

      if (!mounted) return;
      final batchResult = runResult.toSyncBatchResult();

      await SyncSoapErrorModal.showResults(
        context,
        batchResult: batchResult,
        onRetry: runResult.failedBatches > 0 ? _confirmAndRunEod : null,
      );

      if (mounted &&
          runResult.success &&
          runResult.status.toUpperCase() == 'COMPLETED' &&
          !runResult.hasPrinted) {
        await _executeEodPrint(isReprint: false);
      }
    } catch (e) {
      if (!mounted) return;
      await SyncSoapErrorModal.showResults(
        context,
        batchResult: EodZgasRunResponse.errorToSyncBatchResult(e),
        onRetry: _confirmAndRunEod,
      );
      await _loadData();
    } finally {
      if (mounted) {
        setState(() => _isRunningSoap = false);
      }
    }
  }

  Future<void> _executeEodPrint({required bool isReprint}) async {
    final status = _status;
    if (status == null || !status.isCompleted) return;

    if (isReprint && !(status.canReprint || _hasReprintPermission())) {
      await SyncSoapErrorModal.showResults(
        context,
        batchResult: EodZgasRunResponse.errorToSyncBatchResult(
          'EOD Reprint permission is required for a duplicate printout.',
        ),
      );
      return;
    }

    setState(() => _isPrinting = true);
    try {
      final repo = TransactionHistoryRepository();
      final eodData = await repo.getEodReportData(_today);
      final pdfService = SalesReportPdfService();
      final int copyNumber = isReprint ? (status.printCount + 1) : 1;

      final pdfBytes = await pdfService.generateEodReportPdf(
        eodData,
        isDuplicate: isReprint,
        copyNumber: copyNumber,
      );

      final printKey = _eodPrintKey(status.eodDate, status.deviceId);
      final printed = await PrinterService.instance.printPdfViaBluetooth(
        pdfBytes: pdfBytes,
        documentName: 'EOD_${status.eodDate}.pdf',
        documentKey: printKey,
        documentType: 'EOD',
        forceDuplicate: isReprint,
        copyNumber: copyNumber,
      );

      if (!printed) {
        throw Exception('Bluetooth printer did not confirm printout.');
      }

      await _service.markPrinted(date: _today, isReprint: isReprint);
      await _loadData();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isReprint
                  ? 'Duplicate EOD Report (Copy #$copyNumber) printed.'
                  : 'End of Day Report printed (1/1).',
            ),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        await SyncSoapErrorModal.showResults(
          context,
          batchResult: EodZgasRunResponse.errorToSyncBatchResult(
            'Print failed: $e. Printout was not consumed.',
          ),
          onRetry: () => _executeEodPrint(isReprint: isReprint),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isPrinting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return IndustrialModuleLayout(
      title: 'End of Day',
      extraActions: [
        IconButton(
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Refresh',
          onPressed: (_isLoading || _isRunningSoap || _isPrinting) ? null : _loadData,
        ),
      ],
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? _buildErrorView(isDark)
              : RefreshIndicator(
                  onRefresh: _loadData,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _buildStatusCard(isDark),
                      const SizedBox(height: 12),
                      if (!(_status?.isCompleted ?? false)) ...[
                        _buildSummaryCard(theme, isDark),
                        const SizedBox(height: 16),
                      ],
                      _buildPrimaryAction(theme, isDark),
                    ],
                  ),
                ),
    );
  }

  Widget _buildErrorView(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 44, color: Colors.redAccent),
            const SizedBox(height: 12),
            const Text(
              'Unable to load End of Day status',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              _loadError ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.black54),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _loadData,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('RETRY'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusCard(bool isDark) {
    final s = _status!;
    final Color statusColor = s.isCompleted
        ? const Color(0xFF10B981)
        : (s.isPartialFailed ? Colors.redAccent : Colors.amber.shade700);
    final String statusLabel = s.isCompleted
        ? 'COMPLETED'
        : (s.isPartialFailed ? 'RETRY NEEDED' : 'PENDING');

    final String printLabel = !s.isCompleted
        ? 'Locked until ZGAS succeeds'
        : (!s.hasPrinted ? 'Ready to print (1/1)' : 'Printed (${s.printCount}x)');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141A23) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                s.isCompleted ? Icons.verified_rounded : Icons.account_balance_rounded,
                color: statusColor,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat('EEE, dd MMM yyyy').format(_today),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      DeviceInfoService.instance.deviceName,
                      style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.black54),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: statusColor),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          Row(
            children: [
              Icon(
                s.isCompleted ? Icons.print_rounded : Icons.lock_outline_rounded,
                size: 16,
                color: s.isCompleted ? const Color(0xFF10B981) : Colors.grey,
              ),
              const SizedBox(width: 8),
              Text(
                'Report: $printLabel',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(ThemeData theme, bool isDark) {
    final preview = _localPreview;
    final readyCount = preview?.readyLineCount ?? 0;
    final readyTotal = preview?.readyTotalAmount ?? 0.0;
    final blockedCount = preview?.blockedLines.length ?? 0;
    final hasAnyDetails = readyCount > 0 || blockedCount > 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141A23) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ready to Post (ZGAS)',
                    style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.black54),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$readyCount line${readyCount == 1 ? '' : 's'}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Text(
                CurrencyFormatter.format(readyTotal),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: readyCount > 0 ? const Color(0xFF10B981) : Colors.grey,
                ),
              ),
            ],
          ),
          if (blockedCount > 0) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 14, color: Colors.amber),
                const SizedBox(width: 6),
                Text(
                  '$blockedCount line${blockedCount == 1 ? '' : 's'} skipped (waiting for X3)',
                  style: const TextStyle(fontSize: 12, color: Colors.amber),
                ),
              ],
            ),
          ],
          if (hasAnyDetails) ...[
            const SizedBox(height: 6),
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(top: 6),
                dense: true,
                title: Text(
                  'View details',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.primaryColor,
                  ),
                ),
                children: [
                  ...((preview?.readyBatches ?? const []).expand((b) => b.lines)).map(
                    (l) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${l.customerCode} • ${l.x3InvoiceDocumentId} (${l.paymentMethod})',
                              style: const TextStyle(fontSize: 11),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            CurrencyFormatter.format(l.amount),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ...((preview?.blockedLines ?? const [])).map(
                    (l) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          const Icon(Icons.block_rounded, size: 12, color: Colors.amber),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '${l.documentId} (${l.paymentMethod}) — waiting for X3',
                              style: const TextStyle(fontSize: 11, color: Colors.amber),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            CurrencyFormatter.format(l.amount),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPrimaryAction(ThemeData theme, bool isDark) {
    final s = _status!;

    if (!s.isCompleted) {
      final readyCount = _localPreview?.readyLineCount ?? 0;
      final label = s.isPartialFailed
          ? 'RETRY END OF DAY'
          : (readyCount > 0 ? 'POST END OF DAY ($readyCount)' : 'CLOSE END OF DAY');

      return SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton.icon(
          onPressed: (_isRunningSoap || _isPrinting) ? null : _confirmAndRunEod,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF10B981),
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: _isRunningSoap
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.black),
                )
              : const Icon(Icons.send_rounded),
          label: Text(
            _isRunningSoap ? 'POSTING TO X3...' : label,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
        ),
      );
    }

    if (!s.hasPrinted) {
      return SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton.icon(
          onPressed: _isPrinting ? null : () => _executeEodPrint(isReprint: false),
          style: ElevatedButton.styleFrom(
            backgroundColor: theme.primaryColor,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: _isPrinting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.black),
                )
              : const Icon(Icons.print_rounded),
          label: Text(
            _isPrinting ? 'PRINTING...' : 'PRINT EOD REPORT',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
        ),
      );
    }

    if (s.canReprint || _hasReprintPermission()) {
      return SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton.icon(
          onPressed: _isPrinting ? null : () => _executeEodPrint(isReprint: true),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.amber.shade700,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: const Icon(Icons.copy_rounded),
          label: Text(
            'REPRINT DUPLICATE (#${s.printCount + 1})',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? Colors.white10 : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.lock_rounded, size: 16, color: Colors.grey),
          SizedBox(width: 8),
          Text('Completed & printed (1/1 today)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
