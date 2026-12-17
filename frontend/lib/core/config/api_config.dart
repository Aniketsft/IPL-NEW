import 'dart:io';
import 'package:flutter/foundation.dart';
import 'auth_config.dart';
export 'auth_config.dart';

class ApiConfig {
  /// Canonical session and inactivity timeout defined centrally in [AuthConfig].
  static const Duration sessionTimeout = AuthConfig.sessionTimeout;

  /// Base IP Address for the backend server.
  /// Update this value to change the IP globally across the app.
  /// Optional compile-time overrides for fleet/production releases (Option A: Internal Domain + CA):
  /// Example:
  ///   flutter build apk --release --dart-define=API_HOST=van-api.innodis.mu --dart-define=API_PORT=7176
  static const String _envHost = String.fromEnvironment('API_HOST', defaultValue: '');
  static const String _envPort = String.fromEnvironment('API_PORT', defaultValue: '');

  /// Default local PC IP address for development testing (HTTPS on port 7176).
  /// Update this value or pass --dart-define=API_HOST=... for production internal domain.
  static const String serverIp = '192.168.1.56';

  //'192.168.100.13';
  // 192.168.1.62 sft
  //'192.168.100.156'; Home
  
  // 10.131.28.227
  // 192.168.100.10 innodis winter
  // 192.168.120.2 innodis server
  // 172.26.106.82 innodis wifi pokemon
  // http://192.168.120.7/ server x3
  // 10.131.28.227 IPLL pokemon
  // winter 192.168.100.214 ipl

  /// Port number for the backend server. (Default is 5004)
  static const String serverPort = '5004';
  /// HTTPS/TLS port number for the backend server (Default .NET Kestrel HTTPS port is 7176, or 443 behind IIS/reverse proxy).
  static const String serverPort = '7176';

  /// Port for local development (standard .NET HTTPS port)
  /// Port for local desktop/web development (standard .NET HTTPS port)
  static const String localPort = '7176';

  /// Generates the base URL for API calls based on the platform.
  /// Effective host resolved from `--dart-define=API_HOST` or [serverIp].
  static String get activeHost =>
      _envHost.trim().isNotEmpty ? _envHost.trim() : serverIp.trim();

  /// Effective HTTPS port resolved from `--dart-define=API_PORT` or [serverPort].
  static String get activePort =>
      _envPort.trim().isNotEmpty ? _envPort.trim() : serverPort.trim();

  /// Hosts allowed to use a local self-signed ASP.NET Core dev certificate
  /// strictly when running in debug mode ([kDebugMode] == true).
  /// In release builds, this is never used and full CA TLS validation is enforced.
  static bool isAllowedDevHost(String host) {
    final normalized = host.trim().toLowerCase();
    return normalized == activeHost.toLowerCase() ||
        normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '10.0.2.2';
  }

  /// Generates the HTTPS (TLS 1.2/1.3) base URL for API calls based on the platform.
  static String get baseUrl {
    final cleanIp = serverIp.trim();
    final cleanPort = serverPort.trim();
    final cleanHost = activeHost;
    final cleanPort = activePort;
    if (!kIsWeb) {
      if (Platform.isAndroid || Platform.isIOS) {
        return 'http://$cleanIp:$cleanPort/api/';
        final portSuffix = (cleanPort.isEmpty || cleanPort == '443') ? '' : ':$cleanPort';
        return 'https://$cleanHost$portSuffix/api/';
      }
    }
    return 'https://localhost:$localPort/api/';
  }
}
