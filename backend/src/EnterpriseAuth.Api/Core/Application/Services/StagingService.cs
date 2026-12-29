using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.EntityFrameworkCore;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Core.Application.Interfaces;
using EnterpriseAuth.Api.Infrastructure.Persistence;
using EnterpriseAuth.Api.Core.Application.DTOs;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Options;
using EnterpriseAuth.Api.Core.Application.Common;
using Dapper;
using Microsoft.Data.SqlClient;

namespace EnterpriseAuth.Api.Core.Application.Services
{
    public class StagingService : IStagingService
    {
        private readonly ScanProductionDbContext _context;
        private readonly string _x3ConnectionString;
        private readonly SyncSettings _syncSettings;
        private readonly IX3SchemaProvider _schemaProvider;

        public StagingService(
            ScanProductionDbContext context, 
            IConfiguration configuration, 
            IOptions<SyncSettings> syncSettings,
            IX3SchemaProvider schemaProvider)
        {
            _context = context;
            _x3ConnectionString = configuration.GetConnectionString("Innodis") 
                                  ?? throw new ArgumentException("Innodis connection string missing");
            _syncSettings = syncSettings.Value;
            _schemaProvider = schemaProvider;
        }

        public async Task<bool> PopulateStagingAsync(string soNumber)
        {
            // Internal orders are NOT eligible for X3 staging export
            if (soNumber.StartsWith("CUTS-") || soNumber.StartsWith("BLK-"))
            {
                Console.WriteLine($"[Staging] Skipping {soNumber}: internal order, not eligible for X3 export.");
                return false;
            }

            // 1. Avoid duplicates: use ZSDHNUM_0 (STG-{soNumber}) — stable internal key
            //    We cannot use ZSOHNUM_0 for dedup because it now stores the IPL SO number (not soNumber)
            var exists = await _context.StagingRecords.AnyAsync(s => s.ZSDHNUM_0 == $"STG-{soNumber}");
            if (exists) return false;

            // 2. Fetch the metadata from X3 using the comprehensive query
            var metadata = await GetX3MetadataAsync(soNumber);
            
            // SECURITY CHECK: Skip if not found in ZCONSORDERS
            if (metadata == null)
            {
                Console.WriteLine($"[Staging] Skipping {soNumber}: Not found in ZCONSORDERS master table.");
                return false;
            }

            // 3. Fetch local data: SalesOrder, SalesOrderLines, ProductionLineStates, and Locations
            var order = await _context.SalesOrders
                .Include(o => o.Lines)
                .FirstOrDefaultAsync(o => o.SourceOrderId == soNumber);

            if (order == null) return false;

            var lineIds = order.Lines.Select(l => l.Id).ToList();
            var lineStates = await _context.ProductionLineStates
                .Where(s => lineIds.Contains(s.SalesOrderLineId))
                .ToListAsync();

            var scans = await _context.ProductionScanTransactions
                .Where(t => lineIds.Contains(t.SalesOrderLineId) && !t.IsDeleted)
                .Select(t => new { t.SalesOrderLineId, t.Location, t.CreatedAt, t.LotNumber, t.ScanAmountKg })
                .ToListAsync();

            var scanLocations = scans
                .GroupBy(t => t.SalesOrderLineId)
                .ToDictionary(
                    g => g.Key, 
                    g => g.OrderByDescending(x => x.CreatedAt).Select(x => x.Location).FirstOrDefault()
                );

            var lotGroups = scans.GroupBy(t => new { t.SalesOrderLineId, LotNumber = t.LotNumber ?? "" });

            // 4. Batch-fetch VAT levels for all item codes in the order (from X3 ITMMASTER)
            var itemCodes = order.Lines.Select(l => l.ItemCode).Where(c => c != null).Distinct().ToList();
            var itemMetadata = await GetItemMetadataAsync(itemCodes);
            Console.WriteLine($"[Staging] Fetched item metadata for {itemMetadata.Count}/{itemCodes.Count} items in SO {soNumber}.");

            // 5. Map to Staging Entity
            var stagingRecords = new List<Staging>();

            // Resolve the IPL X3 Sales Order number (must be an IPL sales order to match ZSALFCY_0 = "IPL"):
            //   soNumber        = mobile/original number (e.g. "PODSO261200002" or "IPLSO251001075")
            //   metadata.SO_NO  = ZCONSORDERS.SOHNUM_0 (the IPL SO — what X3 expects in the L record)
            string x3SoNumber = metadata.SO_NO?.Trim() ?? string.Empty;
            string resolvedSalFcy = metadata.SO_SALFCY?.Trim().ToUpperInvariant() ?? string.Empty;

            if (string.IsNullOrEmpty(x3SoNumber))
            {
                Console.WriteLine($"[Staging] Skipping {soNumber}: ZCONSORDERS.SOHNUM_0 (IPL SO) is empty.");
                return false;
            }

            if (!string.IsNullOrEmpty(resolvedSalFcy) && resolvedSalFcy != "IPL")
            {
                Console.WriteLine($"[Staging] Skipping {soNumber}: Resolved X3 SO {x3SoNumber} belongs to sales site '{resolvedSalFcy}', expected 'IPL' for ZSALFCY_0='IPL'.");
                return false;
            }

            Console.WriteLine($"[Staging] SO resolved: mobile={soNumber} → X3 SOHNUM_0={x3SoNumber} (SALFCY={resolvedSalFcy})");

            // Mapping ZLOCFCY_0 logic: Stores LANNUM_0 without truncation
            string lorryCode = string.Empty; // Default empty — X3 will use its own default
            string? targetLorry = order.TargetLorry; // Now stores LANNUM_0
            if (!string.IsNullOrEmpty(targetLorry))
            {
                lorryCode = targetLorry;
            }
            else if (!string.IsNullOrEmpty(metadata.SO_LORRY))
            {
                lorryCode = metadata.SO_LORRY; // Fallback: LANNUM_0 from SORDER.DRN_0
            }
            else if (!string.IsNullOrEmpty(metadata.ORI_SO_LORRY))
            {
                lorryCode = metadata.ORI_SO_LORRY; // Fallback: LANNUM_0 from original SO
            }

            string? lorryShortCode = null;
            if (!string.IsNullOrEmpty(lorryCode) && int.TryParse(lorryCode, out int lorryNum))
            {
                try
                {
                    using var connection = new SqlConnection(_x3ConnectionString);
                    string sql = $"SELECT TOP 1 LEFT(LANMES_0, 2) FROM {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.APLSTD WHERE LANCHP_0 = 409 AND LANNUM_0 = @lorryNum AND LAN_0 = 'BRI'";
                    lorryShortCode = await connection.QueryFirstOrDefaultAsync<string>(sql, new { lorryNum });
                }
                catch (Exception ex)
                {
                    Console.WriteLine($"[Staging] Error fetching Lorry short code for {lorryCode}: {ex.Message}");
                }
            }

            // A. Create Header Record (H) — ZVACITM_0 is null for the header row
            stagingRecords.Add(new Staging
            {
                ZREC_0 = "H",
                ZSDHTYP_0 = "SDH",
                ZSALFCY_0 = "IPL",
                ZSTOFCY_0 = "IPL",
                ZSDHNUM_0 = $"STG-{soNumber}", // Internal grouping ID
                ZBPCORD_0 = metadata.ZBPCORD_0,
                ZSUR_0 = "MUR",
                ZSHIDAT_0 = order.DeliveryDate,
                ZDLVDAT_0 = order.DeliveryDate,
                ZCFMFLG_0 = 2,
                ZLOCFCY_0 = lorryCode,
                ZLORSHORT_0 = lorryShortCode,
                ZLOC_0 = scanLocations.Values.FirstOrDefault(),
                ZSOHNUM_0 = x3SoNumber,  // Original IPL SO (ORIGINALSO_0) — used in SOAP payload
                ZSOPLIN_0 = 0,
                ZITMREF_0 = null,
                ZITMDES_0 = null,
                ZSAU_0 = null,
                ZQTY_0 = 0,
                ZVACITM_0 = null,  // Not applicable for header
                LotNumber = null,
                CreatedAt = DateTime.UtcNow
            });

            // B. Create Line Records (L) — map ZVACITM_0 from the VAT lookup
            foreach (var line in order.Lines)
            {
                var state = lineStates.FirstOrDefault(s => s.SalesOrderLineId == line.Id);
                if (state == null || state.TotalManufacturedQty <= 0) continue;

                var lineLotGroups = lotGroups.Where(g => g.Key.SalesOrderLineId == line.Id).ToList();

                // Resolve VAT level: use lookup result, fallback to "STD" if not found
                var vatLevel = (line.ItemCode != null && itemMetadata.ContainsKey(line.ItemCode))
                    ? itemMetadata[line.ItemCode].VatLevel
                    : "STD";

                if (lineLotGroups.Any())
                {
                    // Calculate total scan sum to find if we need to adjust
                    var totalScanQty = lineLotGroups.Sum(g => g.Sum(s => s.ScanAmountKg));
                    
                    foreach (var group in lineLotGroups)
                    {
                        var lotQty = group.Sum(s => s.ScanAmountKg);
                        
                        // If there is a discrepancy between state.TotalManufacturedQty and total scans (due to manual adjustments)
                        // we scale the lot quantity proportionally.
                        if (totalScanQty > 0 && totalScanQty != state.TotalManufacturedQty)
                        {
                            lotQty = (lotQty / totalScanQty) * state.TotalManufacturedQty;
                        }

                        if (lotQty <= 0) continue;

                        Console.WriteLine($"[Staging] Line {line.LineNumber}: Item={line.ItemCode}, VAT={vatLevel}, Qty={lotQty:F3}, Lot={group.Key.LotNumber}");

                        stagingRecords.Add(new Staging
                        {
                            ZREC_0 = "L",
                            ZSDHTYP_0 = "SDH",
                            ZSALFCY_0 = "IPL",
                            ZSTOFCY_0 = "IPL",
                            ZSDHNUM_0 = $"STG-{soNumber}",
                            ZBPCORD_0 = metadata.ZBPCORD_0,
                            ZSUR_0 = "MUR",
                            ZSHIDAT_0 = order.DeliveryDate,
                            ZDLVDAT_0 = order.DeliveryDate,
                            ZCFMFLG_0 = 2,
                            ZLOCFCY_0 = lorryCode,
                            ZLORSHORT_0 = lorryShortCode,
                            ZLOC_0 = scanLocations.ContainsKey(line.Id) ? scanLocations[line.Id] : null,
                            ZSOHNUM_0 = x3SoNumber,
                            ZSOPLIN_0 = line.LineNumber,
                            ZITMREF_0 = line.ItemCode,
                            ZITMDES_0 = line.Description,
                            ZSAU_0 = line.Unit,
                            ZQTY_0 = lotQty,
                            ZVACITM_0 = vatLevel,
                            LotNumber = string.IsNullOrEmpty(group.Key.LotNumber) ? null : group.Key.LotNumber,
                            CreatedAt = DateTime.UtcNow
                        });
                    }
                }
                else
                {
                    // Fallback if no specific lot scans but there is manufactured quantity
                    Console.WriteLine($"[Staging] Line {line.LineNumber}: Item={line.ItemCode}, VAT={vatLevel}, Qty={state.TotalManufacturedQty:F3} (No Lot Info)");

                    stagingRecords.Add(new Staging
                    {
                        ZREC_0 = "L",
                        ZSDHTYP_0 = "SDH",
                        ZSALFCY_0 = "IPL",
                        ZSTOFCY_0 = "IPL",
                        ZSDHNUM_0 = $"STG-{soNumber}",
                        ZBPCORD_0 = metadata.ZBPCORD_0,
                        ZSUR_0 = "MUR",
                        ZSHIDAT_0 = order.DeliveryDate,
                        ZDLVDAT_0 = order.DeliveryDate,
                        ZCFMFLG_0 = 2,
                        ZLOCFCY_0 = lorryCode,
                        ZLORSHORT_0 = lorryShortCode,
                        ZLOC_0 = scanLocations.ContainsKey(line.Id) ? scanLocations[line.Id] : null,
                        ZSOHNUM_0 = x3SoNumber,  // Original IPL SO (ORIGINALSO_0) — used in SOAP L;{ZSOHNUM_0};...
                        ZSOPLIN_0 = line.LineNumber,
                        ZITMREF_0 = line.ItemCode,
                        ZITMDES_0 = line.Description,
                        ZSAU_0 = line.Unit,
                        ZQTY_0 = state.TotalManufacturedQty,
                        ZVACITM_0 = itemMetadata.ContainsKey(line.ItemCode) ? itemMetadata[line.ItemCode].VatLevel : "STD",
                        LotNumber = null,
                        CreatedAt = DateTime.UtcNow
                    });
                }
            }

            if (stagingRecords.Any())
            {
                _context.StagingRecords.AddRange(stagingRecords);
                await _context.SaveChangesAsync();
                return true;
            }

            return false;
        }

        public async Task<List<StagingReportDto>> GetStagingReportByDateAsync(DateTime deliveryDate)
        {
            // We want all "L" (line) records from Staging that match the given delivery date
            var stagingQuery = _context.StagingRecords
                .Where(s => s.ZDLVDAT_0 == deliveryDate.Date && s.ZREC_0 == "L");

            // We need to pull the Salesman from SalesOrders,
            // OrderedQty from SalesOrderLines, ProducedQty from ProductionLineStates
            // ExpiryDate from StagingEod

            var result = await (from s in stagingQuery
                                join o in _context.SalesOrders on s.ZSOHNUM_0 equals o.SourceOrderId into orders
                                from o in orders.DefaultIfEmpty()
                                
                                join ol in _context.SalesOrderLines on new { SoId = (o != null ? o.Id : Guid.Empty), ItemCode = s.ZITMREF_0 } equals new { SoId = ol.SalesOrderId, ItemCode = ol.ItemCode } into lines
                                from ol in lines.DefaultIfEmpty()

                                join pls in _context.ProductionLineStates on (ol != null ? ol.Id : Guid.Empty) equals pls.SalesOrderLineId into states
                                from pls in states.DefaultIfEmpty()
                                
                                join eod in _context.StagingEodRecords on new { So = s.ZSOHNUM_0, Item = s.ZITMREF_0, Lot = s.LotNumber } equals new { So = eod.WorkOrderNumber, Item = eod.ProductCode, Lot = eod.LotNumber } into eods
                                from eod in eods.DefaultIfEmpty()

                                select new StagingReportDto
                                {
                                    SONumber = s.ZSOHNUM_0,
                                    Salesman = o != null ? o.Salesman : null,
                                    LorryNumber = s.ZLOCFCY_0,
                                    LorryShortCode = s.ZLORSHORT_0,
                                    CustomerCode = s.ZBPCORD_0,
                                    CustomerName = o != null ? o.CustomerName : null,
                                    ItemCode = s.ZITMREF_0,
                                    Description = s.ZITMDES_0,
                                    LotNumber = s.LotNumber,
                                    Location = s.ZLOC_0,
                                    DeliveredQty = s.ZQTY_0,
                                    OrderedQty = ol != null ? (decimal)ol.OrderedQuantity : 0,
                                    ProducedQty = pls != null ? pls.TotalManufacturedQty : 0,
                                    DeliveryDate = s.ZDLVDAT_0,
                                    ExpiryDate = eod != null ? eod.ExpiryDate : (s.CreatedAt.AddDays(5)) // Will be updated below
                                }).ToListAsync();

            // Fetch dynamic shelf life from X3
            var itemCodes = result.Select(r => r.ItemCode).Distinct().ToList();
            var itemMetadata = await GetItemMetadataAsync(itemCodes!);

            foreach (var r in result)
            {
                // If there's an EOD record, ExpiryDate is already correct.
                // If not, it was set to CreatedAt + 5. Let's fix it if we have real metadata.
                if (itemMetadata.TryGetValue(r.ItemCode, out var meta))
                {
                    // Check if it's currently using the fallback (we can just re-apply it safely)
                    // Actually, if we just want to avoid the hardcode:
                    var eodRecord = await _context.StagingEodRecords
                        .FirstOrDefaultAsync(e => e.WorkOrderNumber == r.SONumber && e.ProductCode == r.ItemCode && e.LotNumber == r.LotNumber);
                    
                    if (eodRecord == null)
                    {
                         // We need the original CreatedAt. We can get it from the staging record.
                         // But we lost s.CreatedAt in the projection if it wasn't exposed.
                         // Let's just adjust it by the difference between 5 and the real shelf life.
                         r.ExpiryDate = r.ExpiryDate?.AddDays(meta.ShelfLife - 5);
                    }
                }
            }

            return result;
        }

        private async Task<X3MetadataDto?> GetX3MetadataAsync(string soNumber)
        {
            try 
            {
                using var connection = new SqlConnection(_x3ConnectionString);
                string sql = $@"
                    SELECT TOP 1
                        LTRIM(RTRIM(SDH.SOHNUM_0)) AS SO_NO,
                        LTRIM(RTRIM(SOH.SALFCY_0)) AS SO_SALFCY,
                        SOH.BPCORD_0 AS ZBPCORD_0,
                        SDH.SDHNUM_0 AS DELIVERY_NO,
                        CAST(TRP.LANNUM_0 AS NVARCHAR(20)) AS SO_LORRY,
                        CAST(TRP3.LANNUM_0 AS NVARCHAR(20)) AS ORI_SO_LORRY,
                        SDH.ORIGINALSO_0 AS ORI_SO_NO
                    FROM {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.ZCONSORDERS SDH WITH (NOLOCK)
                    LEFT JOIN {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.SORDER SOH WITH (NOLOCK) ON SDH.SOHNUM_0 = SOH.SOHNUM_0
                    LEFT JOIN {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.SDELIVERY SDH2 WITH (NOLOCK) ON SDH.SDHNUM_0 = SDH2.SDHNUM_0
                    LEFT JOIN {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.SORDER SOHORI WITH (NOLOCK) ON SDH.ORIGINALSO_0 = SOHORI.SOHNUM_0
                    LEFT JOIN {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.APLSTD TRP WITH (NOLOCK)
                        ON TRP.LANCHP_0 = 409
                       AND TRP.LANNUM_0 = SOH.DRN_0
                       AND TRP.LAN_0 = 'BRI'
                    LEFT JOIN {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.APLSTD TRP3 WITH (NOLOCK)
                        ON TRP3.LANCHP_0 = 409
                       AND TRP3.LANNUM_0 = SOHORI.DRN_0
                       AND TRP3.LAN_0 = 'BRI'
                    WHERE (SDH.SOHNUM_0 = @SoNumber OR SDH.ORIGINALSO_0 = @SoNumber)
                      AND SDH.SOHNUM_0 IS NOT NULL
                      AND SDH.SOHNUM_0 <> ''
                    ORDER BY
                        CASE WHEN SOH.SALFCY_0 = 'IPL' THEN 0 ELSE 1 END,
                        CASE WHEN SDH.SOHNUM_0 LIKE 'IPL%' THEN 0 ELSE 1 END";

                return await connection.QueryFirstOrDefaultAsync<X3MetadataDto>(sql, new { SoNumber = soNumber });
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[Staging] Error fetching X3 metadata for {soNumber}: {ex.Message}");
                return null;
            }
        }

        private async Task<Dictionary<string, (string VatLevel, int ShelfLife)>> GetItemMetadataAsync(List<string?> itemCodes)
        {
            try
            {
                var validCodes = itemCodes.Where(c => c != null).Select(c => c!).Distinct().ToList();
                if (!validCodes.Any()) return new Dictionary<string, (string, int)>();

                using var connection = new SqlConnection(_x3ConnectionString);
                string sql = $@"
                    SELECT ITMREF_0, ISNULL(VACITM_0, 'STD') AS VACITM_0, ISNULL(SHL_0, 5) AS SHL_0
                    FROM {_syncSettings.X3DatabaseName}.{_schemaProvider.GetSchemaName()}.ITMMASTER
                    WHERE ITMREF_0 IN @ItemCodes";

                var rows = await connection.QueryAsync(sql, new { ItemCodes = validCodes });
                return rows.ToDictionary(
                    row => (string)row.ITMREF_0,
                    row => ((string)row.VACITM_0, (int)row.SHL_0)
                );
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[Staging] Warning: Item metadata lookup failed: {ex.Message}. Defaulting to 'STD' and 5 days.");
                return new Dictionary<string, (string, int)>();
            }
        }

        private class X3MetadataDto
        {
            public string SO_NO { get; set; } = string.Empty;
            public string? SO_SALFCY { get; set; }
            public string? ZBPCORD_0 { get; set; }
            public string? DELIVERY_NO { get; set; }
            public string? SO_LORRY { get; set; }
            public string? ORI_SO_LORRY { get; set; }
            public string? ORI_SO_NO { get; set; }
        }
    }
}
