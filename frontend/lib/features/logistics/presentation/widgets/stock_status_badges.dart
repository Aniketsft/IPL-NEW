import 'package:flutter/material.dart';
import '../../domain/models/stock_status.dart';

/// Shared sleek status + expiry strip used across Product Selection,
/// Lot Selection, and Add Item Detail screens.
class StockStatusStrip extends StatelessWidget {
  final String? stockStatus;
  final String? expiryDate;
  final bool? isExpiredOverride;
  final bool showExpiry;
  final bool compact;
  final Widget? trailing;

  const StockStatusStrip({
    super.key,
    required this.stockStatus,
    this.expiryDate,
    this.isExpiredOverride,
    this.showExpiry = true,
    this.compact = false,
    this.trailing,
  });

  static Color accentColorFor({
    required StockStatus status,
    required bool isExpired,
    required bool isExpiringToday,
    required bool isDark,
  }) {
    if (isExpired) return Colors.redAccent;
    if (isExpiringToday && status == StockStatus.approved) {
      return isDark ? Colors.amber : Colors.orange.shade800;
    }
    return status.badgeColor(isDark: isDark);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final eval = StockStatus.evaluateLot(
      stockStatus: stockStatus,
      expiryDate: expiryDate,
    );
    final isExpired = eval.isExpired || (isExpiredOverride ?? false);
    final accent = accentColorFor(
      status: eval.status,
      isExpired: isExpired,
      isExpiringToday: eval.isExpiringToday,
      isDark: isDark,
    );

    final String pillLabel = isExpired && !eval.statusBadgeLabel.contains('EXPIRED')
        ? '${eval.status.code} • EXPIRED'
        : eval.statusBadgeLabel;

    final IconData pillIcon = isExpired
        ? Icons.event_busy_rounded
        : (eval.isExpiringToday && eval.status == StockStatus.approved
            ? Icons.schedule_rounded
            : (eval.status.isSellable
                ? Icons.check_circle_rounded
                : Icons.block_rounded));

    final Color mutedText = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final Color expiryTextColor = isExpired
        ? Colors.redAccent.withValues(alpha: isDark ? 0.9 : 0.85)
        : (eval.isExpiringToday
            ? (isDark ? Colors.amber : Colors.orange.shade800)
            : mutedText);

    return Wrap(
      spacing: compact ? 8 : 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 8,
            vertical: compact ? 2.5 : 3.5,
          ),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.16 : 0.11),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(pillIcon, size: compact ? 12 : 13, color: accent),
              const SizedBox(width: 4),
              Text(
                pillLabel,
                style: TextStyle(
                  fontSize: compact ? 10.5 : 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.25,
                  color: accent,
                ),
              ),
            ],
          ),
        ),
        if (showExpiry)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_outlined,
                size: compact ? 11 : 12,
                color: expiryTextColor,
              ),
              const SizedBox(width: 4),
              Text(
                eval.normalizedExpiry != null
                    ? '${isExpired ? 'Exp' : 'Exp'} ${eval.expiryLabel}'
                    : eval.expiryLabel,
                style: TextStyle(
                  fontSize: compact ? 11 : 11.5,
                  fontWeight: isExpired || eval.isExpiringToday
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: expiryTextColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        if (trailing != null) trailing!,
      ],
    );
  }
}
