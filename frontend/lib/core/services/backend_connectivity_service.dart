import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import '../config/api_config.dart';

/// Fleet-safe singleton that tracks real-time reachability to the backend API.
///
/// Design for 40-100+ concurrent tablets:
/// - Pings lightweight anonymous `GET /api/health` (0 DB hits, no rate limit).
/// - Piggybacks on normal API traffic via [reportOnline] / [reportOffline]:
///   skips scheduled pings if a real request succeeded within the last 15s.
/// - Adds random ±3s jitter around a 20s base interval to prevent thundering herd.
/// - Pauses completely when the app is backgrounded and checks immediately on resume.
class BackendConnectivityService with WidgetsBindingObserver {
  static final BackendConnectivityService instance = BackendConnectivityService._internal();
  BackendConnectivityService._internal();

  static const int _baseIntervalSeconds = 20;
  static const int _jitterSeconds = 3;
  static const Duration _piggybackSkipWindow = Duration(seconds: 15);
  static const Duration _probeTimeout = Duration(seconds: 3);

  final ValueNotifier<bool> isOnline = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isChecking = ValueNotifier<bool>(false);
  final math.Random _random = math.Random();

  Dio? _probeDio;
  Timer? _nextPingTimer;
  DateTime? _lastOnlineAt;
  bool _isStarted = false;
  bool _isAppForeground = true;
  bool _probeInFlight = false;

  void startMonitoring() {
    if (_isStarted) return;
    _isStarted = true;
    WidgetsBinding.instance.addObserver(this);
    _initClient();
    unawaited(checkNow());
    _scheduleNextPing();
  }

  void _initClient() {
    if (_probeDio != null) return;
    final dio = Dio(
      BaseOptions(
        baseUrl: ApiConfig.baseUrl,
        connectTimeout: _probeTimeout,
        receiveTimeout: _probeTimeout,
        sendTimeout: _probeTimeout,
        validateStatus: (code) => code != null && code < 500,
      ),
    );
    if (kDebugMode && !kIsWeb) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.badCertificateCallback =
            (X509Certificate cert, String host, int port) =>
                ApiConfig.isAllowedDevHost(host);
        return client;
      };
    }
    _probeDio = dio;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
      unawaited(checkNow());
      _scheduleNextPing();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _isAppForeground = false;
      _nextPingTimer?.cancel();
      _nextPingTimer = null;
    }
  }

  /// Called by NetworkService whenever a real backend HTTP response is received.
  void reportOnline() {
    _lastOnlineAt = DateTime.now();
    if (!isOnline.value) {
      isOnline.value = true;
    }
  }

  /// Called by NetworkService whenever a socket / connection timeout failure occurs.
  void reportOffline() {
    if (isOnline.value) {
      isOnline.value = false;
    }
  }

  void _scheduleNextPing() {
    _nextPingTimer?.cancel();
    if (!_isStarted || !_isAppForeground) return;

    final jitter = _random.nextInt((_jitterSeconds * 2) + 1) - _jitterSeconds;
    final delaySeconds = (_baseIntervalSeconds + jitter).clamp(10, 30);

    _nextPingTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (!_isAppForeground) return;
      final lastOk = _lastOnlineAt;
      final recentlyConfirmed = isOnline.value &&
          lastOk != null &&
          DateTime.now().difference(lastOk) < _piggybackSkipWindow;

      if (!recentlyConfirmed) {
        await checkNow();
      }
      _scheduleNextPing();
    });
  }

  /// Immediately probes `GET /api/health` and updates [isOnline].
  Future<bool> checkNow() async {
    if (_probeInFlight) return isOnline.value;
    _probeInFlight = true;
    isChecking.value = true;
    _initClient();

    try {
      final response = await _probeDio!.get('health');
      final code = response.statusCode ?? 0;
      final reachable = code >= 200 && code < 500;
      if (reachable) {
        _lastOnlineAt = DateTime.now();
      }
      if (isOnline.value != reachable) {
        isOnline.value = reachable;
      }
      return reachable;
    } catch (_) {
      if (isOnline.value) {
        isOnline.value = false;
      }
      return false;
    } finally {
      _probeInFlight = false;
      isChecking.value = false;
    }
  }
}
