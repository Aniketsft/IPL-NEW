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
import '../../bloc/sales_invoice_sync_bloc.dart';
import '../../bloc/sales_invoice_sync_event.dart';
import '../../bloc/sales_invoice_sync_state.dart';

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
  final DateTime _today = DateTime.now();

  bool _isLoading = true;
  bool _isRunningSoap = false;
  bool _isPrinting = false;
  String? _loadError;

  EodZgasStatusModel? _status;
  UnsyncedSummary _unsyncedSummary = const UnsyncedSummary();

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
        LocalDatabaseHelper.instance
            .getUnsyncedSummary()
            .catchError((_) => const UnsyncedSummary()),
        _service.fetchStatus(date: _today),
      ]);

      final unsynced = results[0] as UnsyncedSummary;
      final status = results[1] as EodZgasStatusModel;

      // Keep local print counter synced with authoritative backend print count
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
        _unsyncedSummary = unsynced;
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

  void _triggerUploadPendingSales() {
    final authState = context.read<AuthBloc>().state;
    final resolvedSite = DeviceInfoService.instance.resolveEffectiveSiteCode(
      authState is Authenticated ? authState.siteCode : null,
    );
    if (resolvedSite.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot upload: No assigned site code found.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    context.read<SalesInvoiceSyncBloc>().add(
          StartSalesInvoiceSyncRequested(siteCode: resolvedSite, uploadOnly: true),
        );
  }

  Future<void> _confirmAndRunEod() async {
    final status = _status;
    if (status == null || _isRunningSoap || _isPrinting) return;

    if (_unsyncedSummary.salesCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Upload ${_unsyncedSummary.salesCount} pending local sales/collection record(s) before running End of Day.',
          ),
          backgroundColor: Colors.orange.shade800,
        ),
      );
      return;
    }

    if (status.validationErrors.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Resolve all ZGAS validation errors before posting.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final batchCount = status.pendingBatchCount;
    final txnCount = status.pendingTransactionCount;
    final dateDisplay = DateFormat('dd MMM yyyy').format(_today);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Confirm End of Day (ZGAS)',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Date: $dateDisplay'),
            Text('Device: ${DeviceInfoService.instance.deviceName}'),
            const SizedBox(height: 10),
            Text(
              batchCount > 0
                  ? 'This will send $batchCount multi-line ZGAS SOAP request(s) covering $txnCount transaction line(s) to Sage X3.'
                  : 'There are 0 cash/collection/refund GL lines today. This will close End of Day for this device and unlock your 1 daily EOD printout.',
            ),
            const SizedBox(height: 10),
            const Text(
              'Once all SOAP requests succeed:\n'
              '• End of Day ZGAS will lock for today (once per day per device).\n'
              '• Your 1 allowed End of Day report printout will trigger automatically.',
              style: TextStyle(fontSize: 12, color: Colors.orangeAccent),
            ),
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
            child: const Text(
              'POST TO X3 & PRINT',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isRunningSoap = true);
    try {
      final runResult = await _service.runEodZgas(date: _today);
      await _loadData();

      if (!mounted) return;
      if (runResult.success && runResult.status.toUpperCase() == 'COMPLETED') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              runResult.totalBatches > 0
                  ? 'Sage X3 ZGAS posted (${runResult.succeededBatches}/${runResult.totalBatches} SOAPs). Starting End of Day printout...'
                  : 'End of Day closed. Starting End of Day printout...',
            ),
            backgroundColor: const Color(0xFF10B981),
          ),
        );

        // Immediately trigger the 1 allowed original EOD printout right after SOAP success
        if (!runResult.hasPrinted) {
          await _executeEodPrint(isReprint: false);
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'EOD ZGAS partially failed (${runResult.failedBatches} failed). Printing remains locked until all SOAP batches succeed.',
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('EOD ZGAS Error: ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 5),
        ),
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
    if (status == null || !status.isCompleted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('EOD printing is locked until all ZGAS SOAP requests succeed.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    if (isReprint && !(status.canReprint || _hasReprintPermission())) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('EOD Reprint permission is required for a 2nd printout.'),
            backgroundColor: Colors.red,
          ),
        );
      }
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

      // Mark printed on backend ONLY AFTER Bluetooth print succeeded
      await _service.markPrinted(date: _today, isReprint: isReprint);
      await _loadData();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isReprint
                  ? 'Duplicate EOD Report (Copy #$copyNumber) printed successfully.'
                  : 'End of Day Report printed successfully (1/1 daily printout completed).',
            ),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'EOD Print failed: ${e.toString().replaceFirst('Exception: ', '')}. Your printout was NOT consumed — reconnect printer and retry.',
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isPrinting = false);
      }
    }
  }

  String _formatUtcToLocal(String? iso) {
    if (iso == null || iso.isEmpty) return '-';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return DateFormat('dd MMM yyyy HH:mm').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return BlocListener<SalesInvoiceSyncBloc, SalesInvoiceSyncState>(
      listener: (context, syncState) {
        if (syncState is SalesInvoiceSyncSuccess || syncState is SalesInvoiceSyncFailure) {
          _loadData();
        }
      },
      child: IndustrialModuleLayout(
        title: 'End of Day (X3 GL)',
        extraActions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh EOD Status',
            onPressed: (_isLoading || _isRunningSoap || _isPrinting) ? null : _loadData,
          ),
        ],
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _loadError != null
                ? _buildErrorView(theme, isDark)
                : RefreshIndicator(
                    onRefresh: _loadData,
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        _buildStatusHeroCard(theme, isDark),
                        const SizedBox(height: 12),
                        if (_unsyncedSummary.salesCount > 0) ...[
                          _buildUnsyncedWarningCard(theme, isDark),
                          const SizedBox(height: 12),
                        ],
                        if ((_status?.validationErrors.isNotEmpty ?? false)) ...[
                          _buildValidationErrorCard(theme, isDark),
                          const SizedBox(height: 12),
                        ],
                        if ((_status?.batches.isNotEmpty ?? false)) ...[
                          _buildSectionHeader('X3 ZGAS SOAP RESULTS', isDark),
                          const SizedBox(height: 8),
                          ..._status!.batches.map((b) => _buildBatchResultCard(b, theme, isDark)),
                          const SizedBox(height: 12),
                        ],
                        if (!(_status?.isCompleted ?? false)) ...[
                          _buildSectionHeader(
                            'PENDING SOAP BATCHES (1 SOAP PER TYPE)',
                            isDark,
                          ),
                          const SizedBox(height: 8),
                          if ((_status?.pendingBatches.isEmpty ?? true))
                            _buildEmptyPendingCard(theme, isDark)
                          else
                            ..._status!.pendingBatches
                                .map((b) => _buildPendingBatchCard(b, theme, isDark)),
                          const SizedBox(height: 16),
                        ],
                        _buildActionButtons(theme, isDark),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildErrorView(ThemeData theme, bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.redAccent),
            const SizedBox(height: 12),
            const Text(
              'Unable to load End of Day status',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              _loadError ?? 'Unknown error',
              textAlign: TextAlign.center,
              style: TextStyle(color: isDark ? Colors.white60 : Colors.black54, fontSize: 12),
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

  Widget _buildSectionHeader(String title, bool isDark) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.0,
        color: isDark ? Colors.white54 : Colors.black54,
      ),
    );
  }

  Widget _buildStatusHeroCard(ThemeData theme, bool isDark) {
    final s = _status!;
    final Color statusColor = s.isCompleted
        ? const Color(0xFF10B981)
        : (s.isPartialFailed ? Colors.redAccent : Colors.amber.shade700);
    final String statusLabel = s.isCompleted
        ? 'ZGAS COMPLETED'
        : (s.isPartialFailed ? 'PARTIAL FAILURE' : 'PENDING EOD');

    final String printLabel = !s.isCompleted
        ? 'LOCKED (Waiting for ZGAS SOAP success)'
        : (!s.hasPrinted
            ? 'UNLOCKED — 1 Original Printout Ready'
            : (s.canReprint || _hasReprintPermission())
                ? 'PRINTED (${s.printCount}x) — Duplicate Reprint Authorized'
                : 'PRINTED (${s.printCount}x) — Locked (1/Day Limit)');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141A23) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withValues(alpha: 0.5), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  s.isCompleted ? Icons.verified_rounded : Icons.account_balance_rounded,
                  color: statusColor,
                  size: 24,
                ),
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
                    const SizedBox(height: 2),
                    Text(
                      'Tablet: ${DeviceInfoService.instance.deviceName} • Template: ZGAS',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 22),
          Row(
            children: [
              Icon(
                s.hasPrinted
                    ? Icons.print_disabled_rounded
                    : (s.isCompleted ? Icons.print_rounded : Icons.lock_outline_rounded),
                size: 16,
                color: s.isCompleted ? const Color(0xFF10B981) : Colors.amber.shade700,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Print Status: $printLabel',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (s.completedAtUtc != null) ...[
            const SizedBox(height: 4),
            Text(
              'Posted by ${s.triggeredBy ?? '-'} at ${_formatUtcToLocal(s.completedAtUtc)}',
              style: TextStyle(fontSize: 11, color: isDark ? Colors.white54 : Colors.black54),
            ),
          ],
          if (s.hasPrinted && s.printedAtUtc != null) ...[
            const SizedBox(height: 2),
            Text(
              'Original printed by ${s.printedBy ?? '-'} at ${_formatUtcToLocal(s.printedAtUtc)}',
              style: TextStyle(fontSize: 11, color: isDark ? Colors.white54 : Colors.black54),
            ),
          ],
          if (s.lastReprintedAtUtc != null) ...[
            const SizedBox(height: 2),
            Text(
              'Last DUPLICATE reprint by ${s.lastReprintedBy ?? '-'} at ${_formatUtcToLocal(s.lastReprintedAtUtc)}',
              style: TextStyle(fontSize: 11, color: Colors.amber.shade700),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUnsyncedWarningCard(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2B2010) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.shade700),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_upload_rounded, color: Colors.amber.shade700, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'UNSYNCED LOCAL TRANSACTIONS DETECTED',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${_unsyncedSummary.salesCount} local sales/collection/refund record(s) have not been uploaded to the server yet. Upload them first so End of Day ZGAS includes all of today\'s transactions.',
            style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _triggerUploadPendingSales,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              icon: const Icon(Icons.upload_rounded, size: 18),
              label: const Text(
                'UPLOAD PENDING TRANSACTIONS NOW',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildValidationErrorCard(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2A1414) : const Color(0xFFFFF1F1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.redAccent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 20),
              SizedBox(width: 8),
              Text(
                'ZGAS VALIDATION ERRORS (ZERO FALLBACK)',
                style: TextStyle(
                  color: Colors.redAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ..._status!.validationErrors.map(
            (err) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• $err',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyPendingCard(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141A23) : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
      ),
      child: const Text(
        'No pending cash, cheque, digital, or refund lines for today on this device. Closing End of Day will record 0 ZGAS SOAP requests and unlock your 1 daily EOD printout.',
        style: TextStyle(fontSize: 12),
      ),
    );
  }

  Widget _buildPendingBatchCard(EodZgasPendingBatch batch, ThemeData theme, bool isDark) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141A23) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? const Color(0xFF232D3B) : Colors.black12),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        title: Row(
          children: [
            Expanded(
              child: Text(
                batch.displayTitle,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            Text(
              CurrencyFormatter.format(batch.totalAmount),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: theme.primaryColor,
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _chip('1 SOAP', theme.primaryColor),
              _chip('${batch.transactionCount} lines', Colors.blueGrey),
              _chip('TYP: ${batch.entryType}', Colors.teal),
              _chip('JOU: ${batch.journal}', Colors.indigo),
              _chip('FCY: ${batch.financialSite}', Colors.deepPurple),
            ],
          ),
        ),
        children: [
          if (batch.methodBreakdown.isNotEmpty) ...[
            const Divider(),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: batch.methodBreakdown
                    .map((m) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white10 : Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '${m.method} (GL ${m.glAccount}): ${m.count}x • ${CurrencyFormatter.format(m.amount)}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ))
                    .toList(),
              ),
            ),
            const SizedBox(height: 8),
          ],
          ...batch.lines.map(
            (l) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${l.customerCode} • ${l.x3InvoiceDocumentId ?? l.documentId} (${l.paymentMethod})',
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
        ],
      ),
    );
  }

  Widget _buildBatchResultCard(EodZgasBatchResult batch, ThemeData theme, bool isDark) {
    final color = batch.isSuccess ? const Color(0xFF10B981) : Colors.redAccent;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141A23) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                batch.isSuccess ? Icons.check_circle_rounded : Icons.cancel_rounded,
                color: color,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${batch.displayTitle} (${batch.transactionCount} lines)',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              Text(
                CurrencyFormatter.format(batch.totalAmount),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            batch.isSuccess
                ? 'Sage X3 Journal: ${batch.x3JournalDocId ?? 'CREATED'} (TYP: ${batch.entryType}, JOU: ${batch.journal}, FCY: ${batch.financialSite})'
                : 'Failed: ${batch.errorMessage ?? 'Unknown X3 error'}',
            style: TextStyle(
              fontSize: 11,
              color: batch.isSuccess
                  ? (isDark ? Colors.white70 : Colors.black87)
                  : Colors.redAccent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(ThemeData theme, bool isDark) {
    final s = _status!;

    if (!s.isCompleted) {
      final bool disabled = _isRunningSoap ||
          _isPrinting ||
          _unsyncedSummary.salesCount > 0 ||
          s.validationErrors.isNotEmpty ||
          !s.canRunSoap;

      final String label = s.isPartialFailed
          ? 'RETRY FAILED ZGAS SOAP BATCH(ES)'
          : (s.pendingBatchCount > 0
              ? 'POST END OF DAY TO X3 (${s.pendingBatchCount} SOAP${s.pendingBatchCount == 1 ? '' : 'S'})'
              : 'CLOSE END OF DAY (0 GL LINES) & PRINT');

      return SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton.icon(
          onPressed: disabled ? null : _confirmAndRunEod,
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
            _isRunningSoap ? 'POSTING ZGAS TO SAGE X3...' : label,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ),
      );
    }

    // SOAP Completed — Check Print Gate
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
            _isPrinting ? 'PRINTING ORIGINAL EOD REPORT...' : 'PRINT ORIGINAL EOD REPORT (1/1)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ),
      );
    }

    // Already printed at least once today
    final bool canReprint = s.canReprint || _hasReprintPermission();
    if (canReprint) {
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
          icon: _isPrinting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.black),
                )
              : const Icon(Icons.copy_rounded),
          label: Text(
            _isPrinting
                ? 'PRINTING DUPLICATE EOD...'
                : 'REPRINT EOD REPORT (DUPLICATE #${s.printCount + 1})',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.lock_rounded, size: 18, color: Colors.grey),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'End of Day completed & printed (1/1 daily limit reached). EOD Reprint permission is required to reprint.',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}
