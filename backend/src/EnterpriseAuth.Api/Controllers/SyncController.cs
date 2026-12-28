using System;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Text.Json;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Core.Domain.Interfaces;
using EnterpriseAuth.Api.Core.Application.Interfaces;
using EnterpriseAuth.Api.Core.Application.DTOs;
using EnterpriseAuth.Api.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.Extensions.Logging;
using System.Collections.Generic;
using System.Linq;
using EnterpriseAuth.Api.Infrastructure.Security;

namespace EnterpriseAuth.Api.Controllers
{
    [Authorize]
    [ValidateDeviceLicense]
    [ApiController]
    [Route("api/[controller]")]
    public class SyncController : ControllerBase
    {
        private readonly ISyncRepository _syncRepository;
        private readonly ISiteContextResolver _siteResolver;
        private readonly EnterpriseAuth.Api.Infrastructure.Features.SnapshotManagement.ISnapshotService? _snapshotService;
        private readonly IX3SchemaProvider? _schemaProvider;
        private readonly ScanProductionDbContext? _dbContext;
        private readonly IX3SalesOrderQueryProvider? _salesOrderQueryProvider;
        private readonly ILogger<SyncController>? _logger;

        public SyncController(
            ISyncRepository syncRepository,
            ISiteContextResolver siteResolver,
            EnterpriseAuth.Api.Infrastructure.Features.SnapshotManagement.ISnapshotService? snapshotService = null,
            IX3SchemaProvider? schemaProvider = null,
            ScanProductionDbContext? dbContext = null,
            IX3SalesOrderQueryProvider? salesOrderQueryProvider = null,
            ILogger<SyncController>? logger = null)
        {
            _syncRepository = syncRepository;
            _siteResolver = siteResolver;
            _snapshotService = snapshotService;
            _schemaProvider = schemaProvider;
            _dbContext = dbContext;
            _salesOrderQueryProvider = salesOrderQueryProvider;
            _logger = logger;
        }

        [HttpGet("refresh")]
        public async Task<ActionResult<SyncPackageDto>> GetRefreshPackage(
            [FromQuery] string site = "IPL",
            [FromHeader(Name = "X-Device-Id")] string? deviceId = null)
        {
            var (siteCtx, _) = await _siteResolver.ResolveSiteContextAsync(User, site, allowAll: true);
            var effectiveSite = (siteCtx != null && !string.IsNullOrWhiteSpace(siteCtx.ShippingSiteCode))
                ? siteCtx.ShippingSiteCode
                : (!string.IsNullOrWhiteSpace(site) ? site : "IPL");

            var usernameClaim = User.Claims.FirstOrDefault(c => c.Type == "username")?.Value;
            string performedBy = usernameClaim ?? User.Identity?.Name ?? "system-sync";

            if (string.IsNullOrEmpty(deviceId))
            {
                deviceId = Request.Query["deviceId"].FirstOrDefault() 
                           ?? User.FindFirst("DeviceId")?.Value 
                           ?? performedBy;
            }

            var package = await _syncRepository.GetRefreshPackageAsync(effectiveSite, deviceId, performedBy);

            var (assignedLorry, assignedWarehouse) = await ResolveDeviceLorryIfDeliverySiteAsync(effectiveSite, deviceId, performedBy);
            if (!string.IsNullOrEmpty(assignedLorry))
            {
                var beforeCount = package.Orders.Count;
                Response.Headers["X-Assigned-Lorry"] = assignedLorry;
                var (filteredOrders, filteredDetails) = FilterOrdersByLorry(package.Orders, package.Details, assignedLorry, assignedWarehouse);
                package.Orders = filteredOrders;
                package.Details = filteredDetails;
                _logger?.LogInformation("Sync/refresh lorry filter site={Site} device={Device} lorry={Lorry} orders={Before}->{After}",
                    effectiveSite, deviceId, assignedLorry, beforeCount, package.Orders.Count);
            }

            return Ok(package);
        }

        [HttpGet("sales-extras")]
        public async Task<IActionResult> GetSalesSyncExtras(
            [FromQuery] string site = "IPL",
            [FromHeader(Name = "X-Device-Id")] string? deviceId = null)
        {
            var (siteCtx, _) = await _siteResolver.ResolveSiteContextAsync(User, site, allowAll: true);
            var effectiveSite = (siteCtx != null && !string.IsNullOrWhiteSpace(siteCtx.ShippingSiteCode))
                ? siteCtx.ShippingSiteCode
                : (!string.IsNullOrWhiteSpace(site) ? site : "IPL");

            var usernameClaim = User.Claims.FirstOrDefault(c => c.Type == "username")?.Value;
            string performedBy = usernameClaim ?? User.Identity?.Name ?? "system-sync";

            if (string.IsNullOrEmpty(deviceId))
            {
                deviceId = Request.Query["deviceId"].FirstOrDefault()
                           ?? User.FindFirst("DeviceId")?.Value
                           ?? performedBy;
            }

            var (assignedLorry, assignedWarehouse) = await ResolveDeviceLorryIfDeliverySiteAsync(effectiveSite, deviceId, performedBy);
            bool hasLorryFilter = !string.IsNullOrEmpty(assignedLorry);

            if (_snapshotService != null)
            {
                var schemaName = _schemaProvider?.GetSchemaName() ?? "INLDRYRUN";
                var payload = await _snapshotService.GetOrUpdateCachedPayloadAsync(
                    $"sales_extras_{schemaName}_{effectiveSite.Trim().ToUpperInvariant()}",
                    TimeSpan.FromSeconds(30),
                    () => _syncRepository.GetSalesSyncExtrasAsync(effectiveSite, deviceId, performedBy));

                if (hasLorryFilter)
                {
                    var baseEtag = payload.ETag.Trim('"');
                    var lorryEtag = $"\"{baseEtag}_{assignedLorry!.ToUpperInvariant()}_v2\"";
                    var requestETagLorry = Request?.Headers.IfNoneMatch.ToString();
                    if (!string.IsNullOrEmpty(requestETagLorry) && requestETagLorry.Equals(lorryEtag, StringComparison.OrdinalIgnoreCase))
                    {
                        return StatusCode(304);
                    }

                    SalesSyncExtrasDto? deserialized;
                    using (var ms = new MemoryStream(payload.GzipBytes))
                    using (var gzip = new GZipStream(ms, CompressionMode.Decompress))
                    {
                        deserialized = await JsonSerializer.DeserializeAsync<SalesSyncExtrasDto>(gzip, new JsonSerializerOptions
                        {
                            PropertyNameCaseInsensitive = true
                        });
                    }

                    var sliced = deserialized ?? new SalesSyncExtrasDto();
                    var beforeCount = sliced.Orders.Count;
                    var sampleLorries = string.Join(",", sliced.Orders.Select(o => o.LorryCode ?? o.Rep0).Where(x => !string.IsNullOrWhiteSpace(x)).Distinct().Take(5));
                    var (filteredOrders, filteredDetails) = FilterOrdersByLorry(sliced.Orders, sliced.Details, assignedLorry!, assignedWarehouse);
                    sliced.Orders = filteredOrders;
                    sliced.Details = filteredDetails;

                    _logger?.LogInformation("Sync/sales-extras lorry filter site={Site} device={Device} lorry={Lorry} wrh={Wrh} orders={Before}->{After} sampleOrderLorries=[{Sample}]",
                        effectiveSite, deviceId, assignedLorry, assignedWarehouse ?? "", beforeCount, sliced.Orders.Count, sampleLorries);

                    Response.Headers["X-Assigned-Lorry"] = assignedLorry!;
                    Response.Headers.ETag = lorryEtag;
                    Response.Headers.LastModified = payload.LastModifiedUtc.ToString("R");
                    return Ok(sliced);
                }

                var requestETag = Request?.Headers.IfNoneMatch.ToString();
                if (!string.IsNullOrEmpty(requestETag) && requestETag.Equals(payload.ETag, StringComparison.OrdinalIgnoreCase))
                {
                    return StatusCode(304);
                }

                Response.Headers.ETag = payload.ETag;
                Response.Headers.LastModified = payload.LastModifiedUtc.ToString("R");
                Response.Headers.ContentEncoding = "gzip";
                return File(payload.GzipBytes, "application/json");
            }

            var extras = await _syncRepository.GetSalesSyncExtrasAsync(effectiveSite, deviceId, performedBy);
            if (hasLorryFilter)
            {
                Response.Headers["X-Assigned-Lorry"] = assignedLorry!;
                var (filteredOrders, filteredDetails) = FilterOrdersByLorry(extras.Orders, extras.Details, assignedLorry!, assignedWarehouse);
                extras.Orders = filteredOrders;
                extras.Details = filteredDetails;
            }
            return Ok(extras);
        }

        private async Task<(string? AssignedLorry, string? AssignedWarehouse)> ResolveDeviceLorryIfDeliverySiteAsync(
            string effectiveSite,
            string? deviceId,
            string? username)
        {
            if (_dbContext == null)
            {
                return (null, null);
            }

            var cleanSite = (effectiveSite ?? string.Empty).Trim().ToUpperInvariant();
            bool isDeliverySite = _salesOrderQueryProvider != null
                ? _salesOrderQueryProvider.IsDeliveryBasedSite(cleanSite)
                : (cleanSite == "POD" || cleanSite == "PTT");

            if (!isDeliverySite)
            {
                return (null, null);
            }

            var headerHardwareId = Request?.Headers["X-Hardware-Id"].FirstOrDefault()?.Trim();
            DeviceLocation? device = null;

            if (!string.IsNullOrWhiteSpace(deviceId))
            {
                var cleanDev = deviceId.Trim();
                device = await _dbContext.DeviceLocations.AsNoTracking().FirstOrDefaultAsync(d =>
                    d.IsActive &&
                    (d.DeviceId == cleanDev || d.DeviceName == cleanDev || d.HardwareIdentifier == cleanDev));
            }

            if (device == null && !string.IsNullOrWhiteSpace(headerHardwareId))
            {
                device = await _dbContext.DeviceLocations.AsNoTracking()
                    .Where(d => d.IsActive && d.HardwareIdentifier == headerHardwareId)
                    .OrderByDescending(d => d.SiteCode == cleanSite ? 1 : 0)
                    .ThenByDescending(d => d.UpdatedAt)
                    .FirstOrDefaultAsync();
            }

            if (device == null && !string.IsNullOrWhiteSpace(username))
            {
                var cleanUser = username.Trim();
                device = await _dbContext.DeviceLocations.AsNoTracking()
                    .Where(d => d.IsActive &&
                                d.AssignedUserName != null &&
                                d.AssignedUserName == cleanUser &&
                                d.SiteCode == cleanSite)
                    .OrderByDescending(d => d.UpdatedAt)
                    .FirstOrDefaultAsync();
            }

            if (device == null)
            {
                return (null, null);
            }

            var devSite = (device.SiteCode ?? cleanSite).Trim().ToUpperInvariant();
            var loc = (device.LocationCode ?? string.Empty).Trim().ToUpperInvariant();
            var wrh = (device.WarehouseCode ?? string.Empty).Trim().ToUpperInvariant();

            bool hasConcreteLoc = !string.IsNullOrEmpty(loc) && loc != devSite && loc != "ALL";
            bool hasConcreteWrh = !string.IsNullOrEmpty(wrh) && wrh != devSite && wrh != "ALL";

            if (!hasConcreteLoc && !hasConcreteWrh)
            {
                return (null, null);
            }

            var assignedLorry = hasConcreteLoc ? loc : wrh;
            var assignedWrh = hasConcreteWrh ? wrh : assignedLorry;
            return (assignedLorry, assignedWrh);
        }

        public static (List<SalesOrderHeaderDto> Orders, List<SalesOrderDetailDto> Details) FilterOrdersByLorry(
            List<SalesOrderHeaderDto> orders,
            List<SalesOrderDetailDto> details,
            string assignedLorry,
            string? assignedWarehouse = null)
        {
            var cleanLorry = assignedLorry.Trim().ToUpperInvariant();
            var cleanWrh = string.IsNullOrWhiteSpace(assignedWarehouse) ? null : assignedWarehouse.Trim().ToUpperInvariant();

            bool Matches(string? value)
            {
                if (string.IsNullOrWhiteSpace(value)) return false;
                var v = value.Trim().ToUpperInvariant();
                return string.Equals(v, cleanLorry, StringComparison.OrdinalIgnoreCase)
                    || (cleanWrh != null && string.Equals(v, cleanWrh, StringComparison.OrdinalIgnoreCase));
            }

            static string? ExtractLorryPrefix(string? truckDesc)
            {
                if (string.IsNullOrWhiteSpace(truckDesc)) return null;
                var dashIndex = truckDesc.IndexOf('-');
                return dashIndex > 0 ? truckDesc[..dashIndex].Trim() : truckDesc.Trim();
            }

            var filteredOrders = orders
                .Where(o =>
                    Matches(o.LorryCode)
                    || Matches(o.Rep0)
                    || Matches(o.Rep1)
                    || Matches(ExtractLorryPrefix(o.Rep1)))
                .ToList();

            var allowedOrderNumbers = new HashSet<string>(
                filteredOrders.Select(o => o.SohNum),
                StringComparer.OrdinalIgnoreCase);

            var filteredDetails = details
                .Where(d => allowedOrderNumbers.Contains(d.SoNumber))
                .ToList();

            return (filteredOrders, filteredDetails);
        }

        [HttpPost("push")]
        public async Task<ActionResult<int>> PushScans([FromBody] SyncPushRequestDto request)
        {
            if (request == null)
            {
                return BadRequest("Invalid sync request");
            }

            var userSiteCode = User.FindFirst("SiteCode")?.Value;
            // Always lock to user's claimed site
            if (!string.IsNullOrEmpty(userSiteCode) && userSiteCode != "ALL")
            {
                request.Site = userSiteCode;
            }
            else if (string.IsNullOrEmpty(request.Site) && !string.IsNullOrEmpty(userSiteCode))
            {
                request.Site = userSiteCode;
            }

            var usernameClaim = User.Claims.FirstOrDefault(c => c.Type == "username")?.Value;
            string performedBy = usernameClaim ?? User.Identity?.Name ?? "system-sync";

            if (string.IsNullOrEmpty(request.DeviceId))
            {
                request.DeviceId = Request.Headers["X-Device-Id"].FirstOrDefault() 
                                   ?? User.FindFirst("DeviceId")?.Value 
                                   ?? performedBy;
            }

            if (request.GlobalSettingsUpdates != null &&
                request.GlobalSettingsUpdates.Any(u => string.Equals(u.SettingKey, "MaxDiscountPercent", StringComparison.OrdinalIgnoreCase)))
            {
                if (!CanUpdateDiscountLimit())
                {
                    return Forbid();
                }

                foreach (var u in request.GlobalSettingsUpdates.Where(u => string.Equals(u.SettingKey, "MaxDiscountPercent", StringComparison.OrdinalIgnoreCase)))
                {
                    if (!decimal.TryParse(u.SettingValue, NumberStyles.Any, CultureInfo.InvariantCulture, out var pct) || pct < 0m || pct > 100m)
                    {
                        return BadRequest(new { error = "MaxDiscountPercent must be between 0 and 100." });
                    }
                }
            }

            int count = await _syncRepository.PushUpdatesAsync(request, performedBy);
            return Ok(count);
        }

        [HttpGet("global-settings")]
        public async Task<ActionResult<Dictionary<string, string>>> GetGlobalSettings()
        {
            var settings = await _syncRepository.GetGlobalSettingsAsync();
            return Ok(settings);
        }

        [HttpPut("global-settings/discount-limit")]
        public async Task<IActionResult> UpdateDiscountLimit(
            [FromBody] DiscountLimitUpdateDto request,
            [FromHeader(Name = "X-Device-Id")] string? deviceId = null)
        {
            if (!CanUpdateDiscountLimit())
            {
                return Forbid();
            }

            if (request == null || request.MaxDiscountPercent < 0m || request.MaxDiscountPercent > 100m)
            {
                return BadRequest(new { error = "MaxDiscountPercent must be between 0 and 100." });
            }

            var usernameClaim = User.Claims.FirstOrDefault(c => c.Type == "username")?.Value;
            string performedBy = usernameClaim ?? User.Identity?.Name ?? "supervisor";
            string devId = !string.IsNullOrWhiteSpace(deviceId)
                ? deviceId.Trim()
                : (User.FindFirst("DeviceId")?.Value ?? performedBy);

            var formattedValue = request.MaxDiscountPercent.ToString("0.##", CultureInfo.InvariantCulture);
            await _syncRepository.UpsertGlobalSettingAsync("MaxDiscountPercent", formattedValue, performedBy, devId);

            return Ok(new
            {
                success = true,
                settingKey = "MaxDiscountPercent",
                maxDiscountPercent = request.MaxDiscountPercent,
                settingValue = formattedValue,
                updatedBy = performedBy,
                updatedAt = DateTime.UtcNow
            });
        }

        private bool CanUpdateDiscountLimit()
        {
            return User.IsInRole("Admin") ||
                   User.IsInRole("SuperAdmin") ||
                   User.HasClaim("permission", "logistics.sales.discount_limit.update") ||
                   User.HasClaim("permission", "logistics.sales.discount_limit.create") ||
                   User.HasClaim("permission", "admin") ||
                   User.HasClaim("permission", "*");
        }

        [HttpGet("devices/latest")]
        public async Task<ActionResult<IEnumerable<DeviceSyncLogDto>>> GetLatestDeviceSyncs([FromQuery] string? site = null)
        {
            var userSiteCode = User.FindFirst("SiteCode")?.Value;
            // Strict enforcement: Non-ALL users are locked exclusively to their claimed site.
            string? targetSite = (!string.IsNullOrEmpty(userSiteCode) && userSiteCode != "ALL")
                ? userSiteCode
                : (!string.IsNullOrEmpty(site) && site != "ALL" ? site : null);

            var logs = await _syncRepository.GetLatestDeviceSyncsAsync(targetSite);
            return Ok(logs);
        }

        [HttpPost("log-event")]
        public async Task<ActionResult> LogSyncEvent([FromBody] DeviceSyncEventDto evt)
        {
            if (evt == null)
            {
                return BadRequest("Invalid event payload");
            }

            var userSiteCode = User.FindFirst("SiteCode")?.Value;
            var effectiveSite = (!string.IsNullOrEmpty(userSiteCode) && userSiteCode != "ALL")
                ? userSiteCode
                : (!string.IsNullOrEmpty(evt.Site) ? evt.Site : "IPL");

            var usernameClaim = User.Claims.FirstOrDefault(c => c.Type == "username")?.Value;
            string performedBy = usernameClaim ?? User.Identity?.Name ?? evt.PerformedBy ?? "system-sync";
            string devId = !string.IsNullOrEmpty(evt.DeviceId) ? evt.DeviceId : performedBy;

            await _syncRepository.LogDeviceSyncAsync(devId, evt.ActionType, effectiveSite, performedBy, evt.Payload);
            return Ok(new { success = true });
        }
    }

    public class DiscountLimitUpdateDto
    {
        public decimal MaxDiscountPercent { get; set; }
    }
}
