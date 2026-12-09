class SalesInvoiceItemStockModel {
  final String itemCode;
  final String itemName;
  final String lotNumber;
  final String warehouse;
  final String warehouseName;
  final String location;
  final String locationType;
  final double totalQty;
  final String taxLevel;
  final String cce0;
  final String salesUnit;
  final String barcode;
  final String siteCode;
  final String stockStatus;
  final int isSynced;

  SalesInvoiceItemStockModel({
    required this.itemCode,
    this.itemName = '',
    required this.lotNumber,
    required this.warehouse,
    this.warehouseName = '',
    required this.location,
    this.locationType = '',
    this.totalQty = 0.0,
    this.taxLevel = '',
    this.cce0 = '',
    this.salesUnit = '',
    this.barcode = '',
    this.siteCode = '',
    this.stockStatus = 'A',
    this.isSynced = 1,
  });

  SalesInvoiceItemStockModel copyWith({
    String? itemCode,
    String? itemName,
    String? lotNumber,
    String? warehouse,
    String? warehouseName,
    String? location,
    String? locationType,
    double? totalQty,
    String? taxLevel,
    String? cce0,
    String? salesUnit,
    String? barcode,
    String? siteCode,
    String? stockStatus,
    int? isSynced,
  }) {
    return SalesInvoiceItemStockModel(
      itemCode: itemCode ?? this.itemCode,
      itemName: itemName ?? this.itemName,
      lotNumber: lotNumber ?? this.lotNumber,
      warehouse: warehouse ?? this.warehouse,
      warehouseName: warehouseName ?? this.warehouseName,
      location: location ?? this.location,
      locationType: locationType ?? this.locationType,
      totalQty: totalQty ?? this.totalQty,
      taxLevel: taxLevel ?? this.taxLevel,
      cce0: cce0 ?? this.cce0,
      salesUnit: salesUnit ?? this.salesUnit,
      barcode: barcode ?? this.barcode,
      siteCode: siteCode ?? this.siteCode,
      stockStatus: stockStatus ?? this.stockStatus,
      isSynced: isSynced ?? this.isSynced,
    );
  }

  factory SalesInvoiceItemStockModel.fromJson(Map<String, dynamic> json) {
    final rawStatus = (json['stockStatus'] ?? 'A').toString().trim().toUpperCase();
    return SalesInvoiceItemStockModel(
      itemCode: (json['itemCode'] ?? '').toString().trim(),
      itemName: (json['itemName'] ?? '').toString(),
      lotNumber: (json['lotNumber'] ?? '').toString().trim(),
      warehouse: (json['warehouse'] ?? '').toString().trim().toUpperCase(),
      warehouseName: (json['warehouseName'] ?? '').toString(),
      location: (json['location'] ?? '').toString().trim().toUpperCase(),
      locationType: (json['locationType'] ?? '').toString(),
      totalQty: (json['totalQty'] as num?)?.toDouble() ?? 0.0,
      taxLevel: (json['taxLevel'] ?? '').toString(),
      cce0: (json['cce0'] ?? '').toString(),
      salesUnit: (json['salesUnit'] ?? json['unit'] ?? '').toString(),
      barcode: (json['barcode'] ?? '').toString(),
      siteCode: (json['siteCode'] ?? '').toString().trim().toUpperCase(),
      stockStatus: rawStatus.isNotEmpty ? rawStatus : 'A',
    );
  }

  factory SalesInvoiceItemStockModel.fromSqlMap(Map<String, dynamic> map) {
    return SalesInvoiceItemStockModel(
      itemCode: map['itemCode'] as String,
      itemName: map['itemName'] as String? ?? '',
      lotNumber: map['lotNumber'] as String,
      warehouse: map['warehouse'] as String,
      warehouseName: map['warehouseName'] as String? ?? '',
      location: map['location'] as String,
      locationType: map['locationType'] as String? ?? '',
      totalQty: (map['totalQty'] as num?)?.toDouble() ?? 0.0,
      taxLevel: map['taxLevel'] as String? ?? '',
      cce0: map['cce0'] as String? ?? '',
      salesUnit: (map['salesUnit'] as String?) ?? '',
      barcode: map['barcode'] as String? ?? '',
      siteCode: (map['siteCode'] as String?) ?? '',
      stockStatus: (map['stockStatus'] as String?)?.trim().toUpperCase() ?? 'A',
      isSynced: map['isSynced'] as int? ?? 1,
    );
  }

  Map<String, dynamic> toSqlMap(String deviceId) {
    final normStatus = stockStatus.trim().toUpperCase();
    return {
      'itemCode': itemCode.trim(),
      'itemName': itemName,
      'lotNumber': lotNumber.trim(),
      'warehouse': warehouse.trim().toUpperCase(),
      'warehouseName': warehouseName,
      'location': location.trim().toUpperCase(),
      'locationType': locationType,
      'totalQty': totalQty,
      'taxLevel': taxLevel,
      'cce0': cce0,
      'salesUnit': salesUnit,
      'barcode': barcode,
      'siteCode': siteCode.trim().toUpperCase(),
      'stockStatus': normStatus.isNotEmpty ? normStatus : 'A',
      'isSynced': isSynced,
      'createdAt': DateTime.now().toIso8601String(),
      'updatedAt': DateTime.now().toIso8601String(),
      'deviceId': deviceId,
    };
  }
}
