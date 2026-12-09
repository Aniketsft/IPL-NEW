import 'package:flutter/material.dart';
import '../services/backend_connectivity_service.dart';

/// Simple green/red indicator light showing live reachability to the backend API.
/// Tapping triggers an immediate re-check.
class BackendStatusLight extends StatefulWidget {
  final bool showLabel;

  const BackendStatusLight({
    super.key,
    this.showLabel = false,
  });

  @override
  State<BackendStatusLight> createState() => _BackendStatusLightState();
}

class _BackendStatusLightState extends State<BackendStatusLight> {
  @override
  void initState() {
    super.initState();
    BackendConnectivityService.instance.startMonitoring();
  }

  @override
  Widget build(BuildContext context) {
    final service = BackendConnectivityService.instance;

    return ValueListenableBuilder<bool>(
      valueListenable: service.isOnline,
      builder: (context, online, _) {
        final Color dotColor = online ? const Color(0xFF10B981) : const Color(0xFFEF4444);
        final String tooltip = online
            ? 'Backend Online (Tap to re-check)'
            : 'Backend Offline (Tap to retry)';

        return Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: () => service.checkNow(),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: dotColor.withValues(alpha: 0.6),
                          blurRadius: 6,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                  ),
                  if (widget.showLabel) ...[
                    const SizedBox(width: 5),
                    Text(
                      online ? 'Online' : 'Offline',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: dotColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
