import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:enterprise_auth_mobile/core/app_theme.dart';
import 'package:enterprise_auth_mobile/core/config/api_config.dart';
import 'package:enterprise_auth_mobile/core/secure_storage_service.dart';
import 'package:enterprise_auth_mobile/core/theme_cubit.dart';
import 'package:enterprise_auth_mobile/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:enterprise_auth_mobile/features/auth/presentation/bloc/auth_event.dart';
import 'package:enterprise_auth_mobile/features/auth/presentation/bloc/auth_state.dart';
import 'package:enterprise_auth_mobile/features/auth/data/repositories/auth_repository.dart';
import 'package:enterprise_auth_mobile/features/auth/domain/usecases/login_use_case.dart';
import 'package:enterprise_auth_mobile/features/auth/domain/usecases/register_use_case.dart';
import 'package:enterprise_auth_mobile/features/auth/domain/usecases/forgot_password_use_case.dart';
import 'package:enterprise_auth_mobile/features/auth/presentation/pages/login_screen.dart';
import 'package:enterprise_auth_mobile/features/auth/presentation/pages/home_screen.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/repositories/delivery_repository.dart'
    as enterprise_auth_mobile_repo;
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/order_bloc.dart'
    as enterprise_auth_mobile_bloc;
import 'package:enterprise_auth_mobile/features/logistics/data/repositories/local_repository.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/sync/sync_manager.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/get_production_tracking_use_case.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/get_sites_use_case.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/get_customers_use_case.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/get_sales_reps_use_case.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/synchronize_logistics_use_case.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/set_preparation_status_use_case.dart';
import 'package:enterprise_auth_mobile/core/network_service.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sync_bloc.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sync_state.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/repositories/sales_invoice_product_repository.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/repositories/sales_invoice_sync_repository.dart';
import 'package:enterprise_auth_mobile/features/logistics/domain/usecases/synchronize_sales_invoice_use_case.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_sync_bloc.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_sync_state.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_cart_cubit.dart';
import 'package:enterprise_auth_mobile/features/manufacturing/bloc/manufacturing_bloc.dart';
import 'package:enterprise_auth_mobile/features/manufacturing/bloc/manufacturing_state.dart';
import 'package:enterprise_auth_mobile/core/utils/audio/audio_service.dart';
import 'package:enterprise_auth_mobile/core/services/printer_service.dart';
import 'package:enterprise_auth_mobile/core/services/device_info_service.dart';
import 'package:enterprise_auth_mobile/core/utils/barcode_scanner/hardware_scanner_service.dart';
import 'package:enterprise_auth_mobile/core/widgets/inactivity_watcher.dart';
import 'package:enterprise_auth_mobile/core/navigation/app_router.dart';
import 'package:enterprise_auth_mobile/features/logistics/data/repositories/sales_repository.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/bloc/sales_invoice_bloc.dart';

import 'package:enterprise_auth_mobile/features/logistics/presentation/widgets/sync_overlay.dart';
import 'package:enterprise_auth_mobile/features/logistics/presentation/widgets/sales_invoice_sync_overlay.dart';

/// Debug-only HTTP override so local PC HTTPS dev certificates (ASP.NET Core dev-certs)
/// are trusted across both `Dio` and `package:http` clients during local development.
/// Never installed in release builds, where full CA TLS verification is enforced.
class _DevHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback =
        (X509Certificate cert, String host, int port) =>
            ApiConfig.isAllowedDevHost(host);
    return client;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Allow local PC self-signed HTTPS certificate in debug mode, or in profile mode
  // when explicitly opted in via --dart-define=ALLOW_DEV_CERTS=true.
  // Never enabled in release builds.
  if (ApiConfig.shouldAllowDevCerts) {
    HttpOverrides.global = _DevHttpOverrides();
  }

  // Silence debugPrint overhead in production release builds
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // Cap Flutter's image cache for 3 GB RAM tablets (default is 100 MB / 1000 images)
  PaintingBinding.instance.imageCache.maximumSize = 50;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 25 << 20;

  // Initialize core services concurrently to shorten cold start
  // Note: AudioService initializes lazily on first scan sound to save boot RAM.
  await Future.wait([
    PrinterService.instance.init(),
    DeviceInfoService.instance.init(),
    HardwareScannerService().init(), // Warm up Zebra and Sunmi scanners globally
  ]);
  
  runApp(const MyApp());
}

// Global GoRouter instance (handled in state)
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _SyncBlockingBackButtonDispatcher extends RootBackButtonDispatcher {
  @override
  Future<bool> didPopRoute() {
    if (HardwareScannerService().isLocked) {
      return Future.value(true);
    }
    return super.didPopRoute();
  }
}

class _MyAppState extends State<MyApp> {
  AppRouter? _appRouter;
  final RootBackButtonDispatcher _backButtonDispatcher = _SyncBlockingBackButtonDispatcher();

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider(create: (_) => SecureStorageService()),
        RepositoryProvider(
          create: (context) => NetworkService(
            storageService: context.read<SecureStorageService>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => AuthRepository(
            networkService: context.read<NetworkService>(),
            storageService: context.read<SecureStorageService>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => enterprise_auth_mobile_repo.DeliveryRepository(
            networkService: context.read<NetworkService>(),
            storageService: context.read<SecureStorageService>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => SalesInvoiceProductRepository(
            context.read<NetworkService>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => SalesInvoiceSyncRepository(
            networkService: context.read<NetworkService>(),
            productRepository: context.read<SalesInvoiceProductRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => SalesRepository(
            context.read<NetworkService>(),
          ),
        ),
        RepositoryProvider(create: (_) => LocalRepository()),
        RepositoryProvider(
          create: (context) => SyncManager(
            localRepository: context.read<LocalRepository>(),
            deliveryRepository: context
                .read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ), // Periodic sync disabled — all syncing goes through Sync/push exclusively
        ),
        RepositoryProvider(
          create: (context) => GetProductionTrackingUseCase(
            context.read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => GetSitesUseCase(
            context.read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => GetCustomersUseCase(
            context.read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => GetSalesRepsUseCase(
            context.read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => SynchronizeLogisticsUseCase(
            context.read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => SetPreparationStatusUseCase(
            context.read<enterprise_auth_mobile_repo.DeliveryRepository>(),
          ),
        ),
        RepositoryProvider(
          create: (context) => SynchronizeSalesInvoiceUseCase(
            context.read<SalesInvoiceSyncRepository>(),
          ),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (context) {
              final authRepo = context.read<AuthRepository>();
              final authBloc = AuthBloc(
                loginUseCase: LoginUseCase(authRepo),
                registerUseCase: RegisterUseCase(authRepo),
                forgotPasswordUseCase: ForgotPasswordUseCase(authRepo),
                storageService: context.read<SecureStorageService>(),
                authRepository: authRepo,
              )..add(AppStarted());

              context.read<NetworkService>().onUnauthorized = () async {
                final isOfflineValid = await authRepo.isOfflineSessionValid();
                if (!isOfflineValid) {
                  debugPrint('Main: Server 401 and offline session invalid. Logging out.');
                  authBloc.add(LogoutRequested());
                } else {
                  debugPrint('Main: Server 401 intercepted, but offline session is valid. Suppressing logout.');
                }
              };

              _appRouter = AppRouter(authBloc);

              return authBloc;
            },
            lazy: false,
          ),
          BlocProvider(
            create: (context) => enterprise_auth_mobile_bloc.OrderBloc(
              getProductionTrackingUseCase: context.read<GetProductionTrackingUseCase>(),
              getSitesUseCase: context.read<GetSitesUseCase>(),
              getCustomersUseCase: context.read<GetCustomersUseCase>(),
              getSalesRepsUseCase: context.read<GetSalesRepsUseCase>(),
            ),
          ),
          BlocProvider(
            create: (context) => ManufacturingBloc(
              getProductionTracking: context
                  .read<GetProductionTrackingUseCase>(),
              synchronizeLogistics: context.read<SynchronizeLogisticsUseCase>(),
              setPreparationStatus: context.read<SetPreparationStatusUseCase>(),
              storageService: context.read<SecureStorageService>(),
            ),
          ),
          BlocProvider(
            create: (context) => SyncBloc(
              synchronizeLogisticsUseCase:
                  context.read<SynchronizeLogisticsUseCase>(),
            ),
          ),
          BlocProvider(
            create: (context) => SalesInvoiceSyncBloc(
              synchronizeSalesInvoiceUseCase: context.read<SynchronizeSalesInvoiceUseCase>(),
              repository: context.read<SalesInvoiceSyncRepository>(),
            ),
          ),
          BlocProvider(create: (_) => SalesInvoiceCartCubit()),
          BlocProvider(
            create: (context) => SalesInvoiceBloc(
              repository: context.read<SalesRepository>(),
            ),
          ),
          BlocProvider(create: (_) => ThemeCubit()),
        ],
        child: BlocBuilder<ThemeCubit, ThemeMode>(
          builder: (context, themeMode) {
            return InactivityWatcher(
              child: _appRouter == null 
                  ? const SizedBox.shrink() 
                  : MaterialApp.router(
                      routeInformationParser: _appRouter!.router.routeInformationParser,
                      routerDelegate: _appRouter!.router.routerDelegate,
                      routeInformationProvider: _appRouter!.router.routeInformationProvider,
                      backButtonDispatcher: _backButtonDispatcher,
                      title: 'Enterprise Auth',
                      theme: AppTheme.lightTheme,
                      darkTheme: AppTheme.darkTheme,
                      themeMode: themeMode,
                      debugShowCheckedModeBanner: false,
                      builder: (context, child) {
                        final mediaQueryData = MediaQuery.of(context);
                        // Apply global scaling for smaller screens
                        final isSmallScreen = mediaQueryData.size.width < 400;
                        return MediaQuery(
                          data: mediaQueryData.copyWith(
                            textScaler: isSmallScreen
                                ? const TextScaler.linear(0.85)
                                : TextScaler.noScaling,
                          ),
                          child: Builder(
                            builder: (context) {
                              final bool isSyncLocked = context.select<SyncBloc, bool>(
                                (b) => b.state is SyncInProgress,
                              );
                              final bool isMfgLocked = context.select<ManufacturingBloc, bool>(
                                (b) {
                                  final s = b.state;
                                  return s is ManufacturingSyncProgress &&
                                      (s.phase == SyncPhase.pushing ||
                                          s.phase == SyncPhase.pulling);
                                },
                              );
                              final bool isSalesSyncLocked = context.select<SalesInvoiceSyncBloc, bool>(
                                (b) =>
                                    b.state is SalesInvoiceSyncInProgress ||
                                    b.state is SalesInvoiceCustomerSyncInProgress,
                              );
                              final bool isAnySyncLocked =
                                  isSyncLocked || isMfgLocked || isSalesSyncLocked;

                              HardwareScannerService().isLocked = isAnySyncLocked;

                              return Stack(
                                children: [
                                  AbsorbPointer(
                                    absorbing: isAnySyncLocked,
                                    child: child!,
                                  ),
                                  const SyncOverlay(),
                                  const SalesInvoiceSyncOverlay(),
                                ],
                              );
                            },
                          ),
                        );
                      },
                    ),
            );
          },
        ),
      ),
    );
  }
}
