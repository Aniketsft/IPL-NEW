import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:enterprise_auth_mobile/core/utils/currency_formatter.dart';
import '../../../../../core/widgets/industrial_module_layout.dart';
import '../../../../../core/utils/barcode_scanner/hardware_scanner_mixin.dart';
import '../../../../../core/utils/barcode_scanner/offline_barcode_processor.dart';
import '../../../../../core/network_service.dart';
import '../../../data/repositories/sales_invoice_product_repository.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/services/si_sales_order_service.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_bloc.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_state.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_event.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_cart_cubit.dart';
import '../../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../../auth/presentation/bloc/auth_state.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/models/sales_invoice_product_model.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/local/local_database_helper.dart';
import 'package:go_router/go_router.dart';
import '../../../../../core/navigation/app_routes.dart';
import 'sales_invoice_product_selection_screen.dart';
import 'add_item_detail_screen.dart';
import 'invoice_preview_screen.dart';
import '../../../domain/models/transaction_config.dart';
import '../../../domain/models/stock_status.dart';
import '../../../data/models/credit_note_model.dart';
import '../../../data/repositories/transaction_history_repository.dart';
import '../../../domain/services/pricing_engine_service.dart';
import '../../../domain/services/vat_calculator_service.dart';
import '../../../../../core/secure_storage_service.dart';
import '../../../data/models/sales_invoice_item_stock_model.dart';

class OrderSummaryScreen extends StatefulWidget {
  const OrderSummaryScreen({super.key});

  @override
  State<OrderSummaryScreen> createState() => _OrderSummaryScreenState();
}

class _OrderSummaryScreenState extends State<OrderSummaryScreen> with HardwareScannerMixin {
  final _currencyFormat = CurrencyFormatter.currencyFormat;

  bool _isProcessingScan = false;
  bool _allowProgrammaticPop = false;
  final Map<int, double> _selectedReversalQuantities = {};
  bool _isReturnTransaction = false;
  ReturnCondition _selectedReturnCondition = ReturnCondition.normal;

  List<Map<String, dynamic>> _linkedCreditNotes = [];
  Map<String, dynamic>? _invoiceRecord;
  String? _creditNoteReason;
  String? _creditNoteSettlementType;
  bool _isLoadingReversals = false;
  String? _checkedDocId;

  void _checkReversalStatus(String? docId) {
    if (docId == null || docId.isEmpty || _checkedDocId == docId || _isLoadingReversals) return;
    _isLoadingReversals = true;
    _checkedDocId = docId;
    Future.wait([
      LocalDatabaseHelper.instance.getLinkedCreditNotes(docId),
      LocalDatabaseHelper.instance.getSalesInvoiceById(docId),
      LocalDatabaseHelper.instance.getCreditNoteById(docId),
    ]).then((results) {
      if (mounted) {
        setState(() {
          _linkedCreditNotes = results[0] as List<Map<String, dynamic>>;
          _invoiceRecord = results[1] as Map<String, dynamic>?;
          final cn = results[2] as Map<String, dynamic>?;
          if (cn != null) {
            if (cn['reason'] != null) {
              _creditNoteReason = cn['reason'] as String?;
            }
            if (cn['settlementType'] != null) {
              _creditNoteSettlementType = cn['settlementType'] as String?;
            }
          }
          _isLoadingReversals = false;
        });
      }
    }).catchError((_) {
      if (mounted) {
        setState(() {
          _isLoadingReversals = false;
        });
      }
    });
  }

  Future<void> _openCreditNotePreview(BuildContext context, Map<String, dynamic> cnMap) async {
    final cnId = cnMap['creditNoteId']?.toString() ?? '';
    final grandTotal = (cnMap['grandTotal'] as num?)?.toDouble() ?? 0.0;
    final subtotal = (cnMap['subtotal'] as num?)?.toDouble() ?? grandTotal;
    final totalVat = (cnMap['totalVat'] as num?)?.toDouble() ?? 0.0;
    final totalDiscount = (cnMap['totalDiscount'] as num?)?.toDouble() ?? 0.0;
    final customerCode = cnMap['customerCode']?.toString() ?? '';
    final customerName = cnMap['customerName']?.toString() ?? '';
    final reason = cnMap['reason']?.toString() ?? '';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final repo = TransactionHistoryRepository();
      final lines = await repo.getTransactionLines(cnId);
      final customerMap = await LocalDatabaseHelper.instance.getSalesInvoiceCustomerByCode(customerCode);
      final cnModel = CreditNoteModel.fromMap(cnMap);

      if (context.mounted) {
        Navigator.pop(context); // Dismiss loading
        final items = lines.map((item) {
          final originalQty = (item['quantity'] as num?)?.toDouble() ?? 1.0;
          final basePrice = (item['basePrice'] as num?)?.toDouble() ?? ((item['total'] as num?)?.toDouble() ?? 0.0);
          final lineStatus = StockStatus.fromCode(item['stockStatus']?.toString()).code;
          return CartItem(
            product: SalesInvoiceProductModel(
              sku: item['sku'] ?? '',
              name: item['name'] ?? '',
              stockQty: 0.0,
              warehouse: item['warehouse'] ?? '',
              salesUnit: (item['salesUnit'] != null && (item['salesUnit'] as String).isNotEmpty)
                  ? item['salesUnit']
                  : 'EA',
              stockStatus: lineStatus,
            ),
            lotNumber: item['lotNumber'] ?? '',
            warehouse: item['warehouse'] ?? '',
            location: item['location'] ?? '',
            quantity: originalQty > 0 ? originalQty : 1.0,
            basePrice: basePrice,
            discountAmountFlat: (item['discountAmountFlat'] as num?)?.toDouble() ?? 0.0,
            taxRule: item['taxRule'] ?? '',
            vatRatePercent: 0.0,
            stockStatus: lineStatus,
          );
        }).toList();

        final settlementType = (cnMap['settlementType']?.toString() ?? 'CASH').toUpperCase();
        final isCreditSettlement = settlementType == 'CREDIT';

        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => InvoicePreviewScreen(
              invoiceId: cnId,
              customer: customerMap ?? {'code': customerCode, 'name': customerName},
              subtotal: subtotal,
              discountAmount: totalDiscount,
              vatAmount: totalVat,
              grandTotal: grandTotal,
              paymentMethod: isCreditSettlement ? 'CREDIT ON ACCOUNT' : 'CASH REFUND',
              paymentStatus: isCreditSettlement ? 'ON ACCOUNT' : 'REFUNDED',
              items: items,
              isCreditNote: true,
              creditNoteReason: reason,
              creditNoteModel: cnModel,
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load credit note: $e')),
        );
      }
    }
  }

  void _showLinkedCreditNotesModal(BuildContext context, List<Map<String, dynamic>> notes) {
    if (notes.isEmpty) return;
    if (notes.length == 1) {
      _openCreditNotePreview(context, notes.first);
      return;
    }

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20.0, vertical: 8.0),
                child: Text(
                  'Linked Credit Notes',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              const Divider(),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: notes.length,
                  itemBuilder: (ctx, i) {
                    final note = notes[i];
                    final cnId = note['creditNoteId']?.toString() ?? '';
                    final total = (note['grandTotal'] as num?)?.toDouble() ?? 0.0;
                    final date = note['createdAt']?.toString() ?? '';
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Colors.orange,
                        child: Icon(Icons.money_off, color: Colors.white, size: 20),
                      ),
                      title: Text(cnId, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(date.isNotEmpty ? (date.length > 16 ? date.substring(0, 16) : date) : ''),
                      trailing: Text(_currencyFormat.format(total), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.orange)),
                      onTap: () {
                        Navigator.pop(ctx);
                        _openCreditNotePreview(context, note);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _isPartialReversal(String originalDocId, List<CartItem> cartItems) async {
    try {
      final repo = TransactionHistoryRepository();
      final originalLines = await repo.getTransactionLines(originalDocId);
      if (originalLines.isEmpty) return false;

      // 1. If cart has fewer lines than original invoice -> Partial
      if (cartItems.length < originalLines.length) return true;

      // 2. If any original line was previously partially reversed -> Partial
      for (final orig in originalLines) {
        final reversedQty = (orig['reversedQty'] as num?)?.toDouble() ?? 0.0;
        if (reversedQty > 0) return true;
      }

      // 3. If any cart item quantity is less than original quantity -> Partial
      for (final item in cartItems) {
        final match = originalLines.where((l) => (l['sku'] ?? '') == item.product.sku).firstOrNull;
        if (match != null) {
          final origQty = (match['quantity'] as num?)?.toDouble() ?? 0.0;
          if (item.quantity < origQty) return true;
        }
      }

      return false;
    } catch (_) {
      return false;
    }
  }

  int _countSelectedGroups(List<CartItem> cartItems) {
    return consolidateCartItemsForDisplay(cartItems)
        .where((g) => g.displayItem.quantity > 0 &&
            g.sourceIndices.any((i) => (_selectedReversalQuantities[i] ?? 0) > 0))
        .length;
  }

  void _setGroupReversalQuantity(
    ConsolidatedCartGroup group,
    List<CartItem> cartItems,
    double targetQty,
  ) {
    for (final idx in group.sourceIndices) {
      _selectedReversalQuantities.remove(idx);
    }
    if (targetQty <= 0.0001) return;

    double remaining = targetQty;
    for (final idx in group.sourceIndices) {
      if (remaining <= 0.0001 || idx < 0 || idx >= cartItems.length) break;
      final lotMax = cartItems[idx].quantity;
      if (lotMax <= 0.0001) continue;
      final take = remaining < lotMax ? remaining : lotMax;
      _selectedReversalQuantities[idx] = double.parse(take.toStringAsFixed(4));
      remaining = double.parse((remaining - take).toStringAsFixed(4));
    }
  }

  void _showGroupQtyInputDialog(
    BuildContext context,
    ConsolidatedCartGroup group,
    List<CartItem> cartItems,
  ) {
    final maxQty = group.displayItem.quantity;
    final currentQty = group.sourceIndices.fold<double>(
      0.0,
      (sum, idx) => sum + (_selectedReversalQuantities[idx] ?? 0.0),
    );
    final effectiveInit = currentQty > 0 ? currentQty : maxQty;
    final controller = TextEditingController(
      text: effectiveInit % 1 == 0
          ? effectiveInit.toInt().toString()
          : effectiveInit.toStringAsFixed(2),
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Adjust Reversal Quantity'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Enter quantity to reverse (Max: ${maxQty % 1 == 0 ? maxQty.toInt() : maxQty}):'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: 'Quantity',
                helperText: 'Must be between 1 and ${maxQty % 1 == 0 ? maxQty.toInt() : maxQty}',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () {
              final parsed = double.tryParse(controller.text.trim());
              if (parsed == null || parsed < 1 || parsed > maxQty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Please enter a valid quantity between 1 and ${maxQty % 1 == 0 ? maxQty.toInt() : maxQty}'),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }
              setState(() {
                _setGroupReversalQuantity(group, cartItems, parsed);
              });
              Navigator.pop(ctx);
            },
            child: const Text('SET QUANTITY'),
          ),
        ],
      ),
    );
  }

  @override
  void onHardwareScan(String data) async {
    if (_isProcessingScan || data.isEmpty) return;
    
    final currentState = context.read<SalesInvoiceBloc>().state;
    if (currentState is SalesInvoiceLoaded && currentState.transactionType == 'VIEW_SI_SALES_ORDER') {
      return; // Do not allow scanning in view mode
    }

    setState(() => _isProcessingScan = true);
    
    try {
      final processor = OfflineBarcodeProcessor();
      final scanResult = await processor.processBarcode(data);
      
      if (scanResult == null) {
        _showErrorDialog('Product Not Found', 'The scanned barcode could not be identified.');
        return;
      }
      
      if (!mounted) return;
      final loadedState = context.read<SalesInvoiceBloc>().state;
      if (loadedState is! SalesInvoiceLoaded) return;
      final isReturnMode = loadedState.config.isReturnOrCreditNote;

      final siteCode = await SecureStorageService().getSiteCode();
      if (!mounted) return;
      final repository = SalesInvoiceProductRepository(context.read<NetworkService>());
      final scope = await repository.resolveAssignedLorryScope(siteCode: siteCode);
      if (!scope.isAssigned) {
        _showErrorDialog(
          'Lorry Not Assigned',
          'Assign a lorry to this tablet for site ${scope.siteCode} and sync stock before scanning.',
        );
        return;
      }

      final product = await repository.getProductByItemCode(
        scanResult.itemCode,
        siteCode: scope.siteCode,
        stockStatus: 'ALL',
      );
      
      if (product == null) {
        _showErrorDialog(
          'Not In Lorry Stock',
          '${scanResult.itemCode} is not in assigned lorry ${scope.lorryCode} (${scope.siteCode}). Sync if stock changed.',
        );
        return;
      }

      final parsedStatus = StockStatus.fromCode(product.stockStatus);
      if (!isReturnMode && !parsedStatus.isSellable) {
        _showErrorDialog(
          'Non-Sellable Stock (${parsedStatus.code})',
          '${product.sku} in lorry ${scope.lorryCode} only has ${parsedStatus.shortLabel}. Only Status A stock can be sold.',
        );
        return;
      }

      // Check if product with matching status is already in the cart
      final cartItems = loadedState.cartItems;
      final targetStatus = parsedStatus.code;
      CartItem? existingItem;
      int? editingIndex;
      for (int i = 0; i < cartItems.length; i++) {
        if (cartItems[i].product.sku == product.sku &&
            StockStatus.fromCode(cartItems[i].stockStatus).code == targetStatus &&
            !cartItems[i].isFoc) {
          existingItem = cartItems[i];
          editingIndex = i;
          break;
        }
      }

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => AddItemDetailScreen(
              product: product,
              existingItem: existingItem,
              editingIndex: editingIndex,
              fromProductSelection: existingItem != null,
            ),
          ),
        );
      }
    } catch (e) {
      _showErrorDialog('Scan Error', 'An error occurred while processing the scan.');
    } finally {
      if (mounted) {
        setState(() => _isProcessingScan = false);
      }
    }
  }

  void _showErrorDialog(String title, String message) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return BlocBuilder<SalesInvoiceBloc, SalesInvoiceState>(
      builder: (context, state) {
        if (state is! SalesInvoiceLoaded) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final cartState = state;
        final isPreviewInvoice = cartState.transactionType == 'PREVIEW_INVOICE';
        final isPreviewCreditNote = cartState.transactionType == 'PREVIEW_CREDIT_NOTE' ||
            (cartState.config.mode.isCreditNote &&
                isPreviewInvoice == false &&
                cartState.originalDocumentId != null &&
                cartState.originalDocumentId!.isNotEmpty);

        if (cartState.originalDocumentId != null &&
            cartState.originalDocumentId!.isNotEmpty &&
            _checkedDocId != cartState.originalDocumentId &&
            !_isLoadingReversals) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _checkReversalStatus(cartState.originalDocumentId);
          });
        }

        // Calculate reversal metrics
        final double totalCreditedAmt = _linkedCreditNotes.fold<double>(
          0.0,
          (sum, cn) => sum + ((cn['grandTotal'] as num?)?.toDouble() ?? 0.0),
        );
        final bool isInvoiceFullyReversed = isPreviewInvoice && (
          (_invoiceRecord != null && (_invoiceRecord!['isReversed'] == 1 || _invoiceRecord!['status'] == 'REVERSED')) ||
          _linkedCreditNotes.any((cn) => (cn['isFullReversal'] == 1 || cn['isFullReversal'] == true)) ||
          (_linkedCreditNotes.isNotEmpty && totalCreditedAmt >= (cartState.grandTotal - 0.01))
        );
        final bool isInvoicePartiallyReversed = isPreviewInvoice && !isInvoiceFullyReversed && (
          (_invoiceRecord != null && _invoiceRecord!['isPartiallyReversed'] == 1) ||
          _linkedCreditNotes.isNotEmpty
        );
        final double remainingNetBalance = (cartState.grandTotal - totalCreditedAmt).clamp(0.0, double.infinity);

        final effectiveAbbreviation = (isPreviewInvoice && _selectedReversalQuantities.isNotEmpty)
            ? 'CN'
            : cartState.config.abbreviation;

        final bool shouldGuardExit = !_allowProgrammaticPop &&
            ((!isPreviewInvoice && !isPreviewCreditNote && cartState.cartItems.isNotEmpty) ||
                _selectedReversalQuantities.isNotEmpty);

        return PopScope(
          canPop: !shouldGuardExit,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            _confirmExitOrderSummary(cartState, isGoingHome: false);
          },
          child: IndustrialModuleLayout(
            title: 'Order Summary [$effectiveAbbreviation]',
            onHomePressed: () {
              if (shouldGuardExit) {
                _confirmExitOrderSummary(cartState, isGoingHome: true);
              } else {
                Navigator.of(context).popUntil((route) => route.isFirst);
              }
            },
            body: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (cartState.customer != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.grey.shade900 : Colors.blue.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark ? Colors.blueGrey.shade800 : Colors.blue.shade200,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: theme.primaryColor.withOpacity(0.12),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(Icons.person_outline_rounded, color: theme.primaryColor, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (cartState.customer!['name'] ?? '').toString().trim(),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Code: ${(cartState.customer!['code'] ?? '').toString().trim()}  •  Terms: ${(cartState.customer!['paymentTerm'] ?? 'STD').toString().trim()}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark ? Colors.white60 : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (cartState.transactionType == 'RETURN' ||
                          cartState.transactionType == 'CUSTOMER_RETURN' ||
                          _isReturnTransaction ||
                          cartState.returnCondition != null) ...[
                        Builder(
                          builder: (context) {
                            final cond = _isReturnTransaction
                                ? _selectedReturnCondition
                                : ReturnCondition.fromId(cartState.returnCondition);
                            final badgeColor = cond.status.badgeColor(isDark: isDark);
                            return InkWell(
                              onTap: _isReturnTransaction
                                  ? () async {
                                      final newCond = await showReturnConditionDialog(context);
                                      if (newCond != null && mounted) {
                                        setState(() => _selectedReturnCondition = newCond);
                                      }
                                    }
                                  : null,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: cond.color.withOpacity(0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: cond.color.withOpacity(0.4)),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: cond.color.withOpacity(0.15),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(cond.icon, color: cond.color, size: 20),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  'RETURN CONDITION: ${cond.label.toUpperCase()}',
                                                  style: TextStyle(
                                                    color: cond.color,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 12,
                                                  ),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (_isReturnTransaction)
                                                Padding(
                                                  padding: const EdgeInsets.only(left: 6),
                                                  child: Text(
                                                    'Tap to change',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: theme.primaryColor,
                                                      fontStyle: FontStyle.italic,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: badgeColor.withOpacity(0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              cond.stockBadgeLabel,
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: badgeColor,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            cond.description,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: isDark ? Colors.white60 : Colors.black54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                      if (isInvoiceFullyReversed) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.red.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.red.shade400, width: 1.5),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.cancel_outlined, color: Colors.red.shade700, size: 28),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'INVOICE FULLY REVERSED',
                                      style: TextStyle(
                                        color: Colors.red.shade900,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _linkedCreditNotes.isNotEmpty
                                          ? 'Reversed by ${_linkedCreditNotes.map((cn) => cn['creditNoteId']).join(', ')}'
                                          : 'This invoice has been settled and fully reversed.',
                                      style: TextStyle(
                                        color: Colors.red.shade800,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (isInvoicePartiallyReversed) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.orange.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.orange.shade400, width: 1.5),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.pie_chart_outline_rounded, color: Colors.orange.shade800, size: 28),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'PARTIALLY REVERSED INVOICE',
                                      style: TextStyle(
                                        color: Colors.orange.shade900,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Credited: ${_currencyFormat.format(totalCreditedAmt)} • Remaining Balance: ${_currencyFormat.format(remainingNetBalance)}',
                                      style: TextStyle(
                                        color: Colors.orange.shade800,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (cartState.transactionType == 'SI_SALES_ORDER') ...[
                        _buildDeliveryDateCard(context, cartState, isDark),
                        const SizedBox(height: 16),
                      ],
                      if (cartState.config.requireItemSelectionForAction) ...[
                        _buildReversalTypeSelector(theme, isDark),
                        _buildSelectAllBar(theme, isDark, cartState),
                      ],
                      Builder(
                        builder: (context) {
                          final groupedItems = consolidateCartItemsForDisplay(cartState.cartItems);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Line Items (${groupedItems.length})',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 12),

                              if (cartState.transactionType == 'CREDIT_NOTE' &&
                                  cartState.originalDocumentId != null &&
                                  cartState.originalDocumentId!.isNotEmpty)
                                FutureBuilder<bool>(
                                  future: _isPartialReversal(cartState.originalDocumentId!, cartState.cartItems),
                                  builder: (context, snapshot) {
                                    final isPartial = snapshot.data ?? false;
                                    if (!isPartial) return const SizedBox.shrink();

                                    return Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                                      margin: const EdgeInsets.only(bottom: 12),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: Colors.orange),
                                      ),
                                      child: const Row(
                                        children: [
                                          Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 20),
                                          SizedBox(width: 8),
                                          Text(
                                            'Converting to Partial Credit Note',
                                            style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),

                              // Line Items List (consolidated per product across lots)
                              if (groupedItems.isEmpty)
                                Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(32.0),
                                    child: Text(
                                      'No items added yet.',
                                      style: TextStyle(color: Colors.grey[500]),
                                    ),
                                  ),
                                )
                              else
                                ListView.separated(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: groupedItems.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, index) {
                                    final group = groupedItems[index];
                                    return _buildLineItemCard(
                                      context,
                                      group,
                                      isDark,
                                      cartState,
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),

                      if (cartState.config.allowCatalogProductAddition) ...[
                        const SizedBox(height: 16),
                        Center(
                          child: TextButton.icon(
                            onPressed: () {
                              if (Navigator.of(context).canPop()) {
                                setState(() => _allowProgrammaticPop = true);
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted && Navigator.of(context).canPop()) {
                                    Navigator.of(context).pop();
                                  }
                                });
                                return;
                              }
                              final authState = context.read<AuthBloc>().state;
                              final userSiteCode = (authState is Authenticated &&
                                      authState.siteCode != null &&
                                      authState.siteCode!.isNotEmpty &&
                                      authState.siteCode != 'ALL')
                                  ? authState.siteCode!
                                  : 'IPL';

                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      SalesInvoiceProductSelectionScreen(
                                        siteCode: userSiteCode,
                                      ),
                                ),
                              );
                            },
                            icon: Icon(
                              Icons.add,
                              color: theme.primaryColor,
                              size: 20,
                            ),
                            label: Text(
                              'ADD PRODUCT',
                              style: TextStyle(
                                color: theme.primaryColor,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.2,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                vertical: 12,
                                horizontal: 24,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Calculation Section Fixed at Bottom
              Container(
                color: isDark ? theme.colorScheme.surface : Colors.grey[50],
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                child: _buildCalculationCard(
                  cartState,
                  theme,
                  isDark,
                  isInvoicePartiallyReversed: isInvoicePartiallyReversed,
                  totalCreditedAmt: totalCreditedAmt,
                  remainingNetBalance: remainingNetBalance,
                ),
              ),

              // Action Buttons Container
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                decoration: BoxDecoration(
                  color: isDark ? theme.colorScheme.surface : Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.05),
                      blurRadius: 10,
                      offset: const Offset(0, -5),
                    ),
                  ],
                ),
                child: SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Builder(
                        builder: (context) {
                          // CASE 1: Viewing a Credit Note (user shall ONLY be able to reprint the receipt)
                          if (isPreviewCreditNote) {
                            return SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: ElevatedButton.icon(
                                onPressed: () {
                                  final isCreditSettlement = (_creditNoteSettlementType ?? '').toUpperCase() == 'CREDIT';
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => InvoicePreviewScreen(
                                        invoiceId: cartState.originalDocumentId ?? 'N/A',
                                        customer: cartState.customer ?? {},
                                        subtotal: cartState.subtotal,
                                        discountAmount: cartState.totalDiscount,
                                        vatAmount: cartState.totalVat,
                                        grandTotal: cartState.grandTotal,
                                        paymentMethod: isCreditSettlement ? 'CREDIT ON ACCOUNT' : 'CASH REFUND',
                                        paymentStatus: isCreditSettlement ? 'ON ACCOUNT' : 'REFUNDED',
                                        items: cartState.cartItems,
                                        isCreditNote: true,
                                        creditNoteReason: _creditNoteReason,
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.print_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Reprint Credit Note Receipt',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.orange.shade800,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  elevation: 0,
                                ),
                              ),
                            );
                          }

                          // CASE 2: Viewing a Fully Reversed Invoice (user shall NOT reprint invoice, instead view credit note)
                          if (isInvoiceFullyReversed) {
                            return SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: ElevatedButton.icon(
                                onPressed: () {
                                  if (_linkedCreditNotes.isNotEmpty) {
                                    _showLinkedCreditNotesModal(context, _linkedCreditNotes);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('No linked credit note found locally for this reversed invoice.'),
                                        backgroundColor: Colors.red,
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(
                                  Icons.receipt_long_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                label: Text(
                                  _linkedCreditNotes.length > 1
                                      ? 'View Linked Credit Notes (${_linkedCreditNotes.length})'
                                      : (_linkedCreditNotes.isNotEmpty
                                          ? 'View Linked Credit Note (${_linkedCreditNotes.first['creditNoteId']})'
                                          : 'View Linked Credit Note'),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.orange.shade800,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  elevation: 0,
                                ),
                              ),
                            );
                          }

                          // CASE 3: Viewing a Partially Reversed Invoice (dual actions when not actively selecting more items to reverse)
                          if (isInvoicePartiallyReversed && _selectedReversalQuantities.isEmpty) {
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_linkedCreditNotes.isNotEmpty) ...[
                                  SizedBox(
                                    width: double.infinity,
                                    height: 48,
                                    child: ElevatedButton.icon(
                                      onPressed: () => _showLinkedCreditNotesModal(context, _linkedCreditNotes),
                                      icon: const Icon(
                                        Icons.receipt_long_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      label: Text(
                                        _linkedCreditNotes.length > 1
                                            ? 'View Credit Notes (${_linkedCreditNotes.length})'
                                            : 'View Credit Note (${_linkedCreditNotes.first['creditNoteId']})',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                          letterSpacing: 1.1,
                                        ),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.orange.shade800,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        elevation: 0,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                SizedBox(
                                  width: double.infinity,
                                  height: 48,
                                  child: OutlinedButton.icon(
                                    onPressed: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) => InvoicePreviewScreen(
                                            invoiceId: cartState.originalDocumentId ?? 'N/A',
                                            customer: cartState.customer ?? {},
                                            subtotal: cartState.subtotal,
                                            discountAmount: cartState.totalDiscount,
                                            vatAmount: cartState.totalVat,
                                            grandTotal: cartState.grandTotal,
                                            paymentMethod: 'INVOICE',
                                            paymentStatus: 'PAID (PARTIAL REV)',
                                            items: cartState.cartItems,
                                            isCreditNote: false,
                                            isPartiallyReversed: true,
                                            totalCreditedAmount: totalCreditedAmt,
                                            netBalanceDue: remainingNetBalance,
                                          ),
                                        ),
                                      );
                                    },
                                    icon: Icon(
                                      Icons.print_rounded,
                                      color: theme.primaryColor,
                                      size: 18,
                                    ),
                                    label: Text(
                                      'Reprint Invoice (Net ${_currencyFormat.format(remainingNetBalance)})',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: theme.primaryColor,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(color: theme.primaryColor),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }

                          // CASE 4: Standard Invoice / Credit Note Confirmation or Subsequent Reversal
                          final isCreditNote = cartState.config.mode.isCreditNote ||
                              cartState.config.isReturnOrCreditNote ||
                              cartState.transactionType == 'STANDALONE_CREDIT_NOTE' ||
                              cartState.transactionType == 'CREDIT_NOTE' ||
                              cartState.transactionType == 'RETURN' ||
                              cartState.transactionType == 'CUSTOMER_RETURN';
                          final isZeroAmount = !cartState.config.isSalesOrder && cartState.grandTotal <= 0;
                          final bool showConfirmButton = !cartState.config.requireItemSelectionForAction || _selectedReversalQuantities.isNotEmpty;

                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isZeroAmount && cartState.cartItems.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8.0),
                                  child: Text(
                                    isCreditNote
                                        ? ((cartState.transactionType == 'RETURN' || cartState.transactionType == 'CUSTOMER_RETURN')
                                            ? 'Return refund amount must be greater than zero.'
                                            : 'Credit note amount must be greater than zero.')
                                        : 'Invoice amount must be greater than zero.',
                                    style: const TextStyle(
                                      color: Colors.red,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              if (showConfirmButton)
                                SizedBox(
                                  width: double.infinity,
                                  height: 48,
                                  child: ElevatedButton.icon(
                                    onPressed: (cartState.cartItems.isEmpty || isZeroAmount)
                                        ? null
                                        : () async {
                                        // 1. Sales order conversion and saving never require lot numbers
                                        if (cartState.transactionType == 'VIEW_SI_SALES_ORDER') {
                                          _handleOrderConversion(context, cartState);
                                          return;
                                        }

                                        if (cartState.transactionType == 'SI_SALES_ORDER') {
                                          _saveSalesOrder(context, cartState);
                                          return;
                                        }

                                        // 2. Lot number validation applies ONLY at the final Invoice confirmation level
                                        if (cartState.transactionType == 'INVOICE') {
                                          final missingLotItems = cartState.cartItems.where((i) => i.isFoc && i.lotNumber.isEmpty);
                                          if (missingLotItems.isNotEmpty) {
                                            showDialog(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                title: const Text('Missing Lot Number'),
                                                content: const Text('Please assign a lot number to all Free of Charge (FOC) items before confirming payment.'),
                                                actions: [
                                                  TextButton(
                                                    onPressed: () => Navigator.pop(ctx),
                                                    child: const Text('OK'),
                                                  ),
                                                ],
                                              ),
                                            );
                                            return;
                                          }
                                        }

                                        if (cartState.config.requireItemSelectionForAction) {
                                          final selectedItems = _selectedReversalQuantities.entries.map((e) {
                                            final originalItem = cartState.cartItems[e.key];
                                            return originalItem.copyWith(
                                              quantity: e.value,
                                            );
                                          }).toList();

                                          final originalCartItems = List<CartItem>.from(cartState.cartItems);
                                          final originalTxType = cartState.transactionType;
                                          final originalConfig = cartState.config;
                                          final originalDocId = cartState.originalDocumentId;

                                          context.read<SalesInvoiceBloc>().add(PrepareReversalCreditNote(
                                            items: selectedItems,
                                            originalInvoiceId: cartState.originalDocumentId ?? '',
                                            category: _isReturnTransaction ? 3 : 2,
                                            isReturn: _isReturnTransaction,
                                            returnCondition: _isReturnTransaction ? _selectedReturnCondition.id : null,
                                            returnStockStatus: _isReturnTransaction ? _selectedReturnCondition.stockStatus : null,
                                          ));

                                          await context.push(
                                            AppRoutes.paymentProcessing,
                                            extra: true, // isCreditNoteRefund
                                          );

                                          if (context.mounted) {
                                            final currentCart = context.read<SalesInvoiceBloc>().state;
                                            final bool isCartEmpty = currentCart is! SalesInvoiceLoaded || currentCart.cartItems.isEmpty;
                                            if (isCartEmpty) {
                                              if (Navigator.of(context).canPop()) {
                                                Navigator.of(context).pop(true);
                                              }
                                              return;
                                            }

                                            context.read<SalesInvoiceBloc>().add(RestoreOriginalInvoice(
                                              cartItems: originalCartItems,
                                              transactionType: originalTxType,
                                              config: originalConfig,
                                              originalDocumentId: originalDocId,
                                            ));
                                          }
                                          return;
                                        }

// Handled above before lot number validation

                                        await context.push(
                                          AppRoutes.paymentProcessing,
                                          extra: isCreditNote,
                                        );
                                        if (context.mounted) {
                                          final currentCart = context.read<SalesInvoiceBloc>().state;
                                          final bool isCartEmpty = currentCart is! SalesInvoiceLoaded || currentCart.cartItems.isEmpty;
                                          if (isCartEmpty && Navigator.of(context).canPop()) {
                                            Navigator.of(context).pop(true);
                                          }
                                        }
                                      },
                                    icon: Icon(
                                      _getConfirmIcon(cartState.config),
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                    label: Text(
                                      _getConfirmText(cartState.config, _countSelectedGroups(cartState.cartItems)),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: theme.primaryColor,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      elevation: 0,
                                    ),
                                  ),
                                ),
                              if (cartState.config.showReprintButton) ...[
                                if (showConfirmButton) const SizedBox(height: 8),
                                SizedBox(
                                  width: double.infinity,
                                  height: 48,
                                  child: OutlinedButton.icon(
                                    onPressed: () {
                                      final isCn = (cartState.config.mode.isCreditNote ||
                                              cartState.transactionType == 'PREVIEW_CREDIT_NOTE') &&
                                          cartState.transactionType != 'PREVIEW_INVOICE';
                                      final isCreditSettlement = (_creditNoteSettlementType ?? '').toUpperCase() == 'CREDIT';
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) => InvoicePreviewScreen(
                                            invoiceId: cartState.originalDocumentId ?? 'N/A',
                                            customer: cartState.customer ?? {},
                                            subtotal: cartState.subtotal,
                                            discountAmount: cartState.totalDiscount,
                                            vatAmount: cartState.totalVat,
                                            grandTotal: cartState.grandTotal,
                                            paymentMethod: isCn
                                                ? (isCreditSettlement ? 'CREDIT ON ACCOUNT' : 'CASH REFUND')
                                                : 'INVOICE',
                                            paymentStatus: isCn
                                                ? (isCreditSettlement ? 'ON ACCOUNT' : 'REFUNDED')
                                                : 'PAID',
                                            items: cartState.cartItems,
                                            isCreditNote: isCn,
                                          ),
                                        ),
                                      );
                                    },
                                    icon: Icon(
                                      Icons.print_rounded,
                                      color: theme.primaryColor,
                                      size: 18,
                                    ),
                                    label: Text(
                                      ((cartState.config.mode.isCreditNote ||
                                                  cartState.transactionType == 'PREVIEW_CREDIT_NOTE') &&
                                              cartState.transactionType != 'PREVIEW_INVOICE')
                                          ? 'Reprint Credit Note Receipt'
                                          : 'Reprint Invoice Receipt',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: theme.primaryColor,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(color: theme.primaryColor),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }

  Future<void> _confirmExitOrderSummary(
    SalesInvoiceLoaded cartState, {
    required bool isGoingHome,
  }) async {
    final bool? shouldLeave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange),
            SizedBox(width: 8),
            Expanded(child: Text('Leave Order Summary?')),
          ],
        ),
        content: const Text(
          'Are you sure you want to leave Order Summary? All unsaved progress may be lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('STAY'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('LEAVE'),
          ),
        ],
      ),
    );

    if (shouldLeave == true && mounted) {
      setState(() => _allowProgrammaticPop = true);
      if (!cartState.config.requireItemSelectionForAction) {
        context.read<SalesInvoiceBloc>().add(ClearCart());
      } else {
        _selectedReversalQuantities.clear();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (isGoingHome) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        } else if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }
  }

  IconData _getConfirmIcon(TransactionConfig config) {
    if (config.requireItemSelectionForAction && _selectedReversalQuantities.isNotEmpty) {
      return _isReturnTransaction ? Icons.inventory_2_rounded : Icons.receipt_long_rounded;
    }
    return config.confirmIcon;
  }

  String _getConfirmText(TransactionConfig config, int selectedCount) {
    if (config.requireItemSelectionForAction && selectedCount > 0) {
      final itemStr = '$selectedCount ${selectedCount == 1 ? "item" : "items"}';
      return _isReturnTransaction
          ? 'Process Return ($itemStr)'
          : 'Reverse as Credit Note ($itemStr)';
    }
    return config.confirmButtonText;
  }

  Future<void> _saveSalesOrder(BuildContext context, SalesInvoiceLoaded cartState) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final deliveryDate = cartState.deliveryDate ?? today;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final service = SISalesOrderService();
      await service.saveSalesOrder(
        customer: cartState.customer!,
        items: cartState.cartItems,
        totalAmount: cartState.grandTotal,
        deliveryDate: deliveryDate.toIso8601String(),
      );

      if (context.mounted) {
        Navigator.pop(context); // close dialog
        
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sales Order saved successfully.'),
            backgroundColor: Colors.green,
          ),
        );
        
        context.read<SalesInvoiceBloc>().add(ClearCart());
        Navigator.pop(context, true); // return true so CustomerSelectionScreen pops back to SalesOrdersListScreen
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.pop(context); // close dialog
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save Sales Order: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _handleOrderConversion(BuildContext context, SalesInvoiceLoaded cartState) async {
    final theme = Theme.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    // 1. Show loading spinner while preparing conversion
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final repo = SalesInvoiceProductRepository(context.read<NetworkService>());
      final siteCode = await SecureStorageService().getSiteCode();
      final pricingEngine = PricingEngineService();
      final vatCalculator = VatCalculatorService();

      // 2. Resolve customer details
      final customerCode = cartState.customer?['code']?.toString() ??
          cartState.customer?['customerCode']?.toString() ??
          '';
      Map<String, dynamic> resolvedCustomer = cartState.customer ?? {};
      if (customerCode.isNotEmpty) {
        final dbCustomer = await LocalDatabaseHelper.instance.getSalesInvoiceCustomerByCode(customerCode);
        if (dbCustomer != null) {
          resolvedCustomer = Map<String, dynamic>.from(dbCustomer);
        }
      }

      final customerTaxRule = resolvedCustomer['taxRule']?.toString() ?? '';
      final bcgcod = resolvedCustomer['bcgcod']?.toString() ?? '';
      final tsccod = resolvedCustomer['tsccod']?.toString() ?? '';
      final bpcsho = (resolvedCustomer['bpcsho'] ?? resolvedCustomer['Bpcsho'])?.toString() ?? '';
      final int? facilityFlag = resolvedCustomer['facilityFlag'] != null
          ? int.tryParse(resolvedCustomer['facilityFlag'].toString())
          : (resolvedCustomer['FacilityFlag'] != null
              ? int.tryParse(resolvedCustomer['FacilityFlag'].toString())
              : null);

      // 3. Bulletproof Non-FOC Filtering: Strip any pre-existing FOC lines from the order
      // Only keep genuine ordered products for live recalculation
      List<CartItem> orderedItems = cartState.cartItems
          .where((i) => !i.isFoc)
          .toList();

      if (orderedItems.isEmpty) {
        Navigator.pop(context); // Close spinner
        scaffoldMessenger.showSnackBar(
          const SnackBar(
            content: Text('No products found in the order to convert.'),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }

      // Pre-fetch sellable ('A') stock details in assigned lorry for all unique SKUs in ordered items
      final Map<String, List<SalesInvoiceItemStockModel>> stockBySku = {};
      for (final item in orderedItems) {
        final sku = item.product.sku;
        if (!stockBySku.containsKey(sku)) {
          stockBySku[sku] = await repo.getSalesInvoiceItemStockDetails(
            sku,
            siteCode: siteCode,
            stockStatus: 'A',
          );
        }
      }

      if (!context.mounted) return;

      // 4. Warehouse Stock Verification for Ordered Items
      final List<Map<String, dynamic>> stockIssues = [];
      for (final item in orderedItems) {
        final sku = item.product.sku;
        final stocks = stockBySku[sku] ?? [];
        final availableStock = stocks.fold<double>(0.0, (sum, s) => sum + s.totalQty);
        if (availableStock <= 0.0001) {
          stockIssues.add({
            'item': item,
            'reason': 'Out of Stock (Available: 0, Requested: ${item.quantity})',
            'available': 0.0,
            'isZero': true,
          });
        } else if (availableStock < item.quantity) {
          stockIssues.add({
            'item': item,
            'reason': 'Insufficient Stock (Available: $availableStock, Requested: ${item.quantity})',
            'available': availableStock,
            'isZero': false,
          });
        }
      }

      if (stockIssues.isNotEmpty) {
        Navigator.pop(context); // Close spinner for user decision
        final bool? userChoice = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogCtx) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange),
                SizedBox(width: 8),
                Text('Stock Discrepancy Found'),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'The following ordered products do not have full stock available in the warehouse:',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  ...stockIssues.map((issue) {
                    final CartItem ci = issue['item'] as CartItem;
                    final bool isZero = issue['isZero'] as bool;
                    final double avail = issue['available'] as double;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isZero ? Colors.red.withOpacity(0.08) : Colors.orange.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: isZero ? Colors.red.withOpacity(0.4) : Colors.orange.withOpacity(0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ci.product.name,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'SKU: ${ci.product.sku} • Ordered: ${ci.quantity} • In Stock: $avail',
                            style: TextStyle(
                              fontSize: 12,
                              color: isZero ? Colors.red.shade700 : Colors.orange.shade800,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            isZero ? 'Line will be removed' : 'Line will be adjusted to available $avail',
                            style: TextStyle(
                              fontSize: 11,
                              fontStyle: FontStyle.italic,
                              color: isZero ? Colors.red.shade600 : Colors.orange.shade700,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  const Text(
                    'Would you like to proceed with the available quantities or cancel conversion?',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: const Text('CANCEL'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogCtx, true),
                style: ElevatedButton.styleFrom(backgroundColor: theme.primaryColor),
                child: const Text('PROCEED WITH AVAILABLE', style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        );

        if (userChoice != true) return; // User cancelled

        final List<CartItem> adjustedOrderedItems = [];
        for (final item in orderedItems) {
          final issue = stockIssues.firstWhere(
            (iss) => (iss['item'] as CartItem).product.sku == item.product.sku,
            orElse: () => {},
          );
          if (issue.isNotEmpty) {
            final double avail = issue['available'] as double;
            if (avail > 0.0001) {
              adjustedOrderedItems.add(item.copyWith(quantity: avail));
            }
          } else {
            adjustedOrderedItems.add(item);
          }
        }
        orderedItems = adjustedOrderedItems;

        if (orderedItems.isEmpty) {
          scaffoldMessenger.showSnackBar(
            const SnackBar(
              content: Text('No items remaining with available stock. Conversion aborted.'),
              backgroundColor: Colors.red,
            ),
          );
          return;
        }

        if (!context.mounted) return;
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => const Center(child: CircularProgressIndicator()),
        );
      }

      // 5. Live Price, Discount, VAT Calculation & Multi-Lot Auto-Allocation
      final List<CartItem> finalInvoiceItems = [];
      final List<Map<String, dynamic>> qualifiedFocList = [];
      final Map<String, Map<String, double>> reservedBySku = {};

      for (final item in orderedItems) {
        final stocks = stockBySku[item.product.sku] ??
            await repo.getSalesInvoiceItemStockDetails(
              item.product.sku,
              siteCode: siteCode,
              stockStatus: 'A',
            );
        stockBySku[item.product.sku] = stocks;
        final itemTaxLevel = stocks.isNotEmpty ? stocks.first.taxLevel : '';

        final pricingResult = await pricingEngine.resolvePrice(
          customerCode: customerCode,
          bcgcod: bcgcod,
          tsccod: tsccod,
          bpcsho: bpcsho,
          facilityFlag: facilityFlag,
          sku: item.product.sku,
          qty: item.quantity,
          siteCode: siteCode,
        );

        final vatDetails = await vatCalculator.resolveVatDetails(customerTaxRule, itemTaxLevel);

        final skuReserved = reservedBySku.putIfAbsent(item.product.sku, () => {});
        final allocations = SalesInvoiceProductRepository.allocateAcrossLoadedLots(
          stocks,
          requestedQty: item.quantity,
          preferredLot: item.lotNumber.isNotEmpty ? item.lotNumber : null,
          reservedQtyByLotKey: skuReserved,
        );

        if (allocations.isEmpty) {
          final defaultLot = stocks.isNotEmpty ? stocks.first.lotNumber : item.lotNumber;
          final defaultWarehouse = stocks.isNotEmpty ? stocks.first.warehouse : item.warehouse;
          final defaultLocation = stocks.isNotEmpty ? stocks.first.location : item.location;
          final defaultWarehouseName = stocks.isNotEmpty ? stocks.first.warehouseName : item.warehouseName;
          final defaultLocationType = stocks.isNotEmpty ? stocks.first.locationType : item.locationType;

          finalInvoiceItems.add(
            item.copyWith(
              basePrice: pricingResult.basePrice,
              discountPercent: pricingResult.discountPct,
              discountAmountFlat: pricingResult.discountAmountFlat,
              vatRatePercent: vatDetails.rate,
              taxRule: vatDetails.code.isNotEmpty ? vatDetails.code : item.taxRule,
              pricingSource: pricingResult.source,
              priceListCode: pricingResult.priceListCode,
              reasonType: pricingResult.reasonType,
              lotNumber: item.lotNumber.isNotEmpty ? item.lotNumber : defaultLot,
              warehouse: item.warehouse.isNotEmpty ? item.warehouse : defaultWarehouse,
              warehouseName: item.warehouseName.isNotEmpty ? item.warehouseName : defaultWarehouseName,
              location: item.location.isNotEmpty ? item.location : defaultLocation,
              locationType: item.locationType.isNotEmpty ? item.locationType : defaultLocationType,
              stockStatus: StockStatus.codeApproved,
            ),
          );
        } else {
          double allocatedFlatSoFar = 0.0;
          final totalAllocQty = allocations.fold<double>(0.0, (s, a) => s + a.allocatedQty);
          for (int i = 0; i < allocations.length; i++) {
            final alloc = allocations[i];
            final lotKey = SalesInvoiceProductRepository.lotAllocationKey(
              alloc.lotNumber,
              alloc.warehouse,
              alloc.location,
            );
            skuReserved[lotKey] = (skuReserved[lotKey] ?? 0.0) + alloc.allocatedQty;

            final double lineFlatDisc;
            if (pricingResult.discountAmountFlat <= 0 || allocations.length == 1) {
              lineFlatDisc = pricingResult.discountAmountFlat;
            } else if (i == allocations.length - 1) {
              lineFlatDisc = double.parse(
                (pricingResult.discountAmountFlat - allocatedFlatSoFar)
                    .clamp(0.0, pricingResult.discountAmountFlat)
                    .toStringAsFixed(2),
              );
            } else {
              final share = totalAllocQty > 0 ? (alloc.allocatedQty / totalAllocQty) : 0.0;
              lineFlatDisc = double.parse(
                (pricingResult.discountAmountFlat * share).toStringAsFixed(2),
              );
              allocatedFlatSoFar += lineFlatDisc;
            }

            finalInvoiceItems.add(
              item.copyWith(
                quantity: alloc.allocatedQty,
                basePrice: pricingResult.basePrice,
                discountPercent: pricingResult.discountPct,
                discountAmountFlat: lineFlatDisc,
                vatRatePercent: vatDetails.rate,
                taxRule: vatDetails.code.isNotEmpty ? vatDetails.code : item.taxRule,
                pricingSource: pricingResult.source,
                priceListCode: pricingResult.priceListCode,
                reasonType: pricingResult.reasonType,
                lotNumber: alloc.lotNumber,
                warehouse: alloc.warehouse,
                warehouseName: alloc.warehouseName,
                location: alloc.location,
                locationType: alloc.locationType,
                stockStatus: StockStatus.fromCode(alloc.stockStatus).code,
              ),
            );
          }
        }

        if (pricingResult.hasFoc && pricingResult.focQuantity > 0 && pricingResult.focItemSku.isNotEmpty) {
          qualifiedFocList.add({
            'mainItem': item,
            'focSku': pricingResult.focItemSku,
            'focQty': pricingResult.focQuantity,
          });
        }
      }

      // 6. Process Qualified Fresh FOC Items (Multi-Lot & Intelligent Stock Handling)
      for (final focEntry in qualifiedFocList) {
        final String focSku = focEntry['focSku'] as String;
        final double focQty = focEntry['focQty'] as double;
        final CartItem mainItem = focEntry['mainItem'] as CartItem;

        final focStocks = stockBySku[focSku] ??
            await repo.getSalesInvoiceItemStockDetails(
              focSku,
              siteCode: siteCode,
              stockStatus: 'A',
            );
        stockBySku[focSku] = focStocks;
        final focReserved = reservedBySku.putIfAbsent(focSku, () => {});

        double remainingForFoc = 0.0;
        for (final s in focStocks) {
          final k = SalesInvoiceProductRepository.lotAllocationKey(s.lotNumber, s.warehouse, s.location);
          final net = s.totalQty - (focReserved[k] ?? 0.0);
          if (net > 0) remainingForFoc += net;
        }
        final double totalRawAvail = focStocks.fold<double>(0.0, (s, l) => s + l.totalQty);
        final bool isSameSkuFoc = focSku == mainItem.product.sku;
        final focProductModel = await repo.getProductByItemCode(
          focSku,
          siteCode: siteCode,
          stockStatus: 'A',
        );
        final String giftName = focProductModel?.name ?? (focSku == mainItem.product.sku ? mainItem.product.name : focSku);

        double qtyToAllocateFoc = 0.0;
        if (remainingForFoc <= 0.0001) {
          if (isSameSkuFoc) {
            if (context.mounted) {
              Navigator.pop(context); // Close spinner for alert
              await showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Free Promotion Unavailable'),
                  content: Text(
                    'Purchasing ${mainItem.product.name} qualifies for ${focQty % 1 == 0 ? focQty.toInt() : focQty}x free unit(s), but all available stock ($totalRawAvail) is reserved for your ordered quantity. Free item cannot be added.',
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
                  ],
                ),
              );
              if (context.mounted) {
                showDialog(context: context, barrierDismissible: false, builder: (ctx) => const Center(child: CircularProgressIndicator()));
              }
            }
          } else {
            if (context.mounted) {
              Navigator.pop(context);
              final bool? proceedWithoutGift = await showDialog<bool>(
                context: context,
                barrierDismissible: false,
                builder: (ctx) => AlertDialog(
                  title: const Row(
                    children: [
                      Icon(Icons.card_giftcard, color: Colors.orange),
                      SizedBox(width: 8),
                      Text('Free Gift Out of Stock'),
                    ],
                  ),
                  content: Text(
                    'Purchasing ${mainItem.product.name} qualifies for a promotional free gift:\n\n'
                    '• ${focQty % 1 == 0 ? focQty.toInt() : focQty}x $giftName (SKU: $focSku) [FREE]\n\n'
                    'However, this free gift is currently OUT OF STOCK in the warehouse.\n\n'
                    'Would you like to proceed with the invoice without the free gift, or cancel the conversion?',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('CANCEL CONVERSION'),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(backgroundColor: theme.primaryColor),
                      child: const Text('PROCEED WITHOUT GIFT', style: TextStyle(color: Colors.white)),
                    ),
                  ],
                ),
              );

              if (proceedWithoutGift != true) {
                return;
              }
              if (context.mounted) {
                showDialog(context: context, barrierDismissible: false, builder: (ctx) => const Center(child: CircularProgressIndicator()));
              }
            }
          }
        } else if (remainingForFoc < focQty) {
          qtyToAllocateFoc = remainingForFoc;
          if (context.mounted) {
            Navigator.pop(context);
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(isSameSkuFoc ? 'Partial Free Promotion Added' : 'Partial Free Gift Stock'),
                content: Text(
                  isSameSkuFoc
                      ? 'Purchasing ${mainItem.product.name} qualifies for ${focQty % 1 == 0 ? focQty.toInt() : focQty}x free unit(s), but only $remainingForFoc unit(s) remain in stock after fulfilling ordered items. Adding $remainingForFoc free unit(s).'
                      : 'Free promotional item $giftName (SKU: $focSku) only has $remainingForFoc available in stock. Adding $remainingForFoc free unit(s).',
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
                ],
              ),
            );
            if (context.mounted) {
              showDialog(context: context, barrierDismissible: false, builder: (ctx) => const Center(child: CircularProgressIndicator()));
            }
          }
        } else {
          qtyToAllocateFoc = focQty;
        }

        if (qtyToAllocateFoc > 0.0001) {
          final focAllocs = SalesInvoiceProductRepository.allocateAcrossLoadedLots(
            focStocks,
            requestedQty: qtyToAllocateFoc,
            preferredLot: isSameSkuFoc && mainItem.lotNumber.isNotEmpty ? mainItem.lotNumber : null,
            reservedQtyByLotKey: focReserved,
          );
          for (final focAlloc in focAllocs) {
            final k = SalesInvoiceProductRepository.lotAllocationKey(
              focAlloc.lotNumber,
              focAlloc.warehouse,
              focAlloc.location,
            );
            focReserved[k] = (focReserved[k] ?? 0.0) + focAlloc.allocatedQty;

            finalInvoiceItems.add(
              CartItem(
                product: focProductModel ??
                    SalesInvoiceProductModel(
                      sku: focSku,
                      name: giftName,
                      stockQty: totalRawAvail,
                      warehouse: focAlloc.warehouse,
                      salesUnit: focAlloc.salesUnit,
                      stockStatus: StockStatus.codeApproved,
                    ),
                quantity: focAlloc.allocatedQty,
                basePrice: 0.0,
                discountPercent: 0.0,
                vatRatePercent: 0.0,
                taxRule: 'VAT0',
                isFoc: true,
                mainItemSku: mainItem.product.sku,
                pricingSource: 'FOC',
                lotNumber: focAlloc.lotNumber,
                warehouse: focAlloc.warehouse,
                warehouseName: focAlloc.warehouseName,
                location: focAlloc.location,
                locationType: focAlloc.locationType,
                stockStatus: StockStatus.codeApproved,
              ),
            );
          }
        }
      }

      if (context.mounted) Navigator.pop(context); // Close spinner

      context.read<SalesInvoiceBloc>().add(
        InitializeTransaction(
          transactionType: 'INVOICE',
          originalDocumentId: cartState.originalDocumentId,
          customer: resolvedCustomer,
          cartItems: finalInvoiceItems,
        ),
      );

      scaffoldMessenger.showSnackBar(
        const SnackBar(
          content: Text('Order converted to Invoice with live pricing. Please proceed to payment.'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).popUntil((route) => route is! PopupRoute || !route.isCurrent);
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text('Error during order conversion: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Widget _buildDeliveryDateCard(
    BuildContext context,
    SalesInvoiceLoaded cartState,
    bool isDark,
  ) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final deliveryDate = cartState.deliveryDate ?? today;

    final bool isToday = deliveryDate.year == today.year &&
        deliveryDate.month == today.month &&
        deliveryDate.day == today.day;
    final bool isTomorrow = deliveryDate.year == today.add(const Duration(days: 1)).year &&
        deliveryDate.month == today.add(const Duration(days: 1)).month &&
        deliveryDate.day == today.add(const Duration(days: 1)).day;

    String dateSuffix = '';
    if (isToday) {
      dateSuffix = ' (Today)';
    } else if (isTomorrow) {
      dateSuffix = ' (Tomorrow)';
    }

    final formattedDate = '${DateFormat('EEE, dd MMM yyyy').format(deliveryDate)}$dateSuffix';

    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.primaryColor.withOpacity(0.35),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _pickDeliveryDate(context, cartState),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.primaryColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.local_shipping_outlined,
                    color: theme.primaryColor,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'DELIVERY DATE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: isDark ? Colors.grey[400] : Colors.grey[600],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        formattedDate,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.grey[800] : Colors.grey[100],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark ? Colors.white12 : Colors.black12,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.calendar_month_outlined,
                        size: 16,
                        color: theme.primaryColor,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Change',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: theme.primaryColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickDeliveryDate(BuildContext context, SalesInvoiceLoaded cartState) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final currentSelected = cartState.deliveryDate ?? today;
    final initial = currentSelected.isBefore(today) ? today : currentSelected;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: 'SELECT DELIVERY DATE',
      confirmText: 'SET DATE',
    );

    if (picked != null && context.mounted) {
      context.read<SalesInvoiceBloc>().add(SetDeliveryDate(picked));
    }
  }

  Widget _buildLineItemCard(
    BuildContext context,
    ConsolidatedCartGroup group,
    bool isDark,
    SalesInvoiceLoaded cartState,
  ) {
    final theme = Theme.of(context);
    final config = cartState.config;
    final item = group.displayItem;
    final rawPrimaryItem = cartState.cartItems[group.primaryIndex];
    final isFocMissingLot = item.isFoc &&
        group.sourceIndices.any((i) => cartState.cartItems[i].lotNumber.isEmpty) &&
        cartState.transactionType == 'INVOICE';
    final isSelected = group.sourceIndices.any((i) => _selectedReversalQuantities.containsKey(i));
    final selectedQty = isSelected
        ? group.sourceIndices.fold<double>(
            0.0,
            (sum, i) => sum + (_selectedReversalQuantities[i] ?? 0.0),
          )
        : item.quantity;
    final isViewOnly = !config.canRemoveItems;
    final double lineGross = item.basePrice * item.quantity;
    final double lineDiscount = group.totalDiscountAmount;
    final bool hasDiscount = !config.isSalesOrder && lineDiscount > 0.004;
    final String discountPctStr = item.discountPercent > 0
        ? '${item.discountPercent.toStringAsFixed(item.discountPercent % 1 == 0 ? 0 : 2)}%'
        : '';

    return Material(
      color: isSelected
          ? (isDark ? theme.primaryColor.withOpacity(0.15) : theme.primaryColor.withOpacity(0.06))
          : (isDark ? Colors.grey[900] : Colors.white),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: isSelected ? theme.primaryColor : Colors.grey.withOpacity(0.2),
          width: isSelected ? 2 : 1,
        ),
      ),
      elevation: isDark ? 0 : 0.5,
      shadowColor: Colors.black.withOpacity(0.05),
      child: InkWell(
        onTap: config.requireItemSelectionForAction
            ? () {
                if (isSelected) {
                  _showGroupQtyInputDialog(context, group, cartState.cartItems);
                } else {
                  setState(() {
                    _setGroupReversalQuantity(group, cartState.cartItems, item.quantity);
                  });
                }
              }
            : (isViewOnly
                ? null
                : () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => AddItemDetailScreen(
                          product: rawPrimaryItem.product,
                          existingItem: rawPrimaryItem,
                          editingIndex: group.primaryIndex,
                          fromProductSelection: !item.isFoc,
                        ),
                      ),
                    );
                  }),
        onLongPress: config.requireItemSelectionForAction
            ? () {
                setState(() {
                  if (isSelected) {
                    _setGroupReversalQuantity(group, cartState.cartItems, 0.0);
                  } else {
                    _setGroupReversalQuantity(group, cartState.cartItems, item.quantity);
                  }
                });
              }
            : (isViewOnly
                ? null
                : () {
                    if (item.isFoc) {
                      String parentName = item.mainItemSku ?? 'the main product';
                      for (final ci in cartState.cartItems) {
                        if (!ci.isFoc && ci.product.sku == item.mainItemSku) {
                          parentName = ci.product.name;
                          break;
                        }
                      }
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '🎁 Free promotional item (FOC) is locked. It can only be removed by adjusting or removing $parentName.',
                          ),
                          backgroundColor: Colors.orange.shade800,
                          duration: const Duration(seconds: 3),
                        ),
                      );
                      return;
                    }

                    final bool hasLinkedFoc = cartState.cartItems.any(
                      (ci) => ci.isFoc && ci.mainItemSku == item.product.sku,
                    );

                    showDialog(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Remove Product'),
                        content: Text(
                          hasLinkedFoc
                              ? 'Are you sure you want to remove ${item.product.name} from the order?\n\nNote: The linked Free (FOC) promotional item will also be removed.'
                              : 'Are you sure you want to remove ${item.product.name} from the order?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('CANCEL'),
                          ),
                          TextButton(
                            onPressed: () {
                              context.read<SalesInvoiceBloc>().add(RemoveCartItems(group.sourceIndices));
                              Navigator.pop(ctx);
                            },
                            child: const Text(
                              'REMOVE',
                              style: TextStyle(color: Colors.red),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isSelected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: theme.primaryColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check, size: 12, color: Colors.white),
                            SizedBox(width: 4),
                            Text(
                              'Selected for Reversal',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        'Tap to edit qty',
                        style: TextStyle(
                          fontSize: 11,
                          fontStyle: FontStyle.italic,
                          color: theme.primaryColor,
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      item.product.name,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  RichText(
                    text: TextSpan(
                      children: [
                        TextSpan(
                          text: config.isSalesOrder ? '' : _currencyFormat.format(item.basePrice),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        TextSpan(
                          text:
                              config.isSalesOrder ? '' : ' /${item.product.salesUnit.isNotEmpty ? item.product.salesUnit : 'ea'}',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey[500],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'SKU: ${item.product.sku}',
                          style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                        ),
                        if (item.lotNumber.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: (isDark ? Colors.white : Colors.blueGrey)
                                  .withValues(alpha: isDark ? 0.08 : 0.09),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.inventory_2_outlined,
                                  size: 11,
                                  color: isDark ? Colors.grey[400] : Colors.blueGrey[600],
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'LOT ${item.lotNumber}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? Colors.grey[300] : Colors.blueGrey[700],
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (config.isReturnOrCreditNote ||
                            config.mode.isCreditNote ||
                            cartState.transactionType == 'PREVIEW_CREDIT_NOTE' ||
                            _isReturnTransaction ||
                            cartState.returnCondition != null)
                          Builder(
                            builder: (_) {
                              final StockStatus cardStatus;
                              if (_isReturnTransaction) {
                                cardStatus = _selectedReturnCondition.status;
                              } else if (StockStatus.fromCode(item.stockStatus) != StockStatus.approved) {
                                cardStatus = StockStatus.fromCode(item.stockStatus);
                              } else if (StockStatus.fromCode(item.product.stockStatus) != StockStatus.approved) {
                                cardStatus = StockStatus.fromCode(item.product.stockStatus);
                              } else if ((cartState.returnStockStatus ?? '').isNotEmpty) {
                                cardStatus = StockStatus.fromCode(cartState.returnStockStatus);
                              } else {
                                cardStatus = StockStatus.approved;
                              }
                              final statusColor = cardStatus.badgeColor(isDark: isDark);
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: statusColor.withValues(alpha: 0.55)),
                                ),
                                child: Text(
                                  'STATUS ${cardStatus.code}',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: statusColor,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                  if (hasDiscount)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: Colors.redAccent.withOpacity(0.4)),
                      ),
                      child: Text(
                        discountPctStr.isNotEmpty
                            ? 'Disc $discountPctStr (-${_currencyFormat.format(lineDiscount)})'
                            : 'Disc -${_currencyFormat.format(lineDiscount)}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.redAccent,
                        ),
                      ),
                    ),
                ],
              ),
              if (item.isFoc)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: isFocMissingLot ? Colors.orange.withOpacity(0.1) : Colors.green.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: isFocMissingLot ? Colors.orange : Colors.green),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isFocMissingLot ? Icons.warning_amber_rounded : Icons.check_circle,
                          color: isFocMissingLot ? Colors.orange : Colors.green,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          isFocMissingLot
                              ? 'Missing Lot Number - Tap to assign'
                              : (config.isSalesOrder ? 'FOC Item (Order Copy)' : 'FOC Applied'),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: isFocMissingLot ? Colors.orange : Colors.green,
                          ),
                        ),
                        if (!isFocMissingLot) ...[
                          const SizedBox(width: 6),
                          Icon(
                            config.isSalesOrder ? Icons.info_outline : Icons.lock_outline,
                            size: 11,
                            color: Colors.green.shade700,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            config.isSalesOrder ? 'FYI Only' : 'Auto-Managed',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: Colors.green.shade700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              if (config.requireItemSelectionForAction && isSelected) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Qty: ',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.grey[600],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.remove_circle_outline, size: 20),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              color: selectedQty > 1 ? theme.primaryColor : Colors.grey,
                              onPressed: selectedQty > 1
                                  ? () {
                                      setState(() {
                                        _setGroupReversalQuantity(group, cartState.cartItems, selectedQty - 1);
                                      });
                                    }
                                  : null,
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () => _showGroupQtyInputDialog(context, group, cartState.cartItems),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  border: Border.all(color: theme.primaryColor),
                                  borderRadius: BorderRadius.circular(4),
                                  color: theme.primaryColor.withOpacity(0.12),
                                ),
                                child: Text(
                                  selectedQty % 1 == 0 ? selectedQty.toInt().toString() : selectedQty.toStringAsFixed(2),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: theme.primaryColor,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              icon: const Icon(Icons.add_circle_outline, size: 20),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              color: selectedQty < item.quantity ? theme.primaryColor : Colors.grey,
                              onPressed: selectedQty < item.quantity
                                  ? () {
                                      setState(() {
                                        _setGroupReversalQuantity(group, cartState.cartItems, selectedQty + 1);
                                      });
                                    }
                                  : null,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '(Max: ${item.quantity % 1 == 0 ? item.quantity.toInt() : item.quantity})',
                              style: TextStyle(fontSize: 11, color: Colors.grey[500]),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: config.isSalesOrder ? '' : 'Total: ',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey[600],
                            ),
                          ),
                          TextSpan(
                            text: config.isSalesOrder ? '' : _currencyFormat.format(item.basePrice * selectedQty),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: theme.primaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: 'Qty: ',
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.grey[600],
                            ),
                          ),
                          TextSpan(
                            text: '${item.quantity % 1 == 0 ? item.quantity.toInt() : item.quantity}${config.isSalesOrder && item.product.salesUnit.isNotEmpty ? " ${item.product.salesUnit}" : ""}',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasDiscount)
                          Text(
                            _currencyFormat.format(lineGross),
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey[500],
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        RichText(
                          text: TextSpan(
                            children: [
                              TextSpan(
                                text: config.isSalesOrder ? '' : 'Total: ',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Colors.grey[600],
                                ),
                              ),
                              TextSpan(
                                text: config.isSalesOrder ? '' : _currencyFormat.format(group.totalAmount),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: theme.primaryColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalculationCard(
    SalesInvoiceLoaded cart,
    ThemeData theme,
    bool isDark, {
    bool isInvoicePartiallyReversed = false,
    double totalCreditedAmt = 0.0,
    double remainingNetBalance = 0.0,
  }) {
    if (cart.config.isSalesOrder) {
      final totalUnits = cart.cartItems.fold<double>(0.0, (sum, item) => sum + item.quantity);
      final totalLines = consolidateCartItemsForDisplay(cart.cartItems).length;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.blueGrey.withOpacity(0.3)),
          boxShadow: isDark
              ? []
              : [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.02),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.receipt_outlined,
                  size: 16,
                  color: theme.primaryColor,
                ),
                const SizedBox(width: 6),
                Text(
                  'Sales Order Overview',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: theme.primaryColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _buildCalcRow(
              'Total Line Items',
              '$totalLines lines',
              isDark: isDark,
            ),
            const SizedBox(height: 4),
            _buildCalcRow(
              'Total Ordered Qty',
              '${totalUnits % 1 == 0 ? totalUnits.toInt() : totalUnits.toStringAsFixed(1)} units',
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            Divider(color: Colors.grey.withOpacity(0.2), height: 1),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 14,
                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Pricing, discounts & VAT will be calculated dynamically upon converting to invoice.',
                    style: TextStyle(
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      color: isDark ? Colors.grey[400] : Colors.grey[600],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (cart.config.requireItemSelectionForAction && _selectedReversalQuantities.isNotEmpty) {
      double revSubtotal = 0.0;
      double revDiscount = 0.0;
      double revVat = 0.0;
      for (final entry in _selectedReversalQuantities.entries) {
        if (entry.key < cart.cartItems.length) {
          final item = cart.cartItems[entry.key];
          final ratio = item.quantity > 0 ? entry.value / item.quantity : 1.0;
          revSubtotal += item.basePrice * entry.value;
          revDiscount += item.discountAmount * ratio;
          revVat += item.vatAmount * ratio;
        }
      }
      final revGrandTotal = revSubtotal - revDiscount + revVat;
      final selectedGroupCount = _countSelectedGroups(cart.cartItems);

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: theme.primaryColor.withOpacity(0.5)),
          boxShadow: isDark
              ? []
              : [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.02),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _isReturnTransaction ? Icons.inventory_2_rounded : Icons.receipt_long_rounded,
                  size: 16,
                  color: _isReturnTransaction ? Colors.deepOrange.shade600 : theme.primaryColor,
                ),
                const SizedBox(width: 6),
                Text(
                  'Reversal Summary ($selectedGroupCount selected) • ${_isReturnTransaction ? "Return [RTN]" : "Credit Note [CRN]"}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: _isReturnTransaction ? Colors.deepOrange.shade600 : theme.primaryColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _buildCalcRow(
              'Reversal Subtotal',
              _currencyFormat.format(revSubtotal),
              isDark: isDark,
            ),
            const SizedBox(height: 4),
            _buildCalcRow(
              'Reversal Discount',
              '-${_currencyFormat.format(revDiscount)}',
              isRed: true,
              isDark: isDark,
            ),
            const SizedBox(height: 4),
            _buildCalcRow(
              'Reversal VAT',
              _currencyFormat.format(revVat),
              isDark: isDark,
            ),
            const SizedBox(height: 6),
            Divider(color: Colors.grey.withOpacity(0.2), height: 1),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Reversal Total',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
                Text(
                  _currencyFormat.format(revGrandTotal),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: theme.primaryColor,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.withOpacity(0.2)),
        boxShadow: isDark
            ? []
            : [
                BoxShadow(
                  color: Colors.black.withOpacity(0.02),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildCalcRow(
            'Subtotal',
            _currencyFormat.format(cart.subtotal),
            isDark: isDark,
          ),
          const SizedBox(height: 4),
          _buildCalcRow(
            'Total Discount',
            '-${_currencyFormat.format(cart.totalDiscount)}',
            isRed: true,
            isDark: isDark,
          ),
          const SizedBox(height: 4),
          _buildCalcRow(
            'Total VAT',
            _currencyFormat.format(cart.totalVat),
            isDark: isDark,
          ),
          if (isInvoicePartiallyReversed) ...[
            const SizedBox(height: 4),
            _buildCalcRow(
              'Total Credited',
              '-${_currencyFormat.format(totalCreditedAmt)}',
              isRed: true,
              isDark: isDark,
            ),
          ],
          const SizedBox(height: 8),
          Divider(color: Colors.grey.withOpacity(0.2), height: 1),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  isInvoicePartiallyReversed ? 'Net Balance Due' : 'Grand Total',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              Text(
                _currencyFormat.format(isInvoicePartiallyReversed ? remainingNetBalance : cart.grandTotal),
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: theme.primaryColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCalcRow(
    String label,
    String amount, {
    bool isRed = false,
    required bool isDark,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: isRed
                  ? Colors.red[700]
                  : (isDark ? Colors.grey[300] : Colors.grey[700]),
            ),
          ),
        ),
        Text(
          amount,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: isRed
                ? Colors.red[700]
                : (isDark ? Colors.white : Colors.black87),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectAllBar(ThemeData theme, bool isDark, SalesInvoiceLoaded cartState) {
    final allGroups = consolidateCartItemsForDisplay(cartState.cartItems)
        .where((g) => g.displayItem.quantity > 0)
        .toList();
    final selectableCount = allGroups.length;
    final selectedGroupCount = allGroups
        .where((g) => g.sourceIndices.any((i) => (_selectedReversalQuantities[i] ?? 0) > 0))
        .length;
    final bool isAllSelected = selectableCount > 0 && selectedGroupCount >= selectableCount;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.grey.shade300,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                Icons.fact_check_outlined,
                size: 18,
                color: theme.primaryColor,
              ),
              const SizedBox(width: 8),
              Text(
                selectedGroupCount == 0
                    ? 'No products selected'
                    : '$selectedGroupCount of $selectableCount selected',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
            ],
          ),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                setState(() {
                  if (isAllSelected) {
                    _selectedReversalQuantities.clear();
                  } else {
                    for (int i = 0; i < cartState.cartItems.length; i++) {
                      if (cartState.cartItems[i].quantity > 0) {
                        _selectedReversalQuantities[i] = cartState.cartItems[i].quantity;
                      }
                    }
                  }
                });
              },
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: theme.primaryColor.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: theme.primaryColor.withOpacity(0.5),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isAllSelected ? Icons.deselect_rounded : Icons.done_all_rounded,
                      size: 16,
                      color: theme.primaryColor,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isAllSelected ? 'Deselect All' : 'Select All',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: theme.primaryColor,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReversalTypeSelector(ThemeData theme, bool isDark) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.grey.shade200,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.grey.shade300,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () {
                if (_isReturnTransaction) {
                  setState(() => _isReturnTransaction = false);
                }
              },
              borderRadius: BorderRadius.circular(8),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                decoration: BoxDecoration(
                  color: !_isReturnTransaction
                      ? (isDark ? const Color(0xFF2A2A2A) : Colors.white)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: !_isReturnTransaction
                      ? [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.12),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ]
                      : [],
                  border: !_isReturnTransaction
                      ? Border.all(color: Colors.amber.shade700.withOpacity(0.8), width: 1.5)
                      : Border.all(color: Colors.transparent),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.receipt_long_rounded,
                      size: 18,
                      color: !_isReturnTransaction
                          ? Colors.amber.shade700
                          : (isDark ? Colors.white54 : Colors.black45),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Credit Note',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: !_isReturnTransaction ? FontWeight.bold : FontWeight.w500,
                              color: !_isReturnTransaction
                                  ? (isDark ? Colors.white : Colors.black87)
                                  : (isDark ? Colors.white60 : Colors.black54),
                            ),
                          ),
                          Text(
                            'Financial Only (CRN)',
                            style: TextStyle(
                              fontSize: 10,
                              color: !_isReturnTransaction
                                  ? Colors.amber.shade700
                                  : (isDark ? Colors.white38 : Colors.black38),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: InkWell(
              onTap: () async {
                if (!_isReturnTransaction) {
                  final cond = await showReturnConditionDialog(context);
                  if (cond != null && mounted) {
                    setState(() {
                      _isReturnTransaction = true;
                      _selectedReturnCondition = cond;
                    });
                  } else if (mounted) {
                    setState(() => _isReturnTransaction = true);
                  }
                } else {
                  final cond = await showReturnConditionDialog(context);
                  if (cond != null && mounted) {
                    setState(() => _selectedReturnCondition = cond);
                  }
                }
              },
              borderRadius: BorderRadius.circular(8),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                decoration: BoxDecoration(
                  color: _isReturnTransaction
                      ? (isDark ? const Color(0xFF2A2A2A) : Colors.white)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: _isReturnTransaction
                      ? [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.12),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ]
                      : [],
                  border: _isReturnTransaction
                      ? Border.all(color: Colors.deepOrange.shade600, width: 1.5)
                      : Border.all(color: Colors.transparent),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.inventory_2_rounded,
                      size: 18,
                      color: _isReturnTransaction
                          ? Colors.deepOrange.shade600
                          : (isDark ? Colors.white54 : Colors.black45),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Return',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: _isReturnTransaction ? FontWeight.bold : FontWeight.w500,
                              color: _isReturnTransaction
                                  ? (isDark ? Colors.white : Colors.black87)
                                  : (isDark ? Colors.white60 : Colors.black54),
                            ),
                          ),
                          Text(
                            'Stock to Inventory (RTN)',
                            style: TextStyle(
                              fontSize: 10,
                              color: _isReturnTransaction
                                  ? Colors.deepOrange.shade600
                                  : (isDark ? Colors.white38 : Colors.black38),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
