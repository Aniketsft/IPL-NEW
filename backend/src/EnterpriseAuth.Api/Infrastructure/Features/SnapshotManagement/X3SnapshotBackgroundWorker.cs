using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using EnterpriseAuth.Api.Core.Application.Interfaces;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace EnterpriseAuth.Api.Infrastructure.Features.SnapshotManagement
{
    public class X3SnapshotBackgroundWorker : BackgroundService
    {
        private readonly IServiceScopeFactory _scopeFactory;
        private readonly ILogger<X3SnapshotBackgroundWorker> _logger;
        private readonly TimeSpan _cycleInterval = TimeSpan.FromMinutes(2);

        public X3SnapshotBackgroundWorker(
            IServiceScopeFactory scopeFactory,
            ILogger<X3SnapshotBackgroundWorker> logger)
        {
            _scopeFactory = scopeFactory;
            _logger = logger;
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            _logger.LogInformation("X3SnapshotBackgroundWorker initialized with 2-minute cycle.");

            // 1. Initial pre-warm run on startup
            try
            {
                await SweepAndRefreshSnapshotsAsync(stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Initial snapshot pre-warm experienced a non-fatal error.");
            }

            // 2. Periodic 2-minute timer loop
            using var timer = new PeriodicTimer(_cycleInterval);
            try
            {
                while (!stoppingToken.IsCancellationRequested && await timer.WaitForNextTickAsync(stoppingToken))
                {
                    try
                    {
                        await SweepAndRefreshSnapshotsAsync(stoppingToken);
                    }
                    catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                    {
                        break;
                    }
                    catch (Exception ex)
                    {
                        _logger.LogError(ex, "Error occurred during 2-minute X3 snapshot background sweep.");
                    }
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                // Graceful host shutdown
            }
        }

        private async Task SweepAndRefreshSnapshotsAsync(CancellationToken stoppingToken)
        {
            using var scope = _scopeFactory.CreateScope();
            var repo = scope.ServiceProvider.GetRequiredService<ISalesInvoiceRepository>();
            var snapshotService = scope.ServiceProvider.GetRequiredService<ISnapshotService>();
            var schemaProvider = scope.ServiceProvider.GetService<IX3SchemaProvider>();
            var sitesRepo = scope.ServiceProvider.GetService<ISitesRepository>();

            var schemaName = schemaProvider?.GetSchemaName() ?? "INLDRYRUN";
            var stockSnapshotName = SnapshotNames.StockDetails(schemaName);

            // Discover active financial sites (Customers / OpenInvoices / X3History) and shipping sites (StockDetails)
            var financialSites = new System.Collections.Generic.HashSet<string>(StringComparer.OrdinalIgnoreCase) { "POD", "CGD", "DPD", "FFD" };
            var shippingSites = new System.Collections.Generic.HashSet<string>(StringComparer.OrdinalIgnoreCase) { "POD", "SCG", "SDA", "SFF" };

            try
            {
                var facilities = await repo.GetFacilitiesAsync();
                if (facilities != null && facilities.Any())
                {
                    financialSites.Clear();
                    shippingSites.Clear();
                    foreach (var f in facilities)
                    {
                        if (!string.IsNullOrWhiteSpace(f.FinancialSiteCode))
                            financialSites.Add(f.FinancialSiteCode.Trim().ToUpperInvariant());
                        if (!string.IsNullOrWhiteSpace(f.SalesSiteCode))
                            shippingSites.Add(f.SalesSiteCode.Trim().ToUpperInvariant());
                    }
                }
            }
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Unable to query facilities for snapshot discovery; falling back to SitesRepository/defaults.");
                if (sitesRepo != null)
                {
                    try
                    {
                        var dbSites = await sitesRepo.GetSitesAsync();
                        if (dbSites != null && dbSites.Any())
                        {
                            foreach (var s in dbSites.Where(x => !string.IsNullOrWhiteSpace(x.SiteCode)))
                            {
                                var code = s.SiteCode.Trim().ToUpperInvariant();
                                financialSites.Add(code);
                                shippingSites.Add(code);
                            }
                        }
                    }
                    catch { }
                }
            }

            // 1. Global PriceLists snapshot (matches SalesInvoiceController.GetPriceLists)
            if (!stoppingToken.IsCancellationRequested)
            {
                try
                {
                    await snapshotService.GetOrUpdateSnapshotAsync(
                        "GLOBAL",
                        SnapshotNames.PriceLists,
                        () => repo.GetPriceListsWatermarkAsync(),
                        () => repo.GetPriceListsAsync(),
                        probeTtl: TimeSpan.Zero
                    );
                }
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Background sweep for global PriceLists failed");
                }
            }

            // 2. Per-financial-site snapshots (Customers, OpenInvoices, X3History)
            foreach (var finSite in financialSites)
            {
                if (stoppingToken.IsCancellationRequested) break;

                try
                {
                    await snapshotService.GetOrUpdateSnapshotAsync(
                        finSite,
                        SnapshotNames.Customers,
                        () => repo.GetCustomersWatermarkAsync(),
                        () => repo.GetCustomersAsync(finSite, bypassCache: true),
                        probeTtl: TimeSpan.Zero
                    );
                }
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Background sweep for Customers at site {Site} failed", finSite);
                }

                try
                {
                    await snapshotService.GetOrUpdateSnapshotAsync(
                        finSite,
                        SnapshotNames.OpenInvoices,
                        () => repo.GetOpenInvoicesWatermarkAsync(finSite, 0),
                        () => repo.GetOpenInvoicesAsync(finSite, null, 0),
                        probeTtl: TimeSpan.Zero
                    );
                }
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Background sweep for OpenInvoices at site {Site} failed", finSite);
                }

                try
                {
                    await snapshotService.GetOrUpdateSnapshotAsync(
                        finSite,
                        SnapshotNames.X3History,
                        () => repo.GetX3HistoryWatermarkAsync(finSite, 6),
                        () => repo.GetX3HistoryAsync(finSite, null, 6),
                        probeTtl: TimeSpan.Zero
                    );
                }
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Background sweep for X3History at site {Site} failed", finSite);
                }

                try { await Task.Delay(500, stoppingToken); }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            }

            // 3. Per-shipping-site StockDetails snapshots (matches SalesInvoiceController.GetItemStockDetails)
            foreach (var shipSite in shippingSites)
            {
                if (stoppingToken.IsCancellationRequested) break;

                try
                {
                    await snapshotService.GetOrUpdateSnapshotAsync(
                        shipSite,
                        stockSnapshotName,
                        () => repo.GetStockWatermarkAsync(shipSite),
                        () => repo.GetItemStockDetailsAsync(shipSite),
                        probeTtl: TimeSpan.Zero
                    );
                }
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Background sweep for {Snapshot} at site {Site} failed", stockSnapshotName, shipSite);
                }

                try { await Task.Delay(500, stoppingToken); }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            }
        }
    }
}
