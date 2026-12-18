using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations.Schema;
using System.Linq;
using System.Reflection;
using System.Text.Json;
using EnterpriseAuth.Api.Core.Application.DTOs;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

int passed = 0;
int failed = 0;

void RunTest(string name, Action test)
{
    try
    {
        test();
        Console.WriteLine($"[PASS] {name}");
        passed++;
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[FAIL] {name}: {ex.Message}");
        failed++;
    }
}

void AssertEqual<T>(T expected, T actual, string message)
{
    if (!EqualityComparer<T>.Default.Equals(expected, actual))
    {
        throw new Exception($"{message} (expected: {expected}, actual: {actual})");
    }
}

void AssertTrue(bool condition, string message)
{
    if (!condition) throw new Exception(message);
}

// 1. DTO defaults and JSON deserialization (camelCase from Flutter mobile client)
RunTest("ProductionScanDto defaults Pcs to 0 for backward compatibility with older APKs", () =>
{
    var legacyJson = """{"soNumber":"SO-100","itemCode":"SKU-1","lineNo":1,"scanAmountKg":2.5}""";
    var dto = JsonSerializer.Deserialize<ProductionScanDto>(
        legacyJson,
        new JsonSerializerOptions { PropertyNameCaseInsensitive = true });

    AssertTrue(dto != null, "DTO should deserialize");
    AssertEqual(0, dto!.Pcs, "Legacy payload without pcs must default to 0");
});

RunTest("ProductionScanDto deserializes pcs from Flutter Sync/push JSON payload", () =>
{
    var json = """{"soNumber":"SO-100","itemCode":"SKU-1","lineNo":1,"scanAmountKg":2.5,"pcs":7,"syncId":"sync-1"}""";
    var dto = JsonSerializer.Deserialize<ProductionScanDto>(
        json,
        new JsonSerializerOptions { PropertyNameCaseInsensitive = true });

    AssertTrue(dto != null, "DTO should deserialize");
    AssertEqual(7, dto!.Pcs, "Pcs must match incoming JSON field");
    AssertEqual(2.5m, dto.ScanAmountKg, "ScanAmountKg must remain unaffected");
});

// 2. EF Core Entity & Column Attribute Verification
RunTest("ProductionScanTransaction defines Pcs column mapped to [Pcs] with default 0", () =>
{
    var tx = new ProductionScanTransaction();
    AssertEqual(0, tx.Pcs, "Default Pcs on ProductionScanTransaction should be 0");

    var prop = typeof(ProductionScanTransaction).GetProperty(nameof(ProductionScanTransaction.Pcs));
    AssertTrue(prop != null, "Pcs property must exist on ProductionScanTransaction");
    var colAttr = prop!.GetCustomAttribute<ColumnAttribute>();
    AssertEqual("Pcs", colAttr?.Name, "Column attribute should map to Pcs");
});

RunTest("ProductionLineState defines TotalPcs column mapped to [TotalPcs] with default 0", () =>
{
    var state = new ProductionLineState();
    AssertEqual(0, state.TotalPcs, "Default TotalPcs on ProductionLineState should be 0");

    var prop = typeof(ProductionLineState).GetProperty(nameof(ProductionLineState.TotalPcs));
    AssertTrue(prop != null, "TotalPcs property must exist on ProductionLineState");
    var colAttr = prop!.GetCustomAttribute<ColumnAttribute>();
    AssertEqual("TotalPcs", colAttr?.Name, "Column attribute should map to TotalPcs");
});

// 3. EF Core ScanProductionDbContext Model Metadata Verification
RunTest("ScanProductionDbContext EF Core model maps ProductionScanTransactions.Pcs and ProductionLineStates.TotalPcs", () =>
{
    var options = new DbContextOptionsBuilder<ScanProductionDbContext>()
        .UseSqlServer("Server=(localdb)\\mssqllocaldb;Database=HipoUnitTest;")
        .Options;

    using var context = new ScanProductionDbContext(options);

    var txEntity = context.Model.FindEntityType(typeof(ProductionScanTransaction));
    AssertTrue(txEntity != null, "ProductionScanTransaction must be in DbContext model");
    var pcsProp = txEntity!.FindProperty(nameof(ProductionScanTransaction.Pcs));
    AssertTrue(pcsProp != null, "Pcs property must be mapped in EF Core model");
    AssertEqual(typeof(int), pcsProp!.ClrType, "Pcs CLR type must be int");
    AssertEqual("Pcs", pcsProp.GetColumnName(), "Mapped MSSQL column name must be Pcs");

    var stateEntity = context.Model.FindEntityType(typeof(ProductionLineState));
    AssertTrue(stateEntity != null, "ProductionLineState must be in DbContext model");
    var totalPcsProp = stateEntity!.FindProperty(nameof(ProductionLineState.TotalPcs));
    AssertTrue(totalPcsProp != null, "TotalPcs property must be mapped in EF Core model");
    AssertEqual(typeof(int), totalPcsProp!.ClrType, "TotalPcs CLR type must be int");
    AssertEqual("TotalPcs", totalPcsProp.GetColumnName(), "Mapped MSSQL column name must be TotalPcs");
});

// 4. Option A Multiplier Batch Aggregation & Status Filtering Logic
RunTest("Option A: 5 multiplied scan rows with Pcs = 1 aggregate to TotalPcs = 5 and ignore non-approved/duplicate scans", () =>
{
    var incomingBatch = new List<ProductionScanDto>
    {
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 1, ItemStatus = "A", SyncId = "m-1" },
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 1, ItemStatus = "A", SyncId = "m-2" },
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 1, ItemStatus = "A", SyncId = "m-3" },
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 1, ItemStatus = "A", SyncId = "m-4" },
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 1, ItemStatus = "A", SyncId = "m-5" },
        // Duplicate SyncId (should be skipped by idempotency)
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 1, ItemStatus = "A", SyncId = "m-5" },
        // Quality hold scan (should not inflate Approved TotalPcs)
        new() { SoNumber = "SO-1", ItemCode = "ITEM-1", ScanAmountKg = 1.5m, Pcs = 2, ItemStatus = "Q", SyncId = "q-1" },
    };

    var seenSyncIds = new HashSet<string>();
    var state = new ProductionLineState();
    var persistedTransactions = new List<ProductionScanTransaction>();

    foreach (var scanDto in incomingBatch)
    {
        if (!seenSyncIds.Add(scanDto.SyncId!)) continue;

        persistedTransactions.Add(new ProductionScanTransaction
        {
            ScanAmountKg = scanDto.ScanAmountKg,
            Pcs = scanDto.Pcs,
            ItemStatus = scanDto.ItemStatus,
            SyncId = scanDto.SyncId!
        });

        if (string.IsNullOrEmpty(scanDto.ItemStatus) || scanDto.ItemStatus == "A")
        {
            state.TotalPcs += scanDto.Pcs;
        }
    }

    AssertEqual(6, persistedTransactions.Count, "Duplicate SyncId must be ignored (5 approved + 1 QC = 6)");
    AssertEqual(5, state.TotalPcs, "Option A approved TotalPcs across 5 multiplied rows must equal 5");
});

Console.WriteLine($"\nSummary: {passed} passed, {failed} failed.");
return failed > 0 ? 1 : 0;
