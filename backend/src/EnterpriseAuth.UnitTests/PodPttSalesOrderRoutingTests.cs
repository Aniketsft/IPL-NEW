using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Claims;
using System.Text.Json;
using System.Threading.Tasks;
using EnterpriseAuth.Api.Controllers;
using EnterpriseAuth.Api.Core.Application.Common;
using EnterpriseAuth.Api.Core.Application.DTOs;
using EnterpriseAuth.Api.Core.Application.Interfaces;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Core.Domain.Interfaces;
using EnterpriseAuth.Api.Infrastructure.Features.SnapshotManagement;
using EnterpriseAuth.Api.Infrastructure.Persistence;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Moq;
using Xunit;

namespace EnterpriseAuth.UnitTests
{
    public class PodPttSalesOrderRoutingTests
    {
        private static ScanProductionDbContext CreateInMemoryDb()
        {
            var options = new DbContextOptionsBuilder<ScanProductionDbContext>()
                .UseInMemoryDatabase("PodPttRouting_" + Guid.NewGuid())
                .ConfigureWarnings(w => w.Ignore(InMemoryEventId.TransactionIgnoredWarning))
                .Options;
            return new ScanProductionDbContext(options);
        }

        private static X3SalesOrderQueryProvider CreateProvider(string[]? deliverySites = null)
        {
            var config = new ConfigurationBuilder()
                .AddInMemoryCollection(new Dictionary<string, string?>
                {
                    ["ConnectionStrings:Innodis"] = "Server=localhost;Database=x3;Trusted_Connection=True;"
                })
                .Build();

            var settings = Options.Create(new SyncSettings
            {
                DeliveryBasedOrderSites = deliverySites ?? new[] { "POD", "PTT" },
                SyncWindowDays = 7
            });

            return new X3SalesOrderQueryProvider(config, settings);
        }

        private static ClaimsPrincipal CreateUser(string username, string siteCode)
        {
            return new ClaimsPrincipal(new ClaimsIdentity(new[]
            {
                new Claim("username", username),
                new Claim("SiteCode", siteCode)
            }, "TestAuth"));
        }

        [Theory]
        [InlineData("POD", true)]
        [InlineData("pod", true)]
        [InlineData("  Ptt  ", true)]
        [InlineData("PTT", true)]
        [InlineData("IPL", false)]
        [InlineData("ALL", false)]
        [InlineData("", false)]
        [InlineData(null, false)]
        public void IsDeliveryBasedSite_RoutesCorrectly(string? site, bool expected)
        {
            var provider = CreateProvider();
            Assert.Equal(expected, provider.IsDeliveryBasedSite(site));
        }

        [Fact]
        public void MergeHeaders_DeduplicatesBySohNum_DeliveryBasedWins()
        {
            var defaultHeaders = new[]
            {
                new SalesOrderHeaderDto { SohNum = "SO-100", Site = "IPL", CustomerName = "IPL Customer" },
                new SalesOrderHeaderDto { SohNum = "SO-200", Site = "POD", CustomerName = "Old Name" }
            };
            var deliveryHeaders = new[]
            {
                new SalesOrderHeaderDto { SohNum = "so-200", Site = "POD", CustomerName = "Original SO Name", LorryCode = "L01" }
            };

            var merged = X3SalesOrderQueryProvider.MergeHeaders(defaultHeaders, deliveryHeaders);

            Assert.Equal(2, merged.Count);
            var so200 = merged.Single(h => string.Equals(h.SohNum, "SO-200", StringComparison.OrdinalIgnoreCase));
            Assert.Equal("Original SO Name", so200.CustomerName);
            Assert.Equal("L01", so200.LorryCode);
        }

        [Fact]
        public void MergeDetails_DeduplicatesByOrderAndItem()
        {
            var defaultDetails = new[]
            {
                new SalesOrderDetailDto { SoNumber = "SO-100", ItemCode = "ITEM-1", Quantity = 10 },
                new SalesOrderDetailDto { SoNumber = "SO-200", ItemCode = "ITEM-2", Quantity = 5 }
            };
            var deliveryDetails = new[]
            {
                new SalesOrderDetailDto { SoNumber = "so-200", ItemCode = "item-2", Quantity = 12 }
            };

            var merged = X3SalesOrderQueryProvider.MergeDetails(defaultDetails, deliveryDetails);

            Assert.Equal(2, merged.Count);
            var line = merged.Single(d => string.Equals(d.SoNumber, "SO-200", StringComparison.OrdinalIgnoreCase));
            Assert.Equal(12, line.Quantity);
        }

        [Fact]
        public void FilterOrdersByLorry_FiltersHeadersAndOrphanDetails()
        {
            var orders = new List<SalesOrderHeaderDto>
            {
                new() { SohNum = "SO-1", LorryCode = "LORRY01", Rep0 = "LORRY01" },
                new() { SohNum = "SO-2", LorryCode = "LORRY02", Rep0 = "LORRY02" },
                new() { SohNum = "SO-3", LorryCode = null, Rep0 = "lorry01" }
            };
            var details = new List<SalesOrderDetailDto>
            {
                new() { SoNumber = "SO-1", ItemCode = "A", Quantity = 5 },
                new() { SoNumber = "SO-2", ItemCode = "B", Quantity = 8 },
                new() { SoNumber = "SO-3", ItemCode = "C", Quantity = 3 }
            };

            var (filteredOrders, filteredDetails) = SyncController.FilterOrdersByLorry(orders, details, " lorry01 ");

            Assert.Equal(new[] { "SO-1", "SO-3" }, filteredOrders.Select(o => o.SohNum).ToArray());
            Assert.Equal(new[] { "SO-1", "SO-3" }, filteredDetails.Select(d => d.SoNumber).ToArray());
        }

        [Fact]
        public void FilterOrdersByLorry_MatchesDrnDesPrefix_ForRealPodData()
        {
            var orders = new List<SalesOrderHeaderDto>
            {
                new() { SohNum = "PODSO261200008", Site = "POD", LorryCode = "24", Rep0 = "24", Rep1 = "81 - 12948 NV 23" },
                new() { SohNum = "PODSO261200009", Site = "POD", LorryCode = "24", Rep0 = "24", Rep1 = "81 - 12948 NV 23" },
                new() { SohNum = "PODSO261200010", Site = "POD", LorryCode = "25", Rep0 = "25", Rep1 = "82 - 99999 NV 24" }
            };
            var details = new List<SalesOrderDetailDto>
            {
                new() { SoNumber = "PODSO261200008", ItemCode = "ITEM-A", Quantity = 10 },
                new() { SoNumber = "PODSO261200009", ItemCode = "ITEM-B", Quantity = 10 },
                new() { SoNumber = "PODSO261200010", ItemCode = "ITEM-C", Quantity = 5 }
            };

            var (filteredOrders, filteredDetails) = SyncController.FilterOrdersByLorry(orders, details, "81", "81");

            Assert.Equal(new[] { "PODSO261200008", "PODSO261200009" }, filteredOrders.Select(o => o.SohNum).ToArray());
            Assert.Equal(new[] { "PODSO261200008", "PODSO261200009" }, filteredDetails.Select(d => d.SoNumber).ToArray());
        }

        [Fact]
        public async Task GetSalesSyncExtras_FiltersByDeviceLorryWithoutPollutingSharedCache()
        {
            using var db = CreateInMemoryDb();
            db.DeviceLocations.AddRange(
                new DeviceLocation
                {
                    DeviceId = "DEV-L1",
                    SiteCode = "POD",
                    LocationCode = "L01",
                    WarehouseCode = "L01",
                    IsActive = true,
                    UpdatedAt = DateTime.UtcNow
                },
                new DeviceLocation
                {
                    DeviceId = "DEV-L2",
                    SiteCode = "POD",
                    LocationCode = "L02",
                    WarehouseCode = "L02",
                    IsActive = true,
                    UpdatedAt = DateTime.UtcNow
                });
            await db.SaveChangesAsync();

            var sharedExtras = new SalesSyncExtrasDto
            {
                Orders = new List<SalesOrderHeaderDto>
                {
                    new() { SohNum = "POD-SO-1", Site = "POD", LorryCode = "L01", Rep0 = "L01" },
                    new() { SohNum = "POD-SO-2", Site = "POD", LorryCode = "L02", Rep0 = "L02" }
                },
                Details = new List<SalesOrderDetailDto>
                {
                    new() { SoNumber = "POD-SO-1", ItemCode = "P1", Quantity = 4 },
                    new() { SoNumber = "POD-SO-2", ItemCode = "P2", Quantity = 9 }
                }
            };

            byte[] gzipBytes;
            using (var ms = new MemoryStream())
            {
                using (var gzip = new GZipStream(ms, CompressionLevel.Fastest, leaveOpen: true))
                {
                    await JsonSerializer.SerializeAsync(gzip, sharedExtras);
                }
                gzipBytes = ms.ToArray();
            }

            var snapshotMock = new Mock<ISnapshotService>();
            snapshotMock
                .Setup(s => s.GetOrUpdateCachedPayloadAsync(
                    "sales_extras_INLDRYRUN_POD",
                    It.IsAny<TimeSpan>(),
                    It.IsAny<Func<Task<SalesSyncExtrasDto>>>()))
                .ReturnsAsync(new CachedPayloadResult(gzipBytes, "\"base-etag\"", DateTime.UtcNow));

            var siteResolverMock = new Mock<ISiteContextResolver>();
            siteResolverMock
                .Setup(r => r.ResolveSiteContextAsync(It.IsAny<ClaimsPrincipal>(), "POD", true))
                .ReturnsAsync((new SiteContext { RawSiteCode = "POD", ShippingSiteCode = "POD", FinancialSiteCode = "POD" }, (IActionResult?)null));

            var schemaMock = new Mock<IX3SchemaProvider>();
            schemaMock.Setup(p => p.GetSchemaName()).Returns("INLDRYRUN");

            var controller = new SyncController(
                new Mock<ISyncRepository>().Object,
                siteResolverMock.Object,
                snapshotMock.Object,
                schemaMock.Object,
                db,
                CreateProvider())
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext { User = CreateUser("driver1", "POD") }
                }
            };

            var resL1 = Assert.IsType<OkObjectResult>(await controller.GetSalesSyncExtras("POD", "DEV-L1"));
            var dtoL1 = Assert.IsType<SalesSyncExtrasDto>(resL1.Value);
            Assert.Single(dtoL1.Orders);
            Assert.Equal("POD-SO-1", dtoL1.Orders[0].SohNum);
            Assert.Single(dtoL1.Details);
            Assert.Equal("L01", controller.Response.Headers["X-Assigned-Lorry"].ToString());
            var etagL1 = controller.Response.Headers.ETag.ToString();

            var resL2 = Assert.IsType<OkObjectResult>(await controller.GetSalesSyncExtras("POD", "DEV-L2"));
            var dtoL2 = Assert.IsType<SalesSyncExtrasDto>(resL2.Value);
            Assert.Single(dtoL2.Orders);
            Assert.Equal("POD-SO-2", dtoL2.Orders[0].SohNum);
            Assert.Equal("L02", controller.Response.Headers["X-Assigned-Lorry"].ToString());
            var etagL2 = controller.Response.Headers.ETag.ToString();

            Assert.NotEqual(etagL1, etagL2);
        }
    }
}
