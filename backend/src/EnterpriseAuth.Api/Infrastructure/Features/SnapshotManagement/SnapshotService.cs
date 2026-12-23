using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using EnterpriseAuth.Api.Core.Application.DTOs;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace EnterpriseAuth.Api.Infrastructure.Features.SnapshotManagement
{
    public class SnapshotService : ISnapshotService
    {
        private static readonly JsonSerializerOptions SerializeOptions = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull
        };

        private static readonly JsonSerializerOptions DeserializeOptions = new()
        {
            PropertyNameCaseInsensitive = true
        };

        private static readonly TimeSpan DefaultProbeTtl = TimeSpan.FromSeconds(45);

        private sealed record ProbeCacheEntry(string Watermark, DateTime ProbedAtUtc);
        private sealed record CachedPayloadEntry(CachedPayloadResult Result, DateTime ExpiresAtUtc);

        private sealed class LorryStockIndex
        {
            public string SiteSnapshotETag { get; }
            public string FilePath { get; }
            public DateTime LastModifiedUtc { get; }
            public List<SalesInvoiceItemStockDto> AllItems { get; }
            public ConcurrentDictionary<string, CachedPayloadResult> SliceCache { get; } = new(StringComparer.OrdinalIgnoreCase);

            public LorryStockIndex(string siteSnapshotETag, string filePath, DateTime lastModifiedUtc, List<SalesInvoiceItemStockDto> allItems)
            {
                SiteSnapshotETag = siteSnapshotETag;
                FilePath = filePath;
                LastModifiedUtc = lastModifiedUtc;
                AllItems = allItems;
            }
        }

        private readonly string _baseStorageDir;
        private readonly ILogger<SnapshotService> _logger;
        private readonly ConcurrentDictionary<string, SemaphoreSlim> _locks = new(StringComparer.OrdinalIgnoreCase);
        private readonly ConcurrentDictionary<string, SemaphoreSlim> _probeLocks = new(StringComparer.OrdinalIgnoreCase);
        private readonly ConcurrentDictionary<string, string> _watermarkCache = new(StringComparer.OrdinalIgnoreCase);
        private readonly ConcurrentDictionary<string, ProbeCacheEntry> _probeCache = new(StringComparer.OrdinalIgnoreCase);
        private readonly ConcurrentDictionary<string, CachedPayloadEntry> _payloadCache = new(StringComparer.OrdinalIgnoreCase);
        private readonly ConcurrentDictionary<string, LorryStockIndex> _lorryIndexByFilePath = new(StringComparer.OrdinalIgnoreCase);

        public SnapshotService(IHostEnvironment env, ILogger<SnapshotService> logger)
        {
            _logger = logger;
            _baseStorageDir = Path.Combine(env.ContentRootPath, "App_Data", "snapshots");
            if (!Directory.Exists(_baseStorageDir))
            {
                Directory.CreateDirectory(_baseStorageDir);
            }
        }

        private static string ComputeShortSha256Hex(string input)
        {
            var hash = SHA256.HashData(Encoding.UTF8.GetBytes(input));
            return Convert.ToHexString(hash, 0, 8);
        }

        private static string ComputeShortSha256Hex(byte[] bytes)
        {
            var hash = SHA256.HashData(bytes);
            return Convert.ToHexString(hash, 0, 8);
        }

        private static string BuildSnapshotEtag(string snapshotKey, string watermark)
        {
            return $"\"{ComputeShortSha256Hex($"{snapshotKey}|{watermark}")}\"";
        }

        private static byte[] GzipCompress(byte[] utf8Json)
        {
            using var ms = new MemoryStream(Math.Max(256, utf8Json.Length / 4));
            using (var gzip = new GZipStream(ms, CompressionLevel.Fastest, leaveOpen: true))
            {
                gzip.Write(utf8Json, 0, utf8Json.Length);
            }
            return ms.ToArray();
        }

        private static TimeSpan ResolveDefaultProbeTtl(string snapshotName)
        {
            if (string.IsNullOrWhiteSpace(snapshotName)) return DefaultProbeTtl;
            if (snapshotName.StartsWith("StockDetails_", StringComparison.OrdinalIgnoreCase))
                return TimeSpan.FromSeconds(30);
            if (snapshotName.Equals(SnapshotNames.OpenInvoices, StringComparison.OrdinalIgnoreCase))
                return TimeSpan.FromSeconds(45);
            if (snapshotName.Equals(SnapshotNames.Customers, StringComparison.OrdinalIgnoreCase) ||
                snapshotName.Equals(SnapshotNames.PriceLists, StringComparison.OrdinalIgnoreCase) ||
                snapshotName.Equals(SnapshotNames.X3History, StringComparison.OrdinalIgnoreCase))
                return TimeSpan.FromSeconds(120);
            return DefaultProbeTtl;
        }

        public Task<SnapshotFileResult> GetOrUpdateSnapshotAsync<T>(
            string siteCode,
            string snapshotName,
            Func<Task<string>> probeWatermarkFunc,
            Func<Task<T>> queryDataFunc)
            => GetOrUpdateSnapshotAsync(siteCode, snapshotName, probeWatermarkFunc, queryDataFunc, ResolveDefaultProbeTtl(snapshotName));

        public async Task<SnapshotFileResult> GetOrUpdateSnapshotAsync<T>(
            string siteCode,
            string snapshotName,
            Func<Task<string>> probeWatermarkFunc,
            Func<Task<T>> queryDataFunc,
            TimeSpan probeTtl)
        {
            var normalizedSite = string.IsNullOrWhiteSpace(siteCode) ? "GLOBAL" : siteCode.Trim().ToUpperInvariant();
            var lockKey = $"{normalizedSite}_{snapshotName}";
            var siteDir = Path.Combine(_baseStorageDir, normalizedSite);
            if (!Directory.Exists(siteDir))
            {
                Directory.CreateDirectory(siteDir);
            }

            var finalPath = Path.Combine(siteDir, $"{snapshotName}.json.gz");
            var watermarkMetaPath = Path.Combine(siteDir, $"{snapshotName}.watermark.txt");
            var effectiveProbeTtl = probeTtl;

            // 1. Fast path: Serve warm snapshot within probe TTL with 0 SQL queries and 0 locks
            var nowUtc = DateTime.UtcNow;
            string? currentWatermark = null;
            if (effectiveProbeTtl > TimeSpan.Zero &&
                File.Exists(finalPath) &&
                _probeCache.TryGetValue(lockKey, out var cachedProbe) &&
                (nowUtc - cachedProbe.ProbedAtUtc) < effectiveProbeTtl &&
                _watermarkCache.TryGetValue(lockKey, out var warmWm) &&
                warmWm == cachedProbe.Watermark)
            {
                var fileInfo = new FileInfo(finalPath);
                return new SnapshotFileResult(finalPath, BuildSnapshotEtag(lockKey, warmWm), true, fileInfo.LastWriteTimeUtc);
            }

            // 2. Single-flight watermark probe (50 concurrent tablets trigger 1 SQL probe, not 50)
            var probeLock = _probeLocks.GetOrAdd(lockKey, _ => new SemaphoreSlim(1, 1));
            await probeLock.WaitAsync();
            try
            {
                nowUtc = DateTime.UtcNow;
                if (effectiveProbeTtl > TimeSpan.Zero &&
                    _probeCache.TryGetValue(lockKey, out var recheckedProbe) &&
                    (nowUtc - recheckedProbe.ProbedAtUtc) < effectiveProbeTtl)
                {
                    currentWatermark = recheckedProbe.Watermark;
                }
                else
                {
                    try
                    {
                        currentWatermark = await probeWatermarkFunc();
                    }
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Probe failed for {LockKey}, using 2-minute throttled fallback watermark", lockKey);
                        currentWatermark = $"ERR_FALLBACK_{DateTime.UtcNow:yyyyMMdd_HHmm}";
                    }
                    _probeCache[lockKey] = new ProbeCacheEntry(currentWatermark, DateTime.UtcNow);
                }
            }
            finally
            {
                probeLock.Release();
            }

            // 3. Check if on-disk file already matches probed watermark
            if (File.Exists(finalPath))
            {
                if (_watermarkCache.TryGetValue(lockKey, out var cachedWatermark) && cachedWatermark == currentWatermark)
                {
                    var fileInfo = new FileInfo(finalPath);
                    return new SnapshotFileResult(finalPath, BuildSnapshotEtag(lockKey, currentWatermark), true, fileInfo.LastWriteTimeUtc);
                }

                if (File.Exists(watermarkMetaPath))
                {
                    var diskWatermark = await File.ReadAllTextAsync(watermarkMetaPath);
                    if (diskWatermark.Trim() == currentWatermark.Trim())
                    {
                        _watermarkCache[lockKey] = currentWatermark;
                        var fileInfo = new FileInfo(finalPath);
                        return new SnapshotFileResult(finalPath, BuildSnapshotEtag(lockKey, currentWatermark), true, fileInfo.LastWriteTimeUtc);
                    }
                }
            }

            // 4. Cache Miss or Dirty: Acquire Site Lock (protects against 50+ simultaneous rebuild stampede)
            var siteLock = _locks.GetOrAdd(lockKey, _ => new SemaphoreSlim(1, 1));
            await siteLock.WaitAsync();

            try
            {
                // Double-check after acquiring lock in case previous thread already rebuilt it
                if (File.Exists(finalPath) && _watermarkCache.TryGetValue(lockKey, out var recheckedWatermark) && recheckedWatermark == currentWatermark)
                {
                    var fileInfo = new FileInfo(finalPath);
                    return new SnapshotFileResult(finalPath, BuildSnapshotEtag(lockKey, currentWatermark), true, fileInfo.LastWriteTimeUtc);
                }

                _logger.LogInformation("Rebuilding snapshot {SnapshotName} for site {SiteCode} (Watermark: {Watermark})", snapshotName, normalizedSite, currentWatermark);

                var data = await queryDataFunc();

                var tempPath = Path.Combine(siteDir, $"{snapshotName}_{Guid.NewGuid():N}.tmp");
                var tempWatermarkPath = Path.Combine(siteDir, $"{snapshotName}_{Guid.NewGuid():N}.wm.tmp");

                // Write compressed JSON stream
                await using (var fs = new FileStream(tempPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
                await using (var gzip = new GZipStream(fs, CompressionLevel.Fastest))
                {
                    await JsonSerializer.SerializeAsync(gzip, data, SerializeOptions);
                }

                await File.WriteAllTextAsync(tempWatermarkPath, currentWatermark);

                // Atomic Swap: Windows NTFS guaranteed safe swap without file corruption
                File.Move(tempPath, finalPath, overwrite: true);
                File.Move(tempWatermarkPath, watermarkMetaPath, overwrite: true);

                _watermarkCache[lockKey] = currentWatermark;

                var finalInfo = new FileInfo(finalPath);
                return new SnapshotFileResult(finalPath, BuildSnapshotEtag(lockKey, currentWatermark), true, finalInfo.LastWriteTimeUtc);
            }
            finally
            {
                siteLock.Release();
            }
        }

        public async Task<CachedPayloadResult> GetOrUpdateCachedPayloadAsync<T>(
            string cacheKey,
            TimeSpan ttl,
            Func<Task<T>> queryDataFunc)
        {
            var nowUtc = DateTime.UtcNow;
            if (_payloadCache.TryGetValue(cacheKey, out var existing) && existing.ExpiresAtUtc > nowUtc)
            {
                return existing.Result;
            }

            var keyLock = _locks.GetOrAdd($"PAYLOAD::{cacheKey}", _ => new SemaphoreSlim(1, 1));
            await keyLock.WaitAsync();
            try
            {
                nowUtc = DateTime.UtcNow;
                if (_payloadCache.TryGetValue(cacheKey, out existing) && existing.ExpiresAtUtc > nowUtc)
                {
                    return existing.Result;
                }

                var data = await queryDataFunc();
                var jsonBytes = JsonSerializer.SerializeToUtf8Bytes(data, SerializeOptions);
                var gzipBytes = GzipCompress(jsonBytes);
                var etag = $"\"{ComputeShortSha256Hex(jsonBytes)}\"";
                var result = new CachedPayloadResult(gzipBytes, etag, DateTime.UtcNow);

                // Opportunistic sweep if cache grows large
                if (_payloadCache.Count > 500)
                {
                    foreach (var kv in _payloadCache)
                    {
                        if (kv.Value.ExpiresAtUtc <= nowUtc)
                        {
                            _payloadCache.TryRemove(kv.Key, out _);
                        }
                    }
                }

                _payloadCache[cacheKey] = new CachedPayloadEntry(result, DateTime.UtcNow.Add(ttl));
                return result;
            }
            finally
            {
                keyLock.Release();
            }
        }

        public async Task<CachedPayloadResult> GetOrUpdateLorryStockSliceAsync(
            SnapshotFileResult siteSnapshot,
            string targetSite,
            string schemaName,
            string assignedLorry,
            string? assignedWarehouse)
        {
            var cleanSite = (targetSite ?? string.Empty).Trim().ToUpperInvariant();
            var cleanSchema = string.IsNullOrWhiteSpace(schemaName) ? "INLDRYRUN" : schemaName.Trim().ToUpperInvariant();
            var cleanLorry = (assignedLorry ?? string.Empty).Trim().ToUpperInvariant();
            var cleanWrh = string.IsNullOrWhiteSpace(assignedWarehouse) ? cleanLorry : assignedWarehouse.Trim().ToUpperInvariant();

            // 1. Ensure the site-wide snapshot is parsed ONCE per site ETag (not once per device)
            if (!_lorryIndexByFilePath.TryGetValue(siteSnapshot.FilePath, out var index) ||
                !string.Equals(index.SiteSnapshotETag, siteSnapshot.ETag, StringComparison.Ordinal))
            {
                var idxLock = _locks.GetOrAdd($"LORRY_INDEX::{siteSnapshot.FilePath}", _ => new SemaphoreSlim(1, 1));
                await idxLock.WaitAsync();
                try
                {
                    if (!_lorryIndexByFilePath.TryGetValue(siteSnapshot.FilePath, out index) ||
                        !string.Equals(index.SiteSnapshotETag, siteSnapshot.ETag, StringComparison.Ordinal))
                    {
                        List<SalesInvoiceItemStockDto>? allItems;
                        await using (var fs = new FileStream(siteSnapshot.FilePath, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, useAsync: true))
                        await using (var gzip = new GZipStream(fs, CompressionMode.Decompress))
                        {
                            allItems = await JsonSerializer.DeserializeAsync<List<SalesInvoiceItemStockDto>>(gzip, DeserializeOptions);
                        }

                        index = new LorryStockIndex(
                            siteSnapshot.ETag,
                            siteSnapshot.FilePath,
                            siteSnapshot.LastModifiedUtc,
                            allItems ?? new List<SalesInvoiceItemStockDto>());
                        _lorryIndexByFilePath[siteSnapshot.FilePath] = index;
                    }
                }
                finally
                {
                    idxLock.Release();
                }
            }

            // 2. Return or build the pre-compressed slice for THIS lorry with a content-derived ETag
            var sliceKey = $"{cleanSite}|{cleanSchema}|{cleanLorry}|{cleanWrh}";
            return index.SliceCache.GetOrAdd(sliceKey, _ =>
            {
                var filtered = index.AllItems.Where(d =>
                {
                    if (!string.IsNullOrWhiteSpace(cleanSite) &&
                        !string.Equals(cleanSite, "ALL", StringComparison.OrdinalIgnoreCase) &&
                        !string.IsNullOrWhiteSpace(d.SiteCode) &&
                        !string.Equals(d.SiteCode.Trim(), cleanSite, StringComparison.OrdinalIgnoreCase))
                    {
                        return false;
                    }

                    var loc = (d.Location ?? string.Empty).Trim();
                    var wrh = (d.Warehouse ?? string.Empty).Trim();
                    return string.Equals(loc, cleanLorry, StringComparison.OrdinalIgnoreCase)
                        || string.Equals(wrh, cleanLorry, StringComparison.OrdinalIgnoreCase)
                        || string.Equals(loc, cleanWrh, StringComparison.OrdinalIgnoreCase)
                        || string.Equals(wrh, cleanWrh, StringComparison.OrdinalIgnoreCase);
                }).ToList();

                var jsonBytes = JsonSerializer.SerializeToUtf8Bytes(filtered, SerializeOptions);
                var gzipBytes = GzipCompress(jsonBytes);
                // Content-derived ETag: if another lorry sells stock, THIS lorry's ETag stays identical -> HTTP 304!
                var lorryEtag = $"\"{ComputeShortSha256Hex(jsonBytes)}_{cleanSchema}_{cleanLorry}\"";
                return new CachedPayloadResult(gzipBytes, lorryEtag, index.LastModifiedUtc);
            });
        }

        public Task PrewarmSiteSnapshotsAsync(string siteCode)
        {
            return Task.CompletedTask;
        }
    }
}
