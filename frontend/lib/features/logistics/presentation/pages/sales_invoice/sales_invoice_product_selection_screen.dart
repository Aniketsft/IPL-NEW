import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../../core/widgets/industrial_module_layout.dart';
import '../../../../../core/utils/barcode_scanner/hardware_scanner_mixin.dart';
import '../../../../../core/utils/barcode_scanner/offline_barcode_processor.dart';
import '../../../data/models/sales_invoice_product_model.dart';
import '../../../data/repositories/sales_invoice_product_repository.dart';
import '../../../../../core/network_service.dart';
import '../../../../../core/widgets/filter_input_widgets.dart';
import '../../../../../core/widgets/standard_filter.dart';
import '../../../domain/models/stock_status.dart';
import '../../widgets/stock_status_badges.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../bloc/sales_invoice_cart_cubit.dart';
import '../../bloc/sales_invoice_bloc.dart';
import '../../bloc/sales_invoice_event.dart';
import '../../bloc/sales_invoice_state.dart';
import '../../bloc/sales_invoice_sync_bloc.dart';
import '../../bloc/sales_invoice_sync_state.dart';
import 'add_item_detail_screen.dart';
import 'order_summary_screen.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/widgets/industrial_numeric_keypad.dart';
import 'package:enterprise_auth_mobile/core/utils/currency_formatter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SalesInvoiceProductSelectionScreen extends StatefulWidget {
  final String siteCode; // passed from previous screens

  const SalesInvoiceProductSelectionScreen({super.key, required this.siteCode});

  @override
  State<SalesInvoiceProductSelectionScreen> createState() =>
      _SalesInvoiceProductSelectionScreenState();
}

class _SalesInvoiceProductSelectionScreenState
    extends State<SalesInvoiceProductSelectionScreen> with HardwareScannerMixin {
  late SalesInvoiceProductRepository _repository;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _hasAutofocused = false;
  bool _isKeypadExpanded = true;
  bool _useSystemKeyboard = false;
  bool _allowProgrammaticPop = false;
  String _stockFilter = 'all'; // Default to all as requested
  String _statusFilter = 'ALL'; // ALL, A, Q, R
  String? _selectedWarehouse;
  AssignedLorryScope? _lorryScope;
  bool _isInit = false;
  SharedPreferences? _prefs;

  List<({SalesInvoiceProductModel product, String searchBlob, String statusCode})> _indexedProducts = const [];
  final ValueNotifier<List<SalesInvoiceProductModel>> _filteredProductsNotifier =
      ValueNotifier<List<SalesInvoiceProductModel>>(const []);
  bool _isLoading = false;
  final ScrollController _scrollController = ScrollController();
  int _fetchGeneration = 0;
  int _expiredCount = 0;
  
  bool _isProcessingScan = false;

  @override
  void onHardwareScan(String data) async {
    if (_isProcessingScan || data.isEmpty) return;
    
    setState(() => _isProcessingScan = true);
    
    try {
      final processor = OfflineBarcodeProcessor();
      final scanResult = await processor.processBarcode(data);
      
      if (scanResult == null) {
        _showErrorDialog('Product Not Found', 'The scanned barcode could not be identified.');
        return;
      }

      final scope = _lorryScope ??
          await _repository.resolveAssignedLorryScope(siteCode: widget.siteCode);
      if (!scope.isAssigned) {
        _showErrorDialog(
          'Lorry Not Assigned',
          'Assign a lorry to this tablet for site ${scope.siteCode} and sync stock before scanning.',
        );
        return;
      }

      if (!mounted) return;
      final state = context.read<SalesInvoiceBloc>().state;
      final isReturnMode =
          state is SalesInvoiceLoaded && state.config.isReturnOrCreditNote;

      final product = await _repository.getProductByItemCode(
        scanResult.itemCode,
        siteCode: widget.siteCode,
        stockStatus: 'ALL',
      );
      
      if (product == null) {
        _showErrorDialog(
          'Not In Lorry Stock',
          '${scanResult.itemCode} is not in assigned lorry ${scope.lorryCode} (${scope.siteCode}). Sync if stock changed.',
        );
        return;
      }

      final eval = StockStatus.evaluateLot(
        stockStatus: product.stockStatus,
        expiryDate: product.expiryDate,
      );
      final parsedStatus = eval.status;
      if (!isReturnMode && !eval.isSellable) {
        _showErrorDialog(
          eval.isExpired ? 'Expired Stock (${eval.statusBadgeLabel})' : 'Non-Sellable Stock (${parsedStatus.code})',
          eval.isExpired
              ? '${product.sku} in lorry ${scope.lorryCode} expired on ${eval.normalizedExpiry ?? 'unknown date'}. Expired items cannot be sold.'
              : '${product.sku} in lorry ${scope.lorryCode} only has ${parsedStatus.shortLabel}. Only Status A (non-expired) stock can be sold.',
        );
        return;
      }

      // Check if product with matching status is already in the cart
      final cartItems = state is SalesInvoiceLoaded ? state.cartItems : <CartItem>[];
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
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => AddItemDetailScreen(
              product: product,
              existingItem: existingItem,
              editingIndex: editingIndex,
              fromProductSelection: true,
            ),
          ),
        );
        if (mounted) {
          _searchController.clear();
          _applyInMemoryFilter();
          Future.delayed(const Duration(milliseconds: 150), _focusSearchField);
        }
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
  void initState() {
    super.initState();
  }

  void _focusSearchField() {
    if (!mounted) return;
    if (_useSystemKeyboard) {
      FocusScope.of(context).requestFocus(_searchFocusNode);
      SystemChannels.textInput.invokeMethod('TextInput.show');
    } else if (!_isKeypadExpanded) {
      setState(() => _isKeypadExpanded = true);
    }
  }

  void _toggleInputMode() {
    if (_useSystemKeyboard) {
      // Switch from system keyboard -> industrial 0-9 keypad
      SystemChannels.textInput.invokeMethod('TextInput.hide');
      _searchFocusNode.unfocus();
      setState(() {
        _useSystemKeyboard = false;
        _isKeypadExpanded = true;
      });
    } else {
      // Switch from industrial 0-9 keypad -> system keyboard
      setState(() {
        _useSystemKeyboard = true;
        _isKeypadExpanded = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        FocusScope.of(context).requestFocus(_searchFocusNode);
        _searchController.selection = TextSelection.fromPosition(
          TextPosition(offset: _searchController.text.length),
        );
        SystemChannels.textInput.invokeMethod('TextInput.show');
      });
    }
  }

  @override
  void dispose() {
    _filteredProductsNotifier.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isInit) {
      _isInit = true;
      _repository = SalesInvoiceProductRepository(context.read<NetworkService>());
      _initData();
    }
    if (!_hasAutofocused) {
      _hasAutofocused = true;
      final route = ModalRoute.of(context);
      if (route != null && route.animation != null) {
        if (route.animation!.isCompleted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _focusSearchField();
          });
        } else {
          route.animation!.addStatusListener((status) {
            if (status == AnimationStatus.completed && mounted) {
              _focusSearchField();
            }
          });
        }
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusSearchField();
        });
      }
    }
  }

  Future<void> _initData() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    final scope = await _repository.resolveAssignedLorryScope(
      siteCode: widget.siteCode,
    );
    await prefs.remove('si_product_warehouse');
    if (mounted) {
      final state = context.read<SalesInvoiceBloc>().state;
      final isSalesOrder = state is SalesInvoiceLoaded && state.transactionType == 'SI_SALES_ORDER';
      setState(() {
        _lorryScope = scope;
        _searchController.text = '';
        _stockFilter = isSalesOrder ? 'all' : (prefs.getString('si_product_stock_filter') ?? 'all');
        _statusFilter = 'ALL';
        _selectedWarehouse = scope.isAssigned ? scope.lorryCode : null;
      });
    }
    await _loadLorryCatalog(scopeOverride: scope);
  }

  void _saveFilterPrefs() {
    if (_prefs != null) {
      _prefs!.setString('si_product_stock_filter', _stockFilter);
      _prefs!.remove('si_product_warehouse');
    }
  }

  Future<void> _loadLorryCatalog({AssignedLorryScope? scopeOverride}) async {
    final int gen = ++_fetchGeneration;
    if (mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final scope = scopeOverride ??
          _lorryScope ??
          await _repository.resolveAssignedLorryScope(siteCode: widget.siteCode);
      final catalog = await _repository.getAllLorryProducts(
        siteCode: widget.siteCode,
        scopeOverride: scope,
      );
      if (!mounted || gen != _fetchGeneration) return;
      _lorryScope = scope;
      // Pre-compute lowercase search blobs & status codes ONCE per catalog load (< 1 ms filtering per tap)
      _indexedProducts = catalog
          .map(
            (p) => (
              product: p,
              searchBlob: '${p.name}\t${p.sku}\t${p.barcode}'.toLowerCase(),
              statusCode: StockStatus.fromCode(p.stockStatus).code,
            ),
          )
          .toList(growable: false);
      _expiredCount = _indexedProducts.where((e) => e.product.isExpired).length;
      _applyInMemoryFilter(savePrefs: false, notifyLoadingDone: true);
    } catch (e) {
      if (!mounted || gen != _fetchGeneration) return;
      setState(() => _isLoading = false);
      debugPrint('Error loading products: $e');
      _showErrorDialog('Error Loading Products', 'Failed to load products: ${e.toString()}');
    }
  }

  void _applyInMemoryFilter({bool savePrefs = false, bool notifyLoadingDone = false}) {
    if (savePrefs) _saveFilterPrefs();
    final q = _searchController.text.trim().toLowerCase();
    final statusFilter = _statusFilter.trim().toUpperCase();
    final stockFilter = _stockFilter;

    final List<SalesInvoiceProductModel> filtered = [];
    for (final entry in _indexedProducts) {
      if (statusFilter == 'EXPIRED') {
        if (!entry.product.isExpired) continue;
      } else if (statusFilter.isNotEmpty && statusFilter != 'ALL') {
        if (entry.statusCode != statusFilter) continue;
      }
      if (stockFilter == 'in stock' && entry.product.stockQty <= 0) continue;
      if (stockFilter == 'out of stock' && entry.product.stockQty > 0) continue;
      if (q.isNotEmpty && !entry.searchBlob.contains(q)) continue;
      filtered.add(entry.product);
    }

    if (!mounted) return;
    // Update ONLY the product list via ValueNotifier (avoids rebuilding keypad, header, and cart bar on every tap)
    _filteredProductsNotifier.value = filtered;
    if (notifyLoadingDone && _isLoading) {
      setState(() => _isLoading = false);
    }
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _confirmExitProductSelection({required bool isGoingHome}) async {
    final bool? shouldLeave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange),
            SizedBox(width: 8),
            Expanded(child: Text('Leave Order?')),
          ],
        ),
        content: const Text(
          'You have items in your order summary. Are you sure you want to leave? All unsaved progress may be lost.',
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
      context.read<SalesInvoiceBloc>().add(ClearCart());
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final salesState = context.watch<SalesInvoiceBloc>().state;
    final cartItems = salesState is SalesInvoiceLoaded ? salesState.cartItems : const <CartItem>[];
    final isReturnMode =
        salesState is SalesInvoiceLoaded && salesState.config.isReturnOrCreditNote;
    final hasOrderItems = cartItems.isNotEmpty;

    // Pre-index cart quantities by SKU|STATUS once per build (O(M) instead of O(N*M) per card)
    final Map<String, ({double qty, CartItem? existing, int? index})> cartIndex = {};
    for (int i = 0; i < cartItems.length; i++) {
      final item = cartItems[i];
      final key = '${item.product.sku}|${StockStatus.fromCode(item.stockStatus).code}';
      final prev = cartIndex[key];
      final double newQty = (prev?.qty ?? 0.0) + item.quantity;
      final CartItem? existing = prev?.existing ?? (!item.isFoc ? item : null);
      final int? idx = prev?.index ?? (!item.isFoc ? i : null);
      cartIndex[key] = (qty: newQty, existing: existing, index: idx);
    }

    return BlocListener<SalesInvoiceSyncBloc, SalesInvoiceSyncState>(
      listener: (context, syncState) {
        if (syncState is SalesInvoiceSyncSuccess) {
          _loadLorryCatalog();
        }
      },
      child: PopScope(
      canPop: _allowProgrammaticPop || (!hasOrderItems && !_isKeypadExpanded),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (hasOrderItems) {
          _confirmExitProductSelection(isGoingHome: false);
        } else if (_isKeypadExpanded) {
          setState(() => _isKeypadExpanded = false);
        }
      },
      child: IndustrialModuleLayout(
        title: 'Select Product',
        onHomePressed: () {
          if (hasOrderItems) {
            _confirmExitProductSelection(isGoingHome: true);
          } else {
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
        },
        body: Column(
          children: [
            StandardFilter(
              autofocus: false,
              focusNode: _searchFocusNode,
              keyboardType: _useSystemKeyboard ? TextInputType.text : TextInputType.none,
              readOnly: !_useSystemKeyboard,
              onSearchTap: () {
                if (_useSystemKeyboard) {
                  FocusScope.of(context).requestFocus(_searchFocusNode);
                  SystemChannels.textInput.invokeMethod('TextInput.show');
                } else if (!_isKeypadExpanded) {
                  setState(() => _isKeypadExpanded = true);
                }
              },
              suffixIcon: IconButton(
                onPressed: _toggleInputMode,
                tooltip: _useSystemKeyboard ? 'Switch to 0-9 Keypad' : 'Switch to Keyboard',
                splashRadius: 18,
                icon: Icon(
                  _useSystemKeyboard ? Icons.dialpad_rounded : Icons.keyboard_alt_outlined,
                  size: 20,
                  color: _useSystemKeyboard
                      ? theme.primaryColor
                      : (isDark ? Colors.white54 : Colors.black45),
                ),
              ),
              onApply: () => _applyInMemoryFilter(savePrefs: true),
              searchController: _searchController,
              onSearchChanged: (val) => _applyInMemoryFilter(),
            hasActiveFilters:
                _statusFilter != 'ALL' || _stockFilter != 'all',
            onReset: () {
              setState(() {
                _searchController.clear();
                _stockFilter = 'all';
                _statusFilter = 'ALL';
              });
              _applyInMemoryFilter(savePrefs: true);
            },
            filterBuilder: (context, setModalState) {
              final scope = _lorryScope;
              final lorryLabel = scope != null && scope.isAssigned
                  ? '${scope.lorryCode} (${scope.siteCode})'
                  : 'Unassigned (${scope?.siteCode ?? widget.siteCode})';
              return Column(
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (scope != null && scope.isAssigned
                                ? theme.primaryColor
                                : Colors.orange)
                            .withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 16,
                          color: scope != null && scope.isAssigned
                              ? theme.primaryColor
                              : Colors.orange,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'ASSIGNED LORRY (LOCKED)',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                  color: isDark ? Colors.white54 : Colors.black54,
                                ),
                              ),
                              Text(
                                lorryLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilterSegmentedToggle(
                    label: 'Item Status (Sell Valid Status A Only)',
                    value: _statusFilter,
                    options: const ['ALL', 'A', 'Q', 'R', 'EXPIRED'],
                    onChanged: (value) {
                      setState(() => _statusFilter = value);
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 14),
                  FilterSegmentedToggle(
                    label: 'Stock Availability',
                    value: _stockFilter,
                    options: const ['in stock', 'out of stock', 'all'],
                    onChanged: (value) {
                      setState(() => _stockFilter = value);
                      setModalState(() {});
                    },
                  ),
                ],
              );
            },
          ),
          if (_lorryScope != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _lorryScope!.isAssigned
                    ? (isDark ? const Color(0xFF1E222B) : Colors.amber.shade50)
                    : Colors.red.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _lorryScope!.isAssigned
                      ? theme.primaryColor.withValues(alpha: 0.35)
                      : Colors.red.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _lorryScope!.isAssigned
                        ? Icons.local_shipping_outlined
                        : Icons.warning_amber_rounded,
                    size: 16,
                    color: _lorryScope!.isAssigned ? theme.primaryColor : Colors.red[700],
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _lorryScope!.isAssigned
                          ? 'Lorry: ${_lorryScope!.lorryCode}  •  Site: ${_lorryScope!.siteCode}'
                          : 'No lorry assigned for site ${_lorryScope!.siteCode}. Assign a vehicle in Tablet Fleet & sync.',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _lorryScope!.isAssigned
                            ? (isDark ? Colors.white70 : Colors.black87)
                            : Colors.red[700],
                      ),
                    ),
                  ),
                  if (_lorryScope!.isAssigned && _expiredCount > 0)
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () {
                        setState(() {
                          _statusFilter = _statusFilter == 'EXPIRED' ? 'ALL' : 'EXPIRED';
                        });
                        _applyInMemoryFilter();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: _statusFilter == 'EXPIRED'
                              ? Colors.redAccent
                              : Colors.redAccent.withValues(alpha: isDark ? 0.18 : 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.event_busy_rounded,
                              size: 12,
                              color: _statusFilter == 'EXPIRED' ? Colors.white : Colors.redAccent,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '$_expiredCount expired',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: _statusFilter == 'EXPIRED' ? Colors.white : Colors.redAccent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          // View Order Bar
          BlocBuilder<SalesInvoiceBloc, SalesInvoiceState>(
            builder: (context, state) {
              final cartItems = state is SalesInvoiceLoaded ? state.cartItems : <CartItem>[];
              final grandTotal = state is SalesInvoiceLoaded ? state.grandTotal : 0.0;
              final distinctCount = cartItems.length;
              final totalQuantity = cartItems.fold<double>(0.0, (sum, item) => sum + item.quantity);

              return Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E222B) : Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: distinctCount > 0
                        ? theme.primaryColor.withOpacity(0.5)
                        : (isDark ? Colors.white10 : Colors.black12),
                    width: distinctCount > 0 ? 1.5 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: theme.primaryColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.shopping_bag_outlined, color: theme.primaryColor, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            distinctCount > 0
                                ? '$distinctCount Lines (${totalQuantity % 1 == 0 ? totalQuantity.toInt() : totalQuantity.toStringAsFixed(1)} Items)'
                                : '0 Items in Order',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          if (distinctCount > 0)
                            Text(
                              'Total: ${CurrencyFormatter.format(grandTotal)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: theme.primaryColor,
                              ),
                            ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const OrderSummaryScreen(),
                          ),
                        );
                        if (mounted) {
                          _loadLorryCatalog();
                          Future.delayed(const Duration(milliseconds: 150), _focusSearchField);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: theme.primaryColor,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        elevation: 0,
                      ),
                      icon: const Icon(Icons.receipt_long_rounded, size: 18),
                      label: const Text(
                        'VIEW ORDER',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          // Product List (isolated via ValueListenableBuilder so keystrokes never rebuild header/keypad)
          Expanded(
            child: RepaintBoundary(
              child: ValueListenableBuilder<List<SalesInvoiceProductModel>>(
                valueListenable: _filteredProductsNotifier,
                builder: (context, products, _) {
                  if (products.isEmpty && _isLoading) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (products.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _lorryScope != null && !_lorryScope!.isAssigned
                              ? 'This tablet is not assigned to a lorry.\nAssign a lorry in Tablet Fleet and sync online stock.'
                              : 'No products found in lorry ${_lorryScope?.lorryCode ?? ''}.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(8),
                    itemCount: products.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final product = products[index];
                      return _buildProductCard(
                        context,
                        product,
                        isDark,
                        cartIndex: cartIndex,
                        isReturnMode: isReturnMode,
                      );
                    },
                  );
                },
              ),
            ),
          ),
          // Industrial Numeric Keypad (shown when not using system keyboard)
          if (!_useSystemKeyboard)
            RepaintBoundary(
              child: IndustrialNumericKeypad(
                isExpanded: _isKeypadExpanded,
                onToggleExpanded: () {
                  setState(() {
                    _isKeypadExpanded = !_isKeypadExpanded;
                  });
                },
                onDigitPressed: (digit) {
                  final newText = _searchController.text + digit;
                  _searchController.value = TextEditingValue(
                    text: newText,
                    selection: TextSelection.collapsed(offset: newText.length),
                  );
                  _applyInMemoryFilter();
                },
                onClear: () {
                  _searchController.clear();
                  _applyInMemoryFilter();
                },
                onBackspace: () {
                  if (_searchController.text.isNotEmpty) {
                    final newText = _searchController.text.substring(
                      0,
                      _searchController.text.length - 1,
                    );
                    _searchController.value = TextEditingValue(
                      text: newText,
                      selection: TextSelection.collapsed(offset: newText.length),
                    );
                    _applyInMemoryFilter();
                  }
                },
              ),
            ),
        ],
      ),
    ),
    ),
  );
}

  Widget _buildProductCard(
    BuildContext context,
    SalesInvoiceProductModel product,
    bool isDark, {
    required Map<String, ({double qty, CartItem? existing, int? index})> cartIndex,
    required bool isReturnMode,
  }) {
    final eval = StockStatus.evaluateLot(
      stockStatus: product.stockStatus,
      expiryDate: product.expiryDate,
    );
    final parsedStatus = eval.status;
    final productStatusCode = parsedStatus.code;
    final isExpired = eval.isExpired || product.isExpired;
    final isSellable = (eval.isSellable && !product.isExpired) || isReturnMode;

    final cartEntry = cartIndex['${product.sku}|$productStatusCode'];
    final double cartQty = cartEntry?.qty ?? 0.0;
    final CartItem? existingItem = cartEntry?.existing;
    final int? editingIndex = cartEntry?.index;

    final actualStock = product.stockQty - cartQty;
    final isInStock = actualStock > 0;
    final accentColor = StockStatusStrip.accentColorFor(
      status: parsedStatus,
      isExpired: isExpired,
      isExpiringToday: eval.isExpiringToday,
      isDark: isDark,
    );

    return InkWell(
      onTap: () async {
        if (!isSellable) {
          _showErrorDialog(
            isExpired
                ? 'Expired Stock (${eval.statusBadgeLabel})'
                : 'Non-Sellable Stock (${parsedStatus.code})',
            isExpired
                ? '${product.sku} (${product.name}) in lorry ${_lorryScope?.lorryCode ?? product.warehouse} expired on ${eval.expiryLabel}.\n\nExpired items cannot be sold.'
                : '${product.sku} (${product.name}) in lorry ${_lorryScope?.lorryCode ?? product.warehouse} has ${eval.statusBadgeLabel}.\n\nOnly non-expired Status A stock can be sold.',
          );
          return;
        }
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => AddItemDetailScreen(
              product: product,
              existingItem: existingItem,
              editingIndex: editingIndex,
              fromProductSelection: true,
            ),
          ),
        );
        if (mounted) {
          _searchController.clear();
          _applyInMemoryFilter();
          Future.delayed(const Duration(milliseconds: 150), _focusSearchField);
        }
      },
      borderRadius: BorderRadius.circular(10),
      child: Opacity(
        opacity: isSellable ? 1.0 : 0.78,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSellable
                  ? (isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.08))
                  : accentColor.withValues(alpha: 0.35),
            ),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 3.5, color: accentColor),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                product.sku,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.2,
                                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            RichText(
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: '${actualStock % 1 == 0 ? actualStock.toInt().toString() : actualStock.toStringAsFixed(2)} ',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.bold,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                      color: !isSellable
                                          ? (isDark ? Colors.grey[400] : Colors.grey[600])
                                          : (isDark ? Colors.white : Colors.black87),
                                    ),
                                  ),
                                  TextSpan(
                                    text: product.salesUnit.isNotEmpty
                                        ? product.salesUnit
                                        : 'units',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark ? Colors.grey[500] : Colors.grey[600],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          product.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isSellable
                                ? (isDark ? Colors.white : Colors.black87)
                                : (isDark ? Colors.grey[300] : Colors.grey[700]),
                          ),
                        ),
                        const SizedBox(height: 8),
                        StockStatusStrip(
                          stockStatus: product.stockStatus,
                          expiryDate: product.expiryDate,
                          isExpiredOverride: product.isExpired,
                          compact: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isInStock
                                      ? (isSellable
                                          ? Theme.of(context).primaryColor
                                          : Colors.grey)
                                      : Colors.redAccent,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                isInStock ? 'In stock' : 'Out',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: isInStock
                                      ? (isDark ? Colors.grey[400] : Colors.grey[600])
                                      : Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
