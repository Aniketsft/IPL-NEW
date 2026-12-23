using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using EnterpriseAuth.Api.Core.Application.DTOs;

namespace EnterpriseAuth.Api.Infrastructure.Features.SnapshotManagement
{
    public static class SnapshotNames
    {
        public const string Customers = "Customers";
        public const string PriceLists = "PriceLists";
        public const string OpenInvoices = "OpenInvoices";
        public const string X3History = "X3History";

        public static string StockDetails(string? schemaName)
        {
            var clean = string.IsNullOrWhiteSpace(schemaName)
                ? "INLDRYRUN"
                : schemaName.Trim().ToUpperInvariant();
            return $"StockDetails_{clean}";
        }
    }

    public record SnapshotFileResult(string FilePath, string ETag, bool IsGzip, DateTime LastModifiedUtc);

    public record CachedPayloadResult(byte[] GzipBytes, string ETag, DateTime LastModifiedUtc);

    public interface ISnapshotService
    {
        Task<SnapshotFileResult> GetOrUpdateSnapshotAsync<T>(
            string siteCode,
            string snapshotName,
            Func<Task<string>> probeWatermarkFunc,
            Func<Task<T>> queryDataFunc);

        Task<SnapshotFileResult> GetOrUpdateSnapshotAsync<T>(
            string siteCode,
            string snapshotName,
            Func<Task<string>> probeWatermarkFunc,
            Func<Task<T>> queryDataFunc,
            TimeSpan probeTtl);

        Task<CachedPayloadResult> GetOrUpdateCachedPayloadAsync<T>(
            string cacheKey,
            TimeSpan ttl,
            Func<Task<T>> queryDataFunc);

        Task<CachedPayloadResult> GetOrUpdateLorryStockSliceAsync(
            SnapshotFileResult siteSnapshot,
            string targetSite,
            string schemaName,
            string assignedLorry,
            string? assignedWarehouse);

        Task PrewarmSiteSnapshotsAsync(string siteCode);
    }
}
