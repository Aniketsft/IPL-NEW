import 'package:flutter/material.dart';
import '../../../data/models/sales_invoice_item_stock_model.dart';
import '../../../data/repositories/sales_invoice_product_repository.dart';
import '../../../domain/models/stock_status.dart';
import '../../widgets/stock_status_badges.dart';
import '../../../../../core/network_service.dart';
import '../../../../../core/secure_storage_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../bloc/sales_invoice_cart_cubit.dart';
import '../../bloc/sales_invoice_bloc.dart';
import '../../bloc/sales_invoice_state.dart';

class LotSelectionScreen extends StatefulWidget {
  final String itemCode;
  final String salesUnit;
  final bool allowNonSellable;
  final String? siteCode;

  const LotSelectionScreen({
    super.key, 
    required this.itemCode, 
    required this.salesUnit,
    this.allowNonSellable = false,
    this.siteCode,
  });

  @override
  State<LotSelectionScreen> createState() => _LotSelectionScreenState();
}

class _LotSelectionScreenState extends State<LotSelectionScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<SalesInvoiceItemStockModel> _allLots = [];
  List<SalesInvoiceItemStockModel> _filteredLots = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadLots();
    _searchController.addListener(_filterLots);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLots() async {
    try {
      final repository = SalesInvoiceProductRepository(context.read<NetworkService>());
      final effectiveSite = widget.siteCode ?? await SecureStorageService().getSiteCode();
      final stocks = await repository.getSalesInvoiceItemStockDetails(
        widget.itemCode,
        siteCode: effectiveSite,
        stockStatus: 'ALL',
      );
      
      final state = context.read<SalesInvoiceBloc>().state;
      final cartItems = state is SalesInvoiceLoaded ? state.cartItems : <CartItem>[];
      final lots = stocks.map((stock) {
        double cartQty = 0;
        for (var item in cartItems) {
          if (item.product.sku == widget.itemCode && 
              item.lotNumber == stock.lotNumber && 
              item.location == stock.location && 
              item.warehouse == stock.warehouse &&
              StockStatus.fromCode(item.stockStatus) == StockStatus.fromCode(stock.stockStatus)) {
            cartQty += item.quantity;
          }
        }
        return stock.copyWith(totalQty: stock.totalQty - cartQty);
      }).toList();
      if (mounted) {
        setState(() {
          _allLots = lots;
          _filteredLots = lots;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _filterLots() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _filteredLots = _allLots;
      } else {
        _filteredLots = _allLots.where((lot) {
          return lot.lotNumber.toLowerCase().contains(query) ||
                 lot.warehouse.toLowerCase().contains(query) ||
                 lot.location.toLowerCase().contains(query);
        }).toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF121212) : const Color(0xFFF8F9FA),
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: theme.primaryColor),
        title: Text(
          'Lot Selection',
          style: TextStyle(
            color: theme.primaryColor,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(
            color: isDark ? Colors.grey[800] : Colors.grey[300],
            height: 1.0,
          ),
        ),
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[850] : Colors.white,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.grey.withOpacity(0.3)),
              ),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Search Lot',
                  hintStyle: TextStyle(color: Colors.grey[500]),
                  prefixIcon: Icon(Icons.search, color: Colors.grey[500]),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                ),
                style: TextStyle(color: isDark ? Colors.white : Colors.black87),
              ),
            ),
          ),
          
          // List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredLots.isEmpty
                    ? const Center(child: Text('No lots found.'))
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        itemCount: _filteredLots.length,
                        separatorBuilder: (context, index) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final lot = _filteredLots[index];
                          return _buildLotCard(lot, isDark, theme);
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildLotCard(SalesInvoiceItemStockModel lot, bool isDark, ThemeData theme) {
    final eval = StockStatus.evaluateLot(
      stockStatus: lot.stockStatus,
      expiryDate: lot.expiryDate,
    );
    final status = eval.status;
    final bool isSellable = eval.isSellable;
    final bool selectable = widget.allowNonSellable || isSellable;
    final accentColor = StockStatusStrip.accentColorFor(
      status: status,
      isExpired: eval.isExpired,
      isExpiringToday: eval.isExpiringToday,
      isDark: isDark,
    );
    final Color qtyAccent = selectable ? theme.primaryColor : (eval.isExpired ? Colors.redAccent : Colors.blueGrey);

    return InkWell(
      onTap: () {
        if (!selectable) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                eval.isExpired
                    ? 'Expired on ${eval.expiryLabel} — cannot be sold.'
                    : '${eval.statusBadgeLabel} cannot be sold. Only non-expired Status A lots can be added to a sale.',
              ),
              backgroundColor: accentColor,
            ),
          );
          return;
        }
        Navigator.pop(context, lot);
      },
      borderRadius: BorderRadius.circular(10),
      child: Opacity(
        opacity: selectable ? 1.0 : 0.78,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1C1F26) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selectable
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
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'LOT NUMBER',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.blueGrey[400],
                                letterSpacing: 0.5,
                              ),
                            ),
                            Flexible(
                              child: Container(
                                margin: const EdgeInsets.only(left: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.grey.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.warehouse_outlined, size: 13, color: Colors.blueGrey[400]),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        lot.warehouseName.isNotEmpty
                                            ? '${lot.warehouse} - ${lot.warehouseName}'
                                            : (lot.warehouse.isNotEmpty ? lot.warehouse : 'N/A'),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: isDark ? Colors.grey[300] : Colors.blueGrey[700],
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          lot.lotNumber.isNotEmpty ? lot.lotNumber : 'N/A',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: selectable
                                ? (isDark ? Colors.white : Colors.black87)
                                : (isDark ? Colors.grey[300] : Colors.blueGrey[700]),
                          ),
                        ),
                        const SizedBox(height: 8),
                        StockStatusStrip(
                          stockStatus: lot.stockStatus,
                          expiryDate: lot.expiryDate,
                          compact: true,
                          trailing: !selectable
                              ? Text(
                                  '• View only',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? Colors.grey[500] : Colors.grey[600],
                                  ),
                                )
                              : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'LOCATION',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.blueGrey[400],
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    lot.location.isNotEmpty ? lot.location : 'N/A',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: isDark ? Colors.grey[300] : Colors.blueGrey[800],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'TYPE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.blueGrey[400],
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    lot.locationType.isNotEmpty ? lot.locationType : 'Standard Storage',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: isDark ? Colors.grey[400] : Colors.blueGrey[700],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: qtyAccent.withValues(alpha: isDark ? 0.14 : 0.09),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Text(
                                    'QUANTITY',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: qtyAccent,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${lot.totalQty % 1 == 0 ? lot.totalQty.toInt().toString() : lot.totalQty.toStringAsFixed(2)} ${widget.salesUnit}',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: qtyAccent,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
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
