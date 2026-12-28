import 'package:flutter/material.dart';

/// Global Stock Status Parameter (Sage X3 STOCK.STA_0 mapping)
/// - A: Approved / Prime Sellable Stock (Strictly available for sales invoices)
/// - Q: Quarantine / Returned Goods (Customer returns awaiting quality check/inspection)
/// - R: Rejected / Issue in Stock (Damaged, expired, or defective goods)
enum StockStatus {
  approved('A', 'Approved / Sellable', 'Prime sellable inventory'),
  quarantine('Q', 'Returned (Quarantine)', 'Customer returns under inspection'),
  rejected('R', 'Issue in Stock', 'Damaged or defective inventory');

  final String code;
  final String label;
  final String description;

  const StockStatus(this.code, this.label, this.description);

  static StockStatus fromCode(String? code) {
    if (code == null || code.trim().isEmpty) return StockStatus.approved;
    final normalized = code.trim().toUpperCase();
    for (final status in StockStatus.values) {
      if (status.code == normalized) return status;
    }
    if (normalized.startsWith(codeQuarantine)) return StockStatus.quarantine;
    if (normalized.startsWith(codeRejected)) return StockStatus.rejected;
    if (normalized.startsWith(codeApproved)) return StockStatus.approved;
    // Fail-closed: unknown non-empty status codes must not be treated as sellable.
    return StockStatus.rejected;
  }

  static bool isRawSellable(String? rawCode, {String? expiryDate, DateTime? now}) {
    if (isDateExpired(expiryDate, now: now)) return false;
    if (rawCode == null || rawCode.trim().isEmpty) return true;
    final normalized = rawCode.trim().toUpperCase();
    return normalized == codeApproved || normalized.startsWith(codeApproved);
  }

  /// Normalizes a date string (ISO 8601 or `YYYY-MM-DD`) into `YYYY-MM-DD`.
  /// Returns `null` for empty strings or Sage X3 sentinel dates (`<= 1900-01-01`).
  static String? normalizeExpiryDate(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    final dt = DateTime.tryParse(str);
    if (dt != null) {
      if (dt.year <= 1900) return null;
      final y = dt.year.toString().padLeft(4, '0');
      final m = dt.month.toString().padLeft(2, '0');
      final d = dt.day.toString().padLeft(2, '0');
      return '$y-$m-$d';
    }
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(str);
    if (match != null) {
      final y = int.tryParse(match.group(1)!) ?? 0;
      if (y <= 1900) return null;
      return '${match.group(1)}-${match.group(2)}-${match.group(3)}';
    }
    return null;
  }

  /// Business rule: Sellable TODAY, NOT tomorrow.
  /// Returns `true` strictly when `expiryDate < today` (date-only comparison).
  static bool isDateExpired(String? expiryDate, {DateTime? now}) {
    final norm = normalizeExpiryDate(expiryDate);
    if (norm == null) return false;
    final ref = now ?? DateTime.now();
    final todayStr =
        '${ref.year.toString().padLeft(4, '0')}-${ref.month.toString().padLeft(2, '0')}-${ref.day.toString().padLeft(2, '0')}';
    return norm.compareTo(todayStr) < 0;
  }

  /// Returns `true` when `expiryDate == today` (still sellable today, expires tomorrow).
  static bool isExpiringToday(String? expiryDate, {DateTime? now}) {
    final norm = normalizeExpiryDate(expiryDate);
    if (norm == null) return false;
    final ref = now ?? DateTime.now();
    final todayStr =
        '${ref.year.toString().padLeft(4, '0')}-${ref.month.toString().padLeft(2, '0')}-${ref.day.toString().padLeft(2, '0')}';
    return norm == todayStr;
  }

  /// Formats a normalized `YYYY-MM-DD` date as `24 Dec 2026`.
  static String formatShortExpiry(String? expiryDate) {
    final norm = normalizeExpiryDate(expiryDate);
    if (norm == null) return 'No expiry';
    final parts = norm.split('-');
    if (parts.length != 3) return norm;
    final y = parts[0];
    final m = int.tryParse(parts[1]) ?? 0;
    final d = int.tryParse(parts[2]) ?? 0;
    const months = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    if (m < 1 || m > 12 || d < 1 || d > 31) return norm;
    return '${d.toString().padLeft(2, '0')} ${months[m]} $y';
  }

  /// Canonical combined sellability & badge helper for UI and guards.
  static ({
    StockStatus status,
    String? normalizedExpiry,
    bool isExpired,
    bool isExpiringToday,
    bool isSellable,
    String expiryLabel,
    String statusBadgeLabel,
  }) evaluateLot({
    required String? stockStatus,
    String? expiryDate,
    DateTime? now,
  }) {
    final status = fromCode(stockStatus);
    final normExp = normalizeExpiryDate(expiryDate);
    final expired = isDateExpired(normExp, now: now);
    final expToday = isExpiringToday(normExp, now: now);
    final sellable = status.isSellable && !expired;

    final String expiryLabel =
        normExp != null ? formatShortExpiry(normExp) : 'No expiry';

    final String statusBadgeLabel;
    if (expired && status == StockStatus.approved) {
      statusBadgeLabel = 'EXPIRED';
    } else if (expired && status == StockStatus.quarantine) {
      statusBadgeLabel = 'Q • EXPIRED';
    } else if (expired && status == StockStatus.rejected) {
      statusBadgeLabel = 'R • EXPIRED';
    } else if (expToday && status == StockStatus.approved) {
      statusBadgeLabel = 'A • Exp Today';
    } else {
      switch (status) {
        case StockStatus.approved:
          statusBadgeLabel = 'A • Sellable';
        case StockStatus.quarantine:
          statusBadgeLabel = 'Q • Quarantine';
        case StockStatus.rejected:
          statusBadgeLabel = 'R • Damaged';
      }
    }

    return (
      status: status,
      normalizedExpiry: normExp,
      isExpired: expired,
      isExpiringToday: expToday,
      isSellable: sellable,
      expiryLabel: expiryLabel,
      statusBadgeLabel: statusBadgeLabel,
    );
  }

  String get shortLabel {
    switch (this) {
      case StockStatus.approved:
        return 'Status A • Sellable';
      case StockStatus.quarantine:
        return 'Status Q • Quarantine';
      case StockStatus.rejected:
        return 'Status R • Damaged';
    }
  }

  static StockStatus fromReturnReason(String? reason) {
    final upper = (reason ?? '').trim().toUpperCase();
    if (upper.isEmpty) return StockStatus.approved;
    if (upper.contains('DEF') || upper.contains('DAM') || upper.contains('REJ')) {
      return StockStatus.rejected;
    }
    if (upper.contains('EXP') || upper.contains('QUAR')) {
      return StockStatus.quarantine;
    }
    if (upper.contains('RET') || upper.contains('NORM') || upper.contains('GOOD')) {
      return StockStatus.approved;
    }
    return StockStatus.quarantine;
  }

  Color badgeColor({bool isDark = false}) {
    switch (this) {
      case StockStatus.approved:
        return Colors.green;
      case StockStatus.quarantine:
        return isDark ? Colors.amber : Colors.orange.shade800;
      case StockStatus.rejected:
        return Colors.redAccent;
    }
  }

  bool get isSellable => this == StockStatus.approved;

  static const String codeApproved = 'A';
  static const String codeQuarantine = 'Q';
  static const String codeRejected = 'R';
}

/// Prompt condition chosen by the user when creating a Customer Return:
/// - Normal -> Restocked to Approved (A) and can be sold again
/// - Damaged -> Rejected / Damaged (R) and cannot be sold
/// - Expired -> Quarantined (Q) and cannot be sold
enum ReturnCondition {
  normal('NORMAL', 'Normal', 'A', 'RET', 'Good condition / Back to sellable stock (A)', Icons.check_circle_outline, Colors.green),
  damaged('DAMAGED', 'Damaged', 'R', 'DEF', 'Defective / Damaged (Status R - Rejected)', Icons.broken_image_outlined, Colors.redAccent),
  expired('EXPIRED', 'Expired', 'Q', 'EXP', 'Expired date (Quarantine Q)', Icons.event_busy_outlined, Colors.orange);

  final String id;
  final String label;
  final String stockStatus; // 'A', 'R', or 'Q'
  final String reasonCode;  // 'RET', 'DEF', 'EXP'
  final String description;
  final IconData icon;
  final Color color;

  const ReturnCondition(
    this.id,
    this.label,
    this.stockStatus,
    this.reasonCode,
    this.description,
    this.icon,
    this.color,
  );

  StockStatus get status => StockStatus.fromCode(stockStatus);

  String get stockBadgeLabel {
    switch (status) {
      case StockStatus.approved:
        return 'Stock A (Sellable)';
      case StockStatus.rejected:
        return 'Stock R (Damaged)';
      case StockStatus.quarantine:
        return 'Stock Q (Expired)';
    }
  }

  static ReturnCondition fromId(String? id) {
    if (id == null) return ReturnCondition.normal;
    final normalized = id.trim().toUpperCase();
    for (final c in ReturnCondition.values) {
      if (c.id == normalized || c.name.toUpperCase() == normalized) return c;
    }
    return ReturnCondition.normal;
  }
}

/// Bottom sheet dialog prompting the user to select the Return Condition
Future<ReturnCondition?> showReturnConditionDialog(BuildContext context) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;

  return showModalBottomSheet<ReturnCondition>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) {
      return Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.3),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Icon(Icons.assignment_return_rounded, color: theme.primaryColor, size: 24),
                const SizedBox(width: 10),
                const Text(
                  'Select Return Condition',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Specify return condition for inventory replenishment:',
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
            const SizedBox(height: 18),
            ...ReturnCondition.values.map((cond) {
              final badgeColor = cond.status.badgeColor(isDark: isDark);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12.0),
                child: Material(
                  color: isDark ? const Color(0xFF1E222A) : Colors.white,
                  elevation: isDark ? 0 : 2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: isDark ? Colors.white10 : Colors.black.withOpacity(0.06),
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.pop(ctx, cond),
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: cond.color.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(cond.icon, color: cond.color, size: 26),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      cond.label,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: badgeColor.withOpacity(0.15),
                                        borderRadius: BorderRadius.circular(6),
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
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  cond.description,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? Colors.white54 : Colors.black45,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: isDark ? Colors.white30 : Colors.black26,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      );
    },
  );
}
