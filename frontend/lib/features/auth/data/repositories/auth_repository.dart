import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:enterprise_auth_mobile/features/auth/domain/entities/user.dart';
import 'package:enterprise_auth_mobile/features/auth/domain/repositories/iauth_repository.dart';
import 'package:enterprise_auth_mobile/features/auth/data/models/user_dto.dart';
import 'package:enterprise_auth_mobile/core/secure_storage_service.dart';
import 'package:enterprise_auth_mobile/core/network_service.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/local/local_database_helper.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:enterprise_auth_mobile/core/config/auth_config.dart';
import 'package:enterprise_auth_mobile/core/services/device_heartbeat_service.dart';

class AuthRepository implements IAuthRepository {
  final NetworkService _networkService;
  final Dio _dio;
  final SecureStorageService _storageService;

  AuthRepository({
    required NetworkService networkService,
    required SecureStorageService storageService,
  }) : _networkService = networkService,
       _storageService = storageService,
       _dio = networkService.dio;

  Future<bool> syncDeviceLocation({
    String? siteCode,
    bool includeDocSequences = true,
  }) {
    return DeviceHeartbeatService(
      networkService: _networkService,
      storageService: _storageService,
    ).syncDeviceLocation(
      siteCode: siteCode,
      includeDocSequences: includeDocSequences,
    );
  }

  @override
  Future<User> login(String username, String password) async {
    try {
      final response = await _dio.post(
        'Auth/login',
        data: {'username': username, 'password': password},
      );

      final dto = UserDto.fromJson(response.data);

      // 1. Storage Service (Session tokens)
      await _storageService.saveToken(dto.token);
      await _storageService.saveUsername(dto.username);
      if (dto.siteCode != null) {
        await _storageService.saveSiteCode(dto.siteCode!);
      }

      // 2. Local DB (Offline caching)
      final db = await LocalDatabaseHelper.instance.database;
      final passHash = sha256.convert(utf8.encode(password)).toString();

      await db.insert(
        LocalDatabaseHelper.tableCachedUsers,
        {
          LocalDatabaseHelper.colUserUsername: dto.username,
          LocalDatabaseHelper.colUserPassHash: passHash,
          LocalDatabaseHelper.colUserPermissions: jsonEncode(dto.permissions),
          LocalDatabaseHelper.colUserEmail: dto.email,
          LocalDatabaseHelper.colUserId: dto.id,
          LocalDatabaseHelper.colUserSiteCode: dto.siteCode,
          LocalDatabaseHelper.colLastSyncTime: DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      return User(
        id: dto.id,
        username: dto.username,
        email: dto.email,
        permissions: dto.permissions.map((p) => p.toLowerCase()).toList(),
        siteCode: dto.siteCode,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout) {
        return _attemptOfflineLogin(username, password);
      }
      throw _handleDioError(e, 'Login');
    } catch (e) {
      throw 'Unexpected error: $e';
    }
  }

  Future<User> _attemptOfflineLogin(String username, String password) async {
    final db = await LocalDatabaseHelper.instance.database;
    final passHash = sha256.convert(utf8.encode(password)).toString();

    final maps = await db.query(
      LocalDatabaseHelper.tableCachedUsers,
      where:
          '${LocalDatabaseHelper.colUserUsername} = ? AND ${LocalDatabaseHelper.colUserPassHash} = ?',
      whereArgs: [username, passHash],
    );

    if (maps.isNotEmpty) {
      final row = maps.first;
      final permissions =
          jsonDecode(row[LocalDatabaseHelper.colUserPermissions] as String)
              as List;

      final lastSyncTimeStr = row[LocalDatabaseHelper.colLastSyncTime] as String?;
      if (lastSyncTimeStr != null) {
        final lastSyncTime = DateTime.parse(lastSyncTimeStr);
        // Use offlineLoginWindow (7 days) — fully decoupled from the UX inactivity timeout.
        // This allows field workers to log in without connectivity across a full work week.
        if (DateTime.now().difference(lastSyncTime) > AuthConfig.offlineLoginWindow) {
           throw 'Offline credentials have expired (>${AuthConfig.offlineLoginWindow.inDays} days without sync). Please connect to re-authenticate.';
        }
      } else {
         throw 'No offline credentials found. Please connect to the network to log in.';
      }

      final user = User(
        id: row[LocalDatabaseHelper.colUserId] as String,
        username: row[LocalDatabaseHelper.colUserUsername] as String,
        email: row[LocalDatabaseHelper.colUserEmail] as String,
        siteCode: row[LocalDatabaseHelper.colUserSiteCode] as String?,
        permissions: permissions
            .map((p) => (p as String).toLowerCase())
            .toList(),
      );

      // Persist session metadata in SecureStorageService for offline continuity
      await _storageService.saveUsername(user.username);
      if (user.siteCode != null) {
        await _storageService.saveSiteCode(user.siteCode!);
      }
      await _storageService.saveToken('OFFLINE_SESSION_${user.username}');

      return user;
    }

    throw 'Cannot reach server and no valid offline credentials found.';
  }

  @override
  Future<void> register(String email, String username, String password) async {
    try {
      await _dio.post(
        'Auth/register',
        data: {'email': email, 'username': username, 'password': password},
      );
    } on DioException catch (e) {
      throw _handleDioError(e, 'Registration');
    } catch (e) {
      throw 'Unexpected error: $e';
    }
  }

  @override
  Future<void> forgotPassword(String email) async {
    try {
      await _dio.post('Auth/forgot-password', data: {'email': email});
    } on DioException catch (e) {
      throw _handleDioError(e, 'Password Reset');
    } catch (e) {
      throw 'Unexpected error: $e';
    }
  }

  @override
  Future<void> logout() async {
    await _storageService.deleteAll();
  }

  bool _isRefreshing = false;

  @override
  Future<bool> refreshToken() async {
    if (_isRefreshing) return false;
    _isRefreshing = true;
    try {
      final response = await _dio.post(
        'Auth/refresh',
        options: Options(
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
      );
      final data = response.data;
      if (data != null && data['token'] != null) {
        await _storageService.saveToken(data['token']);
        
        final username = await _storageService.getUsername();
        if (username != null) {
          final db = await LocalDatabaseHelper.instance.database;
          await db.update(
            LocalDatabaseHelper.tableCachedUsers,
            {LocalDatabaseHelper.colLastSyncTime: DateTime.now().toIso8601String()},
            where: '${LocalDatabaseHelper.colUserUsername} = ?',
            whereArgs: [username],
          );
        }
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('AuthRepository: Token refresh failed ($e). Device may be offline.');
      return false;
    } finally {
      _isRefreshing = false;
    }
  }

  @override
  Future<bool> isOfflineSessionValid() async {
    final username = await _storageService.getUsername();
    if (username == null) return false;

    final db = await LocalDatabaseHelper.instance.database;
    final maps = await db.query(
      LocalDatabaseHelper.tableCachedUsers,
      columns: [LocalDatabaseHelper.colLastSyncTime],
      where: '${LocalDatabaseHelper.colUserUsername} = ?',
      whereArgs: [username],
    );

    if (maps.isNotEmpty) {
      final lastSyncTimeStr = maps.first[LocalDatabaseHelper.colLastSyncTime] as String?;
      if (lastSyncTimeStr != null) {
        final lastSyncTime = DateTime.parse(lastSyncTimeStr);
        // Offline session is valid as long as credentials were synced within the offline window.
        if (DateTime.now().difference(lastSyncTime) <= AuthConfig.offlineLoginWindow) {
          return true;
        }
      }
    }
    return false;
  }

  String _handleDioError(DioException e, String operation) {
    if (e.response != null) {
      final data = e.response?.data;
      if (data is Map && data.containsKey('message')) {
        return data['message'];
      }
      return '$operation failed: Server returned ${e.response?.statusCode}';
    }
    final detail = (e.message != null && e.message!.isNotEmpty)
        ? e.message!
        : (e.error?.toString() ?? e.type.name);
    return '$operation failed: $detail';
  }
}
