using System;
using System.Collections.Generic;
using System.Data;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using Dapper;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using EnterpriseAuth.Api.Core.Application.Common;
using EnterpriseAuth.Api.Core.Application.DTOs;
using EnterpriseAuth.Api.Core.Application.Interfaces;

namespace EnterpriseAuth.Api.Infrastructure.Persistence
{
    public class X3SalesOrderQueryProvider : IX3SalesOrderQueryProvider
    {
        private readonly string _connectionString;
        private readonly SyncSettings _syncSettings;
        private readonly IX3SchemaProvider? _schemaProvider;
        private readonly ILogger<X3SalesOrderQueryProvider>? _logger;
        private readonly HashSet<string> _deliveryBasedSites;

        public X3SalesOrderQueryProvider(
            IConfiguration configuration,
            IOptions<SyncSettings> syncSettings,
            IX3SchemaProvider? schemaProvider = null,
            ILogger<X3SalesOrderQueryProvider>? logger = null)
        {
            _connectionString = configuration.GetConnectionString("Innodis")
                                ?? throw new ArgumentNullException("Innodis connection string is missing");
            _syncSettings = syncSettings.Value;
            _schemaProvider = schemaProvider;
            _logger = logger;
            _deliveryBasedSites = BuildDeliveryBasedSiteSet(_syncSettings.DeliveryBasedOrderSites);
        }

        public bool IsDeliveryBasedSite(string? site)
        {
            var normalized = NormalizeSite(site);
            return normalized.Length > 0 && _deliveryBasedSites.Contains(normalized);
        }

        public async Task<IEnumerable<SalesOrderHeaderDto>> FetchOrderHeadersAsync(string site)
        {
            var normalizedSite = NormalizeSite(site);
            if (string.Equals(normalizedSite, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var defaultTask = FetchDefaultOrderHeadersAsync("ALL", excludeDeliveryBasedSites: true);
                var deliveryTask = FetchDeliveryBasedOrderHeadersAsync("ALL");
                await Task.WhenAll(defaultTask, deliveryTask);
                return MergeHeaders(defaultTask.Result, deliveryTask.Result);
            }

            if (IsDeliveryBasedSite(normalizedSite))
            {
                return await FetchDeliveryBasedOrderHeadersAsync(normalizedSite);
            }

            return await FetchDefaultOrderHeadersAsync(normalizedSite, excludeDeliveryBasedSites: false);
        }

        public async Task<IEnumerable<SalesOrderDetailDto>> FetchOrderDetailsAsync(string site)
        {
            var normalizedSite = NormalizeSite(site);
            if (string.Equals(normalizedSite, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var defaultTask = FetchDefaultOrderDetailsAsync("ALL", excludeDeliveryBasedSites: true);
                var deliveryTask = FetchDeliveryBasedOrderDetailsAsync("ALL");
                await Task.WhenAll(defaultTask, deliveryTask);
                return MergeDetails(defaultTask.Result, deliveryTask.Result);
            }

            if (IsDeliveryBasedSite(normalizedSite))
            {
                return await FetchDeliveryBasedOrderDetailsAsync(normalizedSite);
            }

            return await FetchDefaultOrderDetailsAsync(normalizedSite, excludeDeliveryBasedSites: false);
        }

        public static string NormalizeSite(string? site)
            => string.IsNullOrWhiteSpace(site) ? string.Empty : site.Trim().ToUpperInvariant();

        public static List<SalesOrderHeaderDto> MergeHeaders(
            IEnumerable<SalesOrderHeaderDto> defaultHeaders,
            IEnumerable<SalesOrderHeaderDto> deliveryHeaders)
        {
            var merged = new Dictionary<string, SalesOrderHeaderDto>(StringComparer.OrdinalIgnoreCase);

            foreach (var h in defaultHeaders)
            {
                if (!string.IsNullOrWhiteSpace(h.SohNum))
                {
                    merged[h.SohNum.Trim()] = h;
                }
            }

            // Delivery-based headers take precedence for POD/PTT original sales orders
            foreach (var h in deliveryHeaders)
            {
                if (!string.IsNullOrWhiteSpace(h.SohNum))
                {
                    merged[h.SohNum.Trim()] = h;
                }
            }

            return merged.Values
                .OrderByDescending(o => o.OrderDate)
                .ThenBy(o => o.SohNum, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        public static List<SalesOrderDetailDto> MergeDetails(
            IEnumerable<SalesOrderDetailDto> defaultDetails,
            IEnumerable<SalesOrderDetailDto> deliveryDetails)
        {
            var merged = new Dictionary<(string SoNumber, string ItemCode), SalesOrderDetailDto>();

            foreach (var d in defaultDetails)
            {
                if (!string.IsNullOrWhiteSpace(d.SoNumber) && !string.IsNullOrWhiteSpace(d.ItemCode))
                {
                    merged[(d.SoNumber.Trim().ToUpperInvariant(), d.ItemCode.Trim().ToUpperInvariant())] = d;
                }
            }

            foreach (var d in deliveryDetails)
            {
                if (!string.IsNullOrWhiteSpace(d.SoNumber) && !string.IsNullOrWhiteSpace(d.ItemCode))
                {
                    merged[(d.SoNumber.Trim().ToUpperInvariant(), d.ItemCode.Trim().ToUpperInvariant())] = d;
                }
            }

            return merged.Values.ToList();
        }

        private string GetSchema() => _schemaProvider?.GetSchemaName() ?? _syncSettings.X3SchemaName ?? "INLDRYRUN";

        private int GetWindowDays() => _syncSettings.SyncWindowDays > 0 ? _syncSettings.SyncWindowDays : 7;

        private string[] GetDeliverySiteList() => _deliveryBasedSites.Count > 0
            ? _deliveryBasedSites.ToArray()
            : new[] { "POD", "PTT" };

        private static HashSet<string> BuildDeliveryBasedSiteSet(IEnumerable<string>? sites)
        {
            var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (sites != null)
            {
                foreach (var s in sites)
                {
                    var norm = NormalizeSite(s);
                    if (norm.Length > 0 && norm != "ALL")
                    {
                        set.Add(norm);
                    }
                }
            }

            if (set.Count == 0)
            {
                set.Add("POD");
                set.Add("PTT");
            }

            return set;
        }

        private Task<IEnumerable<SalesOrderHeaderDto>> FetchDefaultOrderHeadersAsync(string site, bool excludeDeliveryBasedSites)
        {
            var db = _syncSettings.X3DatabaseName;
            var schema = GetSchema();
            var excludeClause = excludeDeliveryBasedSites
                ? "AND f0.STOFCY_0 NOT IN @DeliverySites"
                : string.Empty;

            var sql = $@"
                WITH CustMap AS (
                    SELECT MapKey, ORISOCUST_0, ORISOCUSTNAM_0, PONO_0,
                           ROW_NUMBER() OVER(PARTITION BY MapKey ORDER BY PONO_0) as rn
                    FROM (
                        SELECT SONO_0 as MapKey, ORISOCUST_0, ORISOCUSTNAM_0, PONO_0 FROM {db}.{schema}.ZBTBORD WITH (NOLOCK)
                        UNION ALL
                        SELECT ORISONO_0 as MapKey, ORISOCUST_0, ORISOCUSTNAM_0, PONO_0 FROM {db}.{schema}.ZBTBORD WITH (NOLOCK) WHERE ORISONO_0 IS NOT NULL AND ORISONO_0 <> ''
                    ) t
                )
                SELECT
                    f0.SOHNUM_0 COLLATE DATABASE_DEFAULT as [SohNum],
                    m.PONO_0 COLLATE DATABASE_DEFAULT as [PoNo],
                    f0.ORDDAT_0 as [OrderDate],
                    f0.SHIDAT_0 as [DeliveryDate],
                    COALESCE(NULLIF(m.ORISOCUST_0, ''), f0.BPCORD_0) COLLATE DATABASE_DEFAULT as [CustomerCode],
                    COALESCE(NULLIF(m.ORISOCUSTNAM_0, ''), c.ZFULLBUSNAM_0) COLLATE DATABASE_DEFAULT as [CustomerName],
                    LTRIM(RTRIM(f0.REP_0)) COLLATE DATABASE_DEFAULT as [Rep0],
                    f0.REP_1 COLLATE DATABASE_DEFAULT as [Rep1],
                    f0.STOFCY_0 COLLATE DATABASE_DEFAULT as [Site],
                    ISNULL(CONCAT(LTRIM(RTRIM(sdh.REPNUM2_0)), ' - ', LTRIM(RTRIM(sdh.REP2_0))), LTRIM(RTRIM(f0.REP_0))) COLLATE DATABASE_DEFAULT as [Salesman],
                    f0.ORDSTA_0 as [Status],
                    'External' as [Source]
                FROM {db}.{schema}.SORDER f0 WITH (NOLOCK)
                LEFT JOIN {db}.{schema}.ZCONSORDERS sdh WITH (NOLOCK) ON f0.SOHNUM_0 = sdh.SOHNUM_0
                LEFT JOIN CustMap m ON f0.SOHNUM_0 = m.MapKey AND m.rn = 1
                JOIN {db}.{schema}.BPCUSTOMER c WITH (NOLOCK) ON f0.BPCORD_0 = c.BPCNUM_0
                WHERE (@Site = 'ALL' OR f0.STOFCY_0 = @Site)
                  {excludeClause}
                  AND f0.SHIDAT_0 >= DATEADD(day, -@WindowDays, CAST(GETDATE() AS DATE))
                ORDER BY f0.ORDDAT_0 DESC";

            return QueryAsync<SalesOrderHeaderDto>(sql, new
            {
                Site = site,
                WindowDays = GetWindowDays(),
                DeliverySites = GetDeliverySiteList()
            });
        }

        private Task<IEnumerable<SalesOrderDetailDto>> FetchDefaultOrderDetailsAsync(string site, bool excludeDeliveryBasedSites)
        {
            var db = _syncSettings.X3DatabaseName;
            var schema = GetSchema();
            var excludeClause = excludeDeliveryBasedSites
                ? "AND f0.STOFCY_0 NOT IN @DeliverySites"
                : string.Empty;

            var sql = $@"
                WITH CustMap AS (
                    SELECT MapKey, ORISOCUST_0, ORISOCUSTNAM_0,
                           ROW_NUMBER() OVER(PARTITION BY MapKey ORDER BY ORISOCUST_0) as rn
                    FROM (
                        SELECT SONO_0 as MapKey, ORISOCUST_0, ORISOCUSTNAM_0 FROM {db}.{schema}.ZBTBORD WITH (NOLOCK)
                        UNION ALL
                        SELECT ORISONO_0 as MapKey, ORISOCUST_0, ORISOCUSTNAM_0 FROM {db}.{schema}.ZBTBORD WITH (NOLOCK) WHERE ORISONO_0 IS NOT NULL AND ORISONO_0 <> ''
                    ) t
                )
                SELECT
                    f0.SOHNUM_0 as SoNumber,
                    f2.ITMREF_0 as ItemCode,
                    f2.ITMDES1_0 as Description,
                    'Variable Weight' as BarcodeType,
                    f1.QTY_0 as Quantity,
                    f1.SOPLIN_0 as Soplin,
                    f1.SOPLIN_0 as LineNum,
                    CASE WHEN ISNULL(p.NETPRI_0, 0) = 0 THEN 1 ELSE 0 END as IsFreeOfCharge,
                    CASE
                        WHEN NULLIF(p.DISCRGREN1_0, '') IS NOT NULL
                          OR NULLIF(p.DISCRGREN2_0, '') IS NOT NULL
                          OR NULLIF(p.DISCRGREN3_0, '') IS NOT NULL
                          OR NULLIF(p.DISCRGREN4_0, '') IS NOT NULL
                          OR NULLIF(p.DISCRGREN5_0, '') IS NOT NULL THEN 1
                        ELSE 0
                    END as HasSpecialDiscount,
                    ISNULL(p.NETPRI_0, 0) as NetPrice,
                    f2.SAU_0 as Unit,
                    f1.STOFCY_0 as Site,
                    COALESCE(NULLIF(m.ORISOCUST_0, ''), f0.BPCORD_0) as CustomerCode,
                    COALESCE(NULLIF(m.ORISOCUSTNAM_0, ''), c.ZFULLBUSNAM_0) as CustomerName
                FROM {db}.{schema}.SORDER f0 WITH (NOLOCK)
                JOIN {db}.{schema}.SORDERQ f1 WITH (NOLOCK) on f0.SOHNUM_0 = f1.SOHNUM_0
                LEFT JOIN {db}.{schema}.SORDERP p WITH (NOLOCK) on f1.SOHNUM_0 = p.SOHNUM_0 AND f1.SOPLIN_0 = p.SOPLIN_0
                JOIN {db}.{schema}.ITMMASTER f2 WITH (NOLOCK) on f1.ITMREF_0 = f2.ITMREF_0
                JOIN {db}.{schema}.BPCUSTOMER c WITH (NOLOCK) ON f0.BPCORD_0 = c.BPCNUM_0
                LEFT JOIN CustMap m ON f0.SOHNUM_0 = m.MapKey AND m.rn = 1
                WHERE (@Site = 'ALL' OR f0.STOFCY_0 = @Site)
                  {excludeClause}
                  AND f0.SHIDAT_0 >= DATEADD(day, -@WindowDays, CAST(GETDATE() AS DATE))";

            return QueryAsync<SalesOrderDetailDto>(sql, new
            {
                Site = site,
                WindowDays = GetWindowDays(),
                DeliverySites = GetDeliverySiteList()
            });
        }

        private string BuildDeliveryBasedTempTables(string db, string schema, bool isAllSites)
        {
            var sitePredicate = isAllSites
                ? "orig_so.STOFCY_0 IN @DeliverySites"
                : "orig_so.STOFCY_0 = @Site";

            return $@"
                IF OBJECT_ID('tempdb..#RecentDeliv') IS NOT NULL DROP TABLE #RecentDeliv;
                IF OBJECT_ID('tempdb..#ZBySdh') IS NOT NULL DROP TABLE #ZBySdh;
                IF OBJECT_ID('tempdb..#ZBySo') IS NOT NULL DROP TABLE #ZBySo;
                IF OBJECT_ID('tempdb..#ShippedRows') IS NOT NULL DROP TABLE #ShippedRows;

                SELECT
                      h.SDHNUM_0
                    , h.SHIDAT_0
                    , d.SOHNUM_0
                    , d.ITMREF_0
                    , d.QTY_0
                    , d.SAU_0
                    , d.SDDLIN_0
                INTO #RecentDeliv
                FROM {db}.{schema}.SDELIVERY h WITH (NOLOCK)
                INNER JOIN {db}.{schema}.SDELIVERYD d WITH (NOLOCK)
                    ON d.SDHNUM_0 = h.SDHNUM_0
                WHERE h.SHIDAT_0 >= @CutoffDate
                  AND d.QTY_0 > 0;

                SELECT
                      z.SDHNUM_0
                    , MAX(z.ORIGINALSO_0)                                           AS ORIGINALSO_0
                    , MAX(z.POHNUM_0)                                               AS POHNUM_0
                    , MAX(z.DRN_0)                                                  AS DRN_0
                    , MAX(z.DRNDES_0)                                               AS DRNDES_0
                    , MAX(z.SHLDAT_0)                                               AS SHLDAT_0
                    , MAX(COALESCE(NULLIF(z.ZFULLBUSNAM_0, ''), z.BPCNAM_0))        AS Customer_Name
                INTO #ZBySdh
                FROM {db}.{schema}.ZCONSORDERS z WITH (NOLOCK)
                WHERE z.SDHNUM_0 IN (SELECT DISTINCT SDHNUM_0 FROM #RecentDeliv WHERE SDHNUM_0 IS NOT NULL)
                GROUP BY z.SDHNUM_0;

                SELECT
                      z.SOHNUM_0
                    , MAX(z.ORIGINALSO_0)                                           AS ORIGINALSO_0
                    , MAX(z.POHNUM_0)                                               AS POHNUM_0
                    , MAX(z.DRN_0)                                                  AS DRN_0
                    , MAX(z.DRNDES_0)                                               AS DRNDES_0
                    , MAX(z.SHLDAT_0)                                               AS SHLDAT_0
                    , MAX(COALESCE(NULLIF(z.ZFULLBUSNAM_0, ''), z.BPCNAM_0))        AS Customer_Name
                INTO #ZBySo
                FROM {db}.{schema}.ZCONSORDERS z WITH (NOLOCK)
                WHERE z.SOHNUM_0 IN (SELECT DISTINCT SOHNUM_0 FROM #RecentDeliv WHERE SOHNUM_0 IS NOT NULL)
                GROUP BY z.SOHNUM_0;

                SELECT
                      LTRIM(RTRIM(COALESCE(z_sdh.ORIGINALSO_0, z_so.ORIGINALSO_0)))         AS ORIGINALSO_0
                    , LTRIM(RTRIM(COALESCE(z_sdh.POHNUM_0, z_so.POHNUM_0)))                 AS POHNUM_0
                    , LTRIM(RTRIM(d.ITMREF_0))                                              AS ItemCode
                    , LTRIM(RTRIM(im.ITMDES1_0))                                            AS Description
                    , d.QTY_0                                                               AS ShipQty
                    , LTRIM(RTRIM(d.SAU_0))                                                 AS SalesUom
                    , d.SDDLIN_0                                                            AS LineNum
                    , orig_so.ORDDAT_0                                                      AS OrderDate
                    , COALESCE(z_sdh.SHLDAT_0, z_so.SHLDAT_0, d.SHIDAT_0)                   AS ShipDate
                    , LTRIM(RTRIM(orig_so.STOFCY_0))                                        AS Site
                    , LTRIM(RTRIM(orig_so.BPCORD_0))                                        AS CustomerCode
                    , LTRIM(RTRIM(COALESCE(NULLIF(z_sdh.Customer_Name, ''), NULLIF(z_so.Customer_Name, ''), orig_cust.ZFULLBUSNAM_0))) AS CustomerName
                    , LTRIM(RTRIM(COALESCE(z_sdh.DRN_0, z_so.DRN_0)))                       AS TruckCode
                    , LTRIM(RTRIM(COALESCE(z_sdh.DRNDES_0, z_so.DRNDES_0)))                 AS TruckDesc
                    , orig_so.ORDSTA_0                                                      AS OrderStatus
                INTO #ShippedRows
                FROM #RecentDeliv d
                LEFT JOIN #ZBySdh z_sdh ON z_sdh.SDHNUM_0 = d.SDHNUM_0
                LEFT JOIN #ZBySo  z_so  ON z_so.SOHNUM_0  = d.SOHNUM_0
                INNER JOIN {db}.{schema}.SORDER orig_so WITH (NOLOCK)
                    ON orig_so.SOHNUM_0 = COALESCE(z_sdh.ORIGINALSO_0, z_so.ORIGINALSO_0)
                LEFT JOIN {db}.{schema}.BPCUSTOMER orig_cust WITH (NOLOCK)
                    ON orig_cust.BPCNUM_0 = orig_so.BPCORD_0
                LEFT JOIN {db}.{schema}.ITMMASTER im WITH (NOLOCK)
                    ON im.ITMREF_0 = d.ITMREF_0
                WHERE {sitePredicate};";
        }

        private object BuildDeliveryParams(string site)
        {
            var deliverySites = GetDeliverySiteList()
                .Select(s => new DbString { Value = s, IsAnsi = true, Length = 20 })
                .ToArray();

            return new
            {
                Site = new DbString { Value = site, IsAnsi = true, Length = 20 },
                CutoffDate = DateTime.Today.AddDays(-GetWindowDays()),
                DeliverySites = deliverySites
            };
        }

        private Task<IEnumerable<SalesOrderHeaderDto>> FetchDeliveryBasedOrderHeadersAsync(string site)
        {
            var db = _syncSettings.X3DatabaseName;
            var schema = GetSchema();
            var isAllSites = string.Equals(site, "ALL", StringComparison.OrdinalIgnoreCase);
            var sql = $@"{BuildDeliveryBasedTempTables(db, schema, isAllSites)}
                SELECT
                      ORIGINALSO_0 COLLATE DATABASE_DEFAULT                                       AS [SohNum]
                    , ISNULL(MAX(POHNUM_0), '') COLLATE DATABASE_DEFAULT                          AS [PoNo]
                    , MIN(OrderDate)                                                              AS [OrderDate]
                    , MAX(ShipDate)                                                               AS [DeliveryDate]
                    , ISNULL(MAX(CustomerCode), '') COLLATE DATABASE_DEFAULT                      AS [CustomerCode]
                    , ISNULL(MAX(CustomerName), '') COLLATE DATABASE_DEFAULT                      AS [CustomerName]
                    , ISNULL(MAX(TruckCode), '') COLLATE DATABASE_DEFAULT                         AS [Rep0]
                    , ISNULL(MAX(TruckDesc), '') COLLATE DATABASE_DEFAULT                         AS [Rep1]
                    , NULLIF(MAX(TruckCode), '') COLLATE DATABASE_DEFAULT                         AS [LorryCode]
                    , ISNULL(MAX(Site), '') COLLATE DATABASE_DEFAULT                              AS [Site]
                    , CASE
                        WHEN NULLIF(MAX(TruckCode), '') IS NOT NULL AND NULLIF(MAX(TruckDesc), '') IS NOT NULL
                            THEN CONCAT(MAX(TruckCode), ' - ', MAX(TruckDesc))
                        ELSE ISNULL(MAX(TruckCode), '')
                      END COLLATE DATABASE_DEFAULT                                                AS [Salesman]
                    , MAX(OrderStatus)                                                            AS [Status]
                    , 'External'                                                                  AS [Source]
                FROM #ShippedRows
                GROUP BY ORIGINALSO_0
                ORDER BY MIN(OrderDate) DESC, ORIGINALSO_0;

                DROP TABLE #ShippedRows;
                DROP TABLE #ZBySo;
                DROP TABLE #ZBySdh;
                DROP TABLE #RecentDeliv;";

            return QueryAsync<SalesOrderHeaderDto>(sql, BuildDeliveryParams(site));
        }

        private Task<IEnumerable<SalesOrderDetailDto>> FetchDeliveryBasedOrderDetailsAsync(string site)
        {
            var db = _syncSettings.X3DatabaseName;
            var schema = GetSchema();
            var isAllSites = string.Equals(site, "ALL", StringComparison.OrdinalIgnoreCase);
            var sql = $@"{BuildDeliveryBasedTempTables(db, schema, isAllSites)}
                SELECT
                      ORIGINALSO_0 COLLATE DATABASE_DEFAULT                                       AS [SoNumber]
                    , ItemCode COLLATE DATABASE_DEFAULT                                           AS [ItemCode]
                    , ISNULL(MAX(Description), '') COLLATE DATABASE_DEFAULT                       AS [Description]
                    , 'Variable Weight'                                                           AS [BarcodeType]
                    , SUM(ShipQty)                                                                AS [Quantity]
                    , MIN(LineNum)                                                                AS [Soplin]
                    , MIN(LineNum)                                                                AS [LineNum]
                    , CAST(0 AS bit)                                                              AS [IsFreeOfCharge]
                    , CAST(0 AS bit)                                                              AS [HasSpecialDiscount]
                    , CAST(0 AS decimal(18, 4))                                                   AS [NetPrice]
                    , ISNULL(SalesUom, 'KG') COLLATE DATABASE_DEFAULT                             AS [Unit]
                    , ISNULL(MAX(Site), '') COLLATE DATABASE_DEFAULT                              AS [Site]
                    , MAX(CustomerCode) COLLATE DATABASE_DEFAULT                                  AS [CustomerCode]
                    , MAX(CustomerName) COLLATE DATABASE_DEFAULT                                  AS [CustomerName]
                    , CASE
                        WHEN NULLIF(MAX(TruckCode), '') IS NOT NULL AND NULLIF(MAX(TruckDesc), '') IS NOT NULL
                            THEN CONCAT(MAX(TruckCode), ' - ', MAX(TruckDesc))
                        ELSE ISNULL(MAX(TruckCode), '')
                      END COLLATE DATABASE_DEFAULT                                                AS [Salesman]
                FROM #ShippedRows
                GROUP BY ORIGINALSO_0, ItemCode, SalesUom
                ORDER BY ORIGINALSO_0, MIN(LineNum), ItemCode;

                DROP TABLE #ShippedRows;
                DROP TABLE #ZBySo;
                DROP TABLE #ZBySdh;
                DROP TABLE #RecentDeliv;";

            return QueryAsync<SalesOrderDetailDto>(sql, BuildDeliveryParams(site));
        }

        private async Task<IEnumerable<T>> QueryAsync<T>(string sql, object param)
        {
            var sw = Stopwatch.StartNew();
            using IDbConnection db = new SqlConnection(_connectionString);
            var rows = (await db.QueryAsync<T>(sql, param, commandTimeout: 30)).ToList();
            sw.Stop();
            _logger?.LogInformation("X3SalesOrderQueryProvider returned {Count} {Type} row(s) in {ElapsedMs}ms.", rows.Count, typeof(T).Name, sw.ElapsedMilliseconds);
            return rows;
        }
    }
}
