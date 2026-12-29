import 'package:intl/intl.dart';

class _QrLayout {
  final int mag;
  final int x;
  final int y;
  final int sizeDots;

  const _QrLayout({
    required this.mag,
    required this.x,
    required this.y,
    required this.sizeDots,
  });
}

class ZplGenerator {
  static const int _labelWidth = 780;
  static const int _marginX = 40;
  static const int _printableRight = _labelWidth - _marginX; // 740

  /// Estimates QR Model 2 module count (including minimal quiet margin) for ECC Q byte mode.
  static int _estimateQrModules(int byteLength) {
    if (byteLength <= 62) return 33;
    if (byteLength <= 106) return 45;
    if (byteLength <= 152) return 57;
    if (byteLength <= 222) return 69;
    if (byteLength <= 322) return 81;
    if (byteLength <= 482) return 97;
    if (byteLength <= 715) return 117;
    if (byteLength <= 985) return 137;
    return 177;
  }

  /// Picks the largest QR magnification (6..2) that fits inside [maxWidth] x [maxHeight]
  /// and anchors it either right-aligned (inline) or centered (dedicated QR page).
  static _QrLayout _computeQrLayout({
    required String qrData,
    required int regionX,
    required int regionY,
    required int maxWidth,
    required int maxHeight,
    required bool centered,
    int minMag = 2,
    int maxMag = 6,
  }) {
    final modules = _estimateQrModules(qrData.length);
    final limit = maxWidth < maxHeight ? maxWidth : maxHeight;

    int chosenMag = minMag;
    for (int m = maxMag; m >= minMag; m--) {
      if (modules * m <= limit) {
        chosenMag = m;
        break;
      }
    }

    final sizeDots = modules * chosenMag;
    int x = centered
        ? regionX + ((maxWidth - sizeDots) ~/ 2)
        : (_printableRight - sizeDots);
    int y = centered
        ? regionY + ((maxHeight - sizeDots) ~/ 2)
        : regionY;

    if (x < _marginX) x = _marginX;
    if (y < regionY) y = regionY;

    return _QrLayout(mag: chosenMag, x: x, y: y, sizeDots: sizeDots);
  }

  /// Generates a premium ZPL label for a 100mm x 100mm (4x4 inch) label.
  /// Assumes 203 DPI (8 dots/mm). 100mm = 800 dots.
  static String generateItemLabel({
    required String soNumber,
    required String customerName,
    String? customerCode,
    required String productCode,
    required String description,
    required double weight,
    required String unit,
    required String qrData,
    String? lotNumber,
    String? productionDate,
    String? expiryDate,
    String? auditId,
    String? salesman,
    double? eaQuantity,
  }) {
    final now = DateFormat('dd.MM.yy HH:mm').format(DateTime.now());

    DateTime parsedProdDate;
    if (productionDate != null) {
      try {
        parsedProdDate = DateFormat('dd/MM/yyyy').parse(productionDate);
      } catch (_) {
        parsedProdDate = DateTime.now();
      }
    } else {
      parsedProdDate = DateTime.now();
    }

    final prodDate = DateFormat('dd/MM/yyyy').format(parsedProdDate);
    final expDate =
        expiryDate ??
        DateFormat(
          'dd/MM/yyyy',
        ).format(parsedProdDate.add(const Duration(days: 5)));

    String quantityZpl;
    if (unit.toUpperCase() == 'EA' || unit.toUpperCase() == 'PCS') {
      quantityZpl =
          "^FO40,490^A0N,70,70^FD${weight.toStringAsFixed(3)} KG^FS\n"
          "^FO40,570^A0N,70,70^FD${(eaQuantity ?? 0).toStringAsFixed(3)} $unit^FS";
    } else {
      quantityZpl =
          "^FO40,490^A0N,70,70^FD${weight.toStringAsFixed(3)} $unit^FS";
    }

    return """
^XA
^CI28
^PW780
^LL780

-- Top Section: Code & Description --

^FO400,40^A0N,30,30^FB360,2,R^FDINNODIS POULTRY LTD^FS
^FO40,40^A0N,40,40^FD$productCode^FS
^FO40,80^A0N,30,30^FB700,2,L^FD$description^FS


-- Customer & SO --
^FO40,140^A0N,35,35^FD${customerCode ?? "N/A"}^FS
^FO40,175^A0N,35,35^FB700,1,L^FD$customerName^FS
^FO40,210^A0N,35,35^FDIPLSO Number: $soNumber^FS

-- Middle Divider --
^FO40,240^GB700,3,3^FS

-- Batch/Date Info --
^FO40,270^A0N,30,30^FDLot Number: ${lotNumber ?? "N/A"}^FS
^FO460,270^A0N,25,25^FDSM: ${salesman ?? ""}^FS
^FO40,315^A0N,30,30^FDProduction Date: $prodDate^FS
^FO40,360^A0N,30,30^FDExpiry Date: $expDate^FS

-- QR Code (Moved up 2cm from 480 to 320) --
^FO460,360^BQN,2,6^FDQA,$qrData^FS

-- Large Quantity --
^FO40,440^A0N,40,40^FDQuantity:^FS
$quantityZpl

-- Footer / Audit --
^FO40,750^A0N,18,18^FDPrinted at: $now^FS

^XZ
""";
  }

  static String generateCrateLabel({
    required String soNumber,
    required String customerName,
    String? customerCode,
    required String deliveryDate,
    required List<Map<String, String>> items,
    required String unit,
    required String qrData,
    String? auditId,
  }) {
    double total = items.fold(
      0.0,
      (val, item) => val + (double.tryParse(item['weight'] ?? '0') ?? 0.0),
    );
    final now = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    int totalItems = items.length;
    final inlineQr = _computeQrLayout(
      qrData: qrData,
      regionX: 390,
      regionY: 270,
      maxWidth: 350,
      maxHeight: 330,
      centered: false,
    );
    bool separateQrPage = totalItems > 10 || inlineQr.mag < 3;
    int itemsPerPage = separateQrPage ? 20 : 10;

    int productPages = (totalItems / itemsPerPage).ceil();
    if (productPages == 0) productPages = 1;

    // Dynamic Spacing based on Delivery Date
    bool hasDelivery = deliveryDate != "N/A" && deliveryDate.isNotEmpty;
    int afterDividerY = hasDelivery ? 280 : 230;
    int itemsStartY = hasDelivery ? 320 : 270;

    final dedicatedQr = _computeQrLayout(
      qrData: qrData,
      regionX: _marginX,
      regionY: hasDelivery ? 280 : 220,
      maxWidth: 700,
      maxHeight: hasDelivery ? 440 : 500,
      centered: true,
    );
    final qrX = inlineQr.x;
    final qrMag = inlineQr.mag;
    final centerQrX = dedicatedQr.x;
    final centerQrY = dedicatedQr.y;
    final centerQrMag = dedicatedQr.mag;

    String finalZpl = "";

    for (int page = 0; page < productPages; page++) {
      int startIdx = page * itemsPerPage;
      int endIdx = startIdx + itemsPerPage;
      if (endIdx > totalItems) endIdx = totalItems;

      String itemLines = "";
      int yLeft = itemsStartY;
      int yRight = itemsStartY;

      for (var i = startIdx; i < endIdx; i++) {
        bool isLeft = (i - startIdx) < 10; // First 10 items on left

        int y = isLeft ? yLeft : yRight;
        int xCode = isLeft ? 40 : 420;
        int xWeight = isLeft ? 240 : 620;

        itemLines += "^FO$xCode,$y^A0N,25,25^FD${items[i]['itemCode']}^FS\n";
        String displayUnit = (unit == 'EA' || unit == 'PCS') ? 'KG' : unit;
        String weightStr = "${items[i]['weight']} $displayUnit";
        if (items[i]['eaQuantity'] != null &&
            double.tryParse(items[i]['eaQuantity']!) != null &&
            double.parse(items[i]['eaQuantity']!) > 0) {
          weightStr =
              "${double.parse(items[i]['eaQuantity']!).toStringAsFixed(3)}EA  $weightStr";
        }
        itemLines += "^FO$xWeight,$y^A0N,25,25^FD$weightStr^FS\n";

        if (isLeft)
          yLeft += 30;
        else
          yRight += 30;
      }

      String pageTitle = separateQrPage
          ? "CRATE(${page + 1}/$productPages)"
          : "CRATE";

      String headers =
          "^FO40,$afterDividerY^A0N,25,25^FDPRODUCT^FS\n^FO240,$afterDividerY^A0N,25,25^FDWEIGHT^FS";
      if (separateQrPage && (endIdx - startIdx) > 10) {
        headers +=
            "\n^FO420,$afterDividerY^A0N,25,25^FDPRODUCT^FS\n^FO620,$afterDividerY^A0N,25,25^FDWEIGHT^FS";
      }

      String qrBlock = separateQrPage
          ? ""
          : "^FO$qrX,$itemsStartY^BQN,2,$qrMag^FDQA,$qrData^FS";
      String deliveryBlock = hasDelivery
          ? "^FO40,230^A0N,30,30^FDDELIVERY: $deliveryDate^FS"
          : "";
      String customerCodeBlock = customerCode ?? "N/A";

      finalZpl +=
          """
^XA
^CI28
^PW780
^LL780

-- Top Section: Code & Description --

^FO400,40^A0N,30,30^FB360,2,R^FDINNODIS POULTRY LTD^FS
^FO40,40^A0N,40,40^FD$pageTitle^FS

-- Customer & SO --
^FO40,90^A0N,35,35^FD$customerCodeBlock^FS
^FO40,125^A0N,35,35^FB700,1,L^FD$customerName^FS
^FO40,160^A0N,35,35^FDIPLSO Number: $soNumber^FS

-- Middle Divider --
^FO40,200^GB700,3,3^FS

-- Delivery Date Info --
$deliveryBlock

-- Header --
$headers

-- QR Code --
$qrBlock

-- Items List --
$itemLines
-- Large Quantity --
^FO40,620^A0N,30,30^FDTOTAL WEIGHT:^FS
^FO40,650^A0N,50,50^FD${total.toStringAsFixed(3)} $unit^FS

-- Footer / Audit --
^FO40,750^A0N,18,18^FDPrinted at: $now^FS

^XZ
""";
    }

    if (separateQrPage) {
      String deliveryBlock = hasDelivery
          ? "^FO40,230^A0N,30,30^FDDELIVERY: $deliveryDate^FS"
          : "";
      String customerCodeBlock = customerCode ?? "N/A";

      finalZpl +=
          """
^XA
^CI28
^PW780
^LL780

-- Top Section: Code & Description --

^FO400,40^A0N,30,30^FB360,2,R^FDINNODIS POULTRY LTD^FS
^FO40,40^A0N,40,40^FDCRATE QR LABEL^FS

-- Customer & SO --
^FO40,90^A0N,35,35^FD$customerCodeBlock^FS
^FO40,125^A0N,35,35^FB700,1,L^FD$customerName^FS
^FO40,160^A0N,35,35^FDIPLSO Number: $soNumber^FS

-- Middle Divider --
^FO40,200^GB700,3,3^FS

-- Delivery Date Info --
$deliveryBlock

-- QR Code Prominent --
^FO$centerQrX,$centerQrY^BQN,2,$centerQrMag^FDQA,$qrData^FS

-- Footer / Audit --
^FO40,750^A0N,18,18^FDPrinted at: $now^FS

^XZ
""";
    }

    return finalZpl;
  }

  static String generateEodLabel({
    required String workOrder,
    required String dateStr,
    required List<dynamic> items,
  }) {
    final now = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    double totalWeight = items.fold(
      0.0,
      (sum, item) => sum + (item.manufactured ?? 0.0),
    );

    String itemLines = "";
    int y = 350;
    // Show top 8 items on the label summary
    for (var i = 0; i < items.length && i < 8; i++) {
      final item = items[i];
      itemLines += "^FO50,$y^A0N,22,22^FD${item.itemCode}^FS";
      itemLines +=
          "^FO200,$y^A0N,22,22^FD${item.manufactured.toStringAsFixed(2)}^FS";
      itemLines += "^FO350,$y^A0N,22,22^FD${item.location}^FS";
      itemLines += "^FO500,$y^A0N,22,22^FD${item.lotNumber}^FS";
      y += 30;
    }

    return """
^XA
^CI28
^PW800
^LL800

^FO50,40^GB700,70,70^FS
^FO100,60^A0N,40,40^FR^FB612,1,C^FDEOD PRODUCTION SUMMARY^FS

^FO50,140^A0N,30,30^FDWORK ORDER:^FS
^FO280,140^A0N,35,35^FD$workOrder^FS

^FO50,190^A0N,30,30^FDPROD DATE:^FS
^FO250,190^A0N,35,35^FD$dateStr^FS

^FO50,250^GB700,3,3^FS
^FO50,270^A0N,30,30^FDTOTAL PRODUCTION:^FS
^FO350,265^A0N,50,50^FD${totalWeight.toStringAsFixed(3)} KG^FS
^FO50,315^GB700,3,3^FS

^FO50,325^A0N,20,20^FDCODE^FS
^FO200,325^A0N,20,20^FDQTY^FS
^FO350,325^A0N,20,20^FDLOC^FS
^FO500,325^A0N,20,20^FDLOT^FS

$itemLines

^FO50,680^GB700,3,3^FS
^FO50,700^A0N,20,20^FDPrinted at: $now^FS
^FO50,730^A0N,20,20^FDIndustrial Tracking System - EOD Module^FS

^FO50,770^GB700,25,25^FS
^FO100,775^A0N,18,18^FR^FB612,1,C^FDVERIFIED BY PRODUCTION SUPERVISOR^FS

^XZ
""";
  }

  static String generatePaletteLabel({
    required int soCount,
    required String customerName,
    required String deliveryDate,
    required double totalWeight,
    required String unit,
    required String qrData,
    required Map<String, Map<String, dynamic>> manifest,
    String? auditId,
  }) {
    final now = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    // Flatten every SO and item so nothing is ever silently truncated
    final List<({bool isHeader, String left, String right})> lines = [];
    for (final entry in manifest.entries) {
      final so = entry.key;
      final data = entry.value;
      final items = List<Map<String, String>>.from(data['items'] ?? []);

      lines.add((isHeader: true, left: 'SO: $so', right: ''));
      for (final item in items) {
        final prod = item['itemCode'] ?? 'N/A';
        final wgt = '${item['weight'] ?? '0.00'} $unit';
        lines.add((isHeader: false, left: prod, right: wgt));
      }
    }

    // Header reclaimed from y=360 down to y=185 (~175 dots / ~22mm saved)
    const int headerTitleY = 35;
    const int customerY = 85;
    const int metaY = 125;
    const int dividerY = 165;
    const int sectionHeaderY = 180;
    const int itemsStartY = 212;
    const int lineHeight = 26;
    const int rowsPerColumn = 15; // 212 + 15*26 = 602 (leaves space above Total at y=620)
    const int inlineMaxLines = 12;

    final inlineQr = _computeQrLayout(
      qrData: qrData,
      regionX: 400,
      regionY: itemsStartY,
      maxWidth: 340,
      maxHeight: 380,
      centered: false,
    );

    final bool separateQrPage = lines.length > inlineMaxLines || inlineQr.mag < 3;
    final int linesPerPage = separateQrPage ? (rowsPerColumn * 2) : inlineMaxLines;

    int manifestPages = (lines.length / linesPerPage).ceil();
    if (manifestPages == 0) manifestPages = 1;

    String buildLinesZpl(int startIdx, int endIdx) {
      final sb = StringBuffer();
      for (int i = startIdx; i < endIdx; i++) {
        final localIdx = i - startIdx;
        final isLeft = !separateQrPage || localIdx < rowsPerColumn;
        final row = isLeft ? localIdx : (localIdx - rowsPerColumn);
        final y = itemsStartY + (row * lineHeight);
        final entry = lines[i];

        if (entry.isHeader) {
          final x = isLeft ? 40 : 410;
          sb.writeln("^FO$x,$y^A0N,22,22^FD${entry.left}^FS");
        } else {
          final xProd = isLeft ? 55 : 425;
          final xWgt = isLeft ? 235 : 605;
          sb.writeln("^FO$xProd,$y^A0N,20,20^FD${entry.left}^FS");
          sb.writeln("^FO$xWgt,$y^A0N,20,20^FD${entry.right}^FS");
        }
      }
      return sb.toString();
    }

    String finalZpl = "";

    for (int page = 0; page < manifestPages; page++) {
      final startIdx = page * linesPerPage;
      int endIdx = startIdx + linesPerPage;
      if (endIdx > lines.length) endIdx = lines.length;

      final pageTitle = (manifestPages > 1 || separateQrPage)
          ? "PALETTE (${page + 1}/$manifestPages)"
          : "PALETTE MASTER LABEL";

      final hasRightCol = separateQrPage && (endIdx - startIdx) > rowsPerColumn;
      String sectionHeader = "^FO40,$sectionHeaderY^A0N,22,22^FDEXPLODED MANIFEST^FS";
      if (hasRightCol) {
        sectionHeader += "\n^FO410,$sectionHeaderY^A0N,22,22^FDCONT.^FS";
      }

      final qrBlock = separateQrPage
          ? ""
          : "^FO${inlineQr.x},${inlineQr.y}^BQN,2,${inlineQr.mag}^FDQA,$qrData^FS";

      finalZpl += """
^XA
^CI28
^PW780
^LL780

-- Top Section: Compact Header --
^FO40,$headerTitleY^A0N,38,38^FD$pageTitle^FS
^FO420,$headerTitleY^A0N,26,26^FB320,2,R^FDINNODIS POULTRY LTD^FS

-- Customer & Meta --
^FO40,$customerY^A0N,30,30^FB700,1,L^FDCUST: $customerName^FS
^FO40,$metaY^A0N,26,26^FDTOTAL SOs: $soCount^FS
^FO340,$metaY^A0N,26,26^FDDELIVERY: $deliveryDate^FS

-- Middle Divider --
^FO40,$dividerY^GB700,3,3^FS

-- Header --
$sectionHeader

-- QR Code --
$qrBlock

-- Items List --
${buildLinesZpl(startIdx, endIdx)}
-- Large Quantity --
^FO40,620^A0N,28,28^FDTOTAL WEIGHT:^FS
^FO40,650^A0N,46,46^FD${totalWeight.toStringAsFixed(3)} $unit^FS

-- Footer / Audit --
^FO40,702^GB700,3,3^FS
^FO40,718^A0N,22,22^FDLabel ID: ${auditId ?? "INTERNAL"}^FS
^FO40,748^A0N,18,18^FDPrinted at: $now^FS

^XZ
""";
    }

    if (separateQrPage) {
      final dedicatedQr = _computeQrLayout(
        qrData: qrData,
        regionX: _marginX,
        regionY: 185,
        maxWidth: 700,
        maxHeight: 490,
        centered: true,
      );

      finalZpl += """
^XA
^CI28
^PW780
^LL780

-- Top Section: Compact Header --
^FO40,$headerTitleY^A0N,38,38^FDPALETTE QR LABEL^FS
^FO420,$headerTitleY^A0N,26,26^FB320,2,R^FDINNODIS POULTRY LTD^FS

-- Customer & Meta --
^FO40,$customerY^A0N,30,30^FB700,1,L^FDCUST: $customerName^FS
^FO40,$metaY^A0N,26,26^FDTOTAL SOs: $soCount^FS
^FO340,$metaY^A0N,26,26^FDDELIVERY: $deliveryDate^FS

-- Middle Divider --
^FO40,$dividerY^GB700,3,3^FS

-- Centered Maximized QR Code --
^FO${dedicatedQr.x},${dedicatedQr.y}^BQN,2,${dedicatedQr.mag}^FDQA,$qrData^FS

-- Footer / Audit --
^FO40,702^GB700,3,3^FS
^FO40,718^A0N,22,22^FDLabel ID: ${auditId ?? "INTERNAL"}^FS
^FO40,748^A0N,18,18^FDPrinted at: $now^FS

^XZ
""";
    }

    return finalZpl;
  }
}
