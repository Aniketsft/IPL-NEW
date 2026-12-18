import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Expands a single scanned record into [count] individual records under Option A:
/// each generated record carries `pcs = 1` and a unique `syncId`, so that
/// `SUM(pcs)` across the batch in SQLite and MSSQL equals [count] (`x` times).
List<Map<String, dynamic>> expandMultipliedScansWithPcs(
  Map<String, dynamic> templateScan,
  int count, {
  required String Function() syncIdGenerator,
}) {
  if (count <= 0) return const [];
  return List<Map<String, dynamic>>.generate(count, (_) {
    final copy = Map<String, dynamic>.from(templateScan);
    copy['pcs'] = 1;
    copy['syncId'] = syncIdGenerator();
    return copy;
  });
}

/// Scanner-safe post-scan modal prompting the operator to enter the `"pcs"` UDF
/// for a single scan.
///
/// Uses a short delayed focus guard ([focusDelay]) so trailing `\r\n` keystrokes
/// from Zebra/Sunmi hardware barcode wedges do not pollute or auto-submit the field.
/// Returns the entered positive integer `pcs` on confirmation, or `null` if cancelled.
Future<int?> showScanPcsUdfDialog({
  required BuildContext context,
  required String barcode,
  required String productCode,
  required double weightKg,
  String unit = 'KG',
  int initialPcs = 1,
  Duration focusDelay = const Duration(milliseconds: 300),
}) {
  return showDialog<int>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ScanPcsUdfDialog(
      barcode: barcode,
      productCode: productCode,
      weightKg: weightKg,
      unit: unit,
      initialPcs: initialPcs,
      focusDelay: focusDelay,
    ),
  );
}

class _ScanPcsUdfDialog extends StatefulWidget {
  final String barcode;
  final String productCode;
  final double weightKg;
  final String unit;
  final int initialPcs;
  final Duration focusDelay;

  const _ScanPcsUdfDialog({
    required this.barcode,
    required this.productCode,
    required this.weightKg,
    required this.unit,
    required this.initialPcs,
    required this.focusDelay,
  });

  @override
  State<_ScanPcsUdfDialog> createState() => _ScanPcsUdfDialogState();
}

class _ScanPcsUdfDialogState extends State<_ScanPcsUdfDialog> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  Timer? _focusTimer;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialPcs > 0 ? widget.initialPcs.toString() : '',
    );
    _focusNode = FocusNode();

    if (widget.focusDelay > Duration.zero) {
      _focusTimer = Timer(widget.focusDelay, _focusAndSelectAll);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusAndSelectAll());
    }
  }

  void _focusAndSelectAll() {
    if (!mounted) return;
    if (_focusNode.canRequestFocus) {
      _focusNode.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    }
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    final int? parsed = int.tryParse(_controller.text.trim());
    if (parsed != null && parsed > 0) {
      Navigator.pop(context, parsed);
    } else {
      setState(() {
        _errorMessage = 'Please enter a valid number of pcs (> 0)';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final orange = theme.primaryColor;

    return AlertDialog(
      backgroundColor: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Row(
        children: [
          Icon(Icons.inventory_2_outlined, color: orange, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Enter Pieces (PCS)',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.05)
                  : Colors.black.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Product: ${widget.productCode}',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Weight: ${widget.weightKg.toStringAsFixed(3)} ${widget.unit}  •  ${widget.barcode}',
                  style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('scan_pcs_udf_input'),
            controller: _controller,
            focusNode: _focusNode,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            autofocus: false,
            onSubmitted: (_) => _submit(),
            style: TextStyle(
              color: isDark ? Colors.white : Colors.black87,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
            onChanged: (_) {
              if (_errorMessage != null) {
                setState(() => _errorMessage = null);
              }
            },
            decoration: InputDecoration(
              labelText: 'Pieces (pcs)',
              suffixText: 'pcs',
              errorText: _errorMessage,
              labelStyle: TextStyle(color: orange),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: orange, width: 1.5),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(
                  color: isDark ? Colors.white24 : Colors.black26,
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('scan_pcs_udf_cancel'),
          onPressed: () => Navigator.pop(context, null),
          child: Text(
            'CANCEL',
            style: TextStyle(
              color: isDark ? Colors.white54 : Colors.black54,
            ),
          ),
        ),
        ElevatedButton(
          key: const Key('scan_pcs_udf_confirm'),
          onPressed: _submit,
          style: ElevatedButton.styleFrom(backgroundColor: orange),
          child: const Text(
            'CONFIRM',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
