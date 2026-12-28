using Microsoft.EntityFrameworkCore;
using EnterpriseAuth.Api.Core.Domain.Entities;

namespace EnterpriseAuth.Api.Infrastructure.Persistence
{
    public class ScanProductionDbContext : DbContext
    {
        public ScanProductionDbContext(DbContextOptions<ScanProductionDbContext> options) : base(options) { }

        // --- ENTERPRISE TABLES ---
        public DbSet<SalesOrder> SalesOrders { get; set; }
        public DbSet<SalesOrderLine> SalesOrderLines { get; set; }
        public DbSet<ProductionScanTransaction> ProductionScanTransactions { get; set; }
        public DbSet<ProductionLineState> ProductionLineStates { get; set; }
        public DbSet<StagingEod> StagingEodRecords { get; set; }

        // --- TRANSACTION / STATUS TABLES (Kept Separately) ---
        public DbSet<OrderShipmentStatus> OrderShipmentStatuses { get; set; }
        public DbSet<OrderStatusHistory> OrderStatusHistories { get; set; }

        // --- EXCESS / BULK POOL ---
        public DbSet<Excess> Excesses { get; set; }

        // --- AUDIT ---
        public DbSet<AuditLog> AuditLogs { get; set; }
        public DbSet<LabelAudit> LabelAudits { get; set; }
        public DbSet<GlobalSetting> GlobalSettings { get; set; }
        public DbSet<Staging> StagingRecords { get; set; }
        public DbSet<X3SoapAudit> X3SoapAudits { get; set; }
        public DbSet<EodProcessAudit> EodProcessAudits { get; set; }
        public DbSet<DeviceLocation> DeviceLocations { get; set; }
        public DbSet<DevicePermission> DevicePermissions { get; set; }
        public DbSet<HepFiscalInvoice> HepFiscalInvoices { get; set; }
        public DbSet<HepFiscalFailureLog> HepFiscalFailureLogs { get; set; }

        // --- SALES INVOICE STAGING ---
        public DbSet<StagingSalesInvoiceHeader> StagingSalesInvoiceHeaders { get; set; }
        public DbSet<StagingSalesInvoiceLine> StagingSalesInvoiceLines { get; set; }
        public DbSet<StagingSalesInvoicePayment> StagingSalesInvoicePayments { get; set; }

        // --- CREDIT NOTE STAGING ---
        public DbSet<StagingCreditNoteHeader> StagingCreditNoteHeaders { get; set; }
        public DbSet<StagingCreditNoteLine> StagingCreditNoteLines { get; set; }
        public DbSet<StagingCreditNoteRefund> StagingCreditNoteRefunds { get; set; }

        // --- EOD ZGAS ACCOUNTING RUNS ---
        public DbSet<SalesEodZgasRun> SalesEodZgasRuns { get; set; }
        public DbSet<SalesEodZgasBatch> SalesEodZgasBatches { get; set; }

        protected override void OnModelCreating(ModelBuilder modelBuilder)
        {
            base.OnModelCreating(modelBuilder);
            
            // SalesOrders
            modelBuilder.Entity<SalesOrder>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => e.SourceOrderId).IsUnique();
                entity.HasIndex(e => new { e.SourceSystem, e.Status, e.IsArchived });
            });

            // SalesOrderLines
            modelBuilder.Entity<SalesOrderLine>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.OrderedQuantity).HasPrecision(18, 5);
                entity.HasIndex(e => new { e.SalesOrderId, e.ItemCode });
                
                entity.HasOne(d => d.Order)
                    .WithMany(p => p.Lines)
                    .HasForeignKey(d => d.SalesOrderId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // ProductionScanTransactions
            modelBuilder.Entity<ProductionScanTransaction>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.ScanAmountKg).HasPrecision(18, 5);
                entity.HasIndex(e => e.SyncId).IsUnique();
                entity.HasIndex(e => new { e.SalesOrderLineId, e.IsDeleted, e.IsArchived });
            });

            // ProductionLineStates
            modelBuilder.Entity<ProductionLineState>(entity =>
            {
                entity.HasKey(e => e.SalesOrderLineId);
                entity.Property(e => e.TotalManufacturedQty).HasPrecision(18, 5);
                entity.Property(e => e.TotalPreparedQty).HasPrecision(18, 5);
                entity.Property(e => e.TotalValidatedQty).HasPrecision(18, 5);
                
                entity.HasOne(d => d.OrderLine)
                    .WithOne()
                    .HasForeignKey<ProductionLineState>(d => d.SalesOrderLineId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // OrderShipmentStatus (Kept as separate table)
            modelBuilder.Entity<OrderShipmentStatus>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => e.SoNumber)
                    .IsUnique()
                    .HasDatabaseName("UQ_OrderShipmentStatus_SoNumber");
            });

            // OrderStatusHistory (Kept as separate table)
            modelBuilder.Entity<OrderStatusHistory>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => e.SoNumber)
                    .HasDatabaseName("IX_OrderStatusHistory_SoNumber");
            });

            // Excess (Bulk Pool Tracking)
            modelBuilder.Entity<Excess>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.TotalManufacturedQuantity).HasPrecision(18, 5);
                entity.Property(e => e.AllocatedQuantity).HasPrecision(18, 5);
                entity.Property(e => e.RemainingExcess).HasPrecision(18, 5);
                entity.HasIndex(e => new { e.SourceBulkSoNumber, e.ItemCode })
                    .IsUnique()
                    .HasDatabaseName("UQ_Excess_BulkSO_Item");
                entity.HasIndex(e => new { e.DeliveryDate, e.ItemCode })
                    .HasDatabaseName("IX_Excess_Date_Item");
            });

            // AuditLogs
            modelBuilder.Entity<AuditLog>(entity =>
            {
                entity.HasIndex(e => new { e.EntityName, e.EntityIdString })
                    .HasDatabaseName("IX_AuditLogs_EntityLookup");
            });

            // LabelAudits
            modelBuilder.Entity<LabelAudit>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => e.LabelId).IsUnique();
                entity.Property(e => e.TotalWeight).HasPrecision(18, 5);
            });

            // GlobalSettings
            modelBuilder.Entity<GlobalSetting>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.UpdatedAt).HasDefaultValueSql("GETUTCDATE()");
            });

            // Staging
            modelBuilder.Entity<Staging>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.ZQTY_0).HasPrecision(18, 5);
                entity.HasIndex(e => e.ZSOHNUM_0);
                
                // Optimized index for EOD processing
                entity.HasIndex(e => new { e.IsProcessed, e.ZSOHNUM_0 })
                      .HasDatabaseName("IX_Staging_EOD_Processing");
            });

            // StagingEod
            modelBuilder.Entity<StagingEod>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.TotalManufacturedQuantity).HasPrecision(18, 5);
                entity.Property(e => e.EaQuantity).HasPrecision(18, 5);
                entity.HasIndex(e => e.WorkOrderNumber);
                entity.HasIndex(e => new { e.IsProcessed, e.WorkOrderNumber })
                      .HasDatabaseName("IX_StagingEod_IsProcessed_WorkOrder");
            });

            // StagingSalesInvoiceHeader
            modelBuilder.Entity<StagingSalesInvoiceHeader>(entity =>
            {
                entity.HasKey(e => e.InvoiceId);
                entity.Ignore(e => e.Payments);
                
                entity.HasMany(e => e.Lines)
                      .WithOne(e => e.Header)
                      .HasForeignKey(e => e.InvoiceId)
                      .OnDelete(DeleteBehavior.Cascade);
            });

            // StagingSalesInvoiceLine
            modelBuilder.Entity<StagingSalesInvoiceLine>(entity =>
            {
                entity.HasKey(e => e.LineId);
            });

            // StagingSalesInvoicePayment
            modelBuilder.Entity<StagingSalesInvoicePayment>(entity =>
            {
                entity.HasKey(e => e.PaymentId);
                entity.Property(e => e.Amount).HasPrecision(18, 4);
                entity.Ignore(e => e.Header);
                entity.Ignore(e => e.InvoiceId);
                entity.HasIndex(e => new { e.DocumentType, e.DocumentId });
                entity.HasIndex(e => e.IsProcessedByX3);
            });

            // StagingCreditNoteHeader
            modelBuilder.Entity<StagingCreditNoteHeader>(entity =>
            {
                entity.HasKey(e => e.CreditNoteId);
                
                entity.HasMany(e => e.Lines)
                      .WithOne(e => e.Header)
                      .HasForeignKey(e => e.CreditNoteId)
                      .OnDelete(DeleteBehavior.Cascade);

                entity.HasMany(e => e.Refunds)
                      .WithOne(e => e.Header)
                      .HasForeignKey(e => e.CreditNoteId)
                      .OnDelete(DeleteBehavior.Cascade);
            });

            // StagingCreditNoteLine
            modelBuilder.Entity<StagingCreditNoteLine>(entity =>
            {
                entity.HasKey(e => e.LineId);
            });

            // StagingCreditNoteRefund
            modelBuilder.Entity<StagingCreditNoteRefund>(entity =>
            {
                entity.HasKey(e => e.RefundId);
            });

            // DevicePermissions (Extensible per-device admin flags)
            modelBuilder.Entity<DevicePermission>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.DeviceId, e.PermissionKey })
                    .IsUnique()
                    .HasDatabaseName("UQ_DevicePermissions_Device_Key");
                entity.HasOne(e => e.Device)
                    .WithMany()
                    .HasForeignKey(e => e.DeviceId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // HepFiscalInvoices (Success-only fiscalisation table)
            modelBuilder.Entity<HepFiscalInvoice>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => e.DocumentNo)
                    .IsUnique()
                    .HasDatabaseName("UQ_HepFiscalInvoices_DocumentNo");
                entity.HasIndex(e => new { e.IsFiscalised, e.X3Synced })
                    .HasDatabaseName("IX_HepFiscalInvoices_Gate_X3Sync");
                entity.Property(e => e.TotalAmtWoVatCur).HasPrecision(18, 4);
                entity.Property(e => e.TotalAmtWoVatMur).HasPrecision(18, 4);
                entity.Property(e => e.TotalVatAmount).HasPrecision(18, 4);
                entity.Property(e => e.InvoiceTotal).HasPrecision(18, 4);
                entity.Property(e => e.DiscountTotal).HasPrecision(18, 4);
                entity.Property(e => e.TotalAmountPaid).HasPrecision(18, 4);
            });

            // HepFiscalFailureLogs (Failure troubleshooting table)
            modelBuilder.Entity<HepFiscalFailureLog>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.DocumentNo, e.CreatedAt })
                    .HasDatabaseName("IX_HepFiscalFailureLogs_Doc_Created");
            });

            // SalesEodZgasRuns (Per-device once-per-day EOD ZGAS + Print Lock)
            modelBuilder.Entity<SalesEodZgasRun>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.EodDate, e.DeviceId })
                    .IsUnique()
                    .HasDatabaseName("UQ_SalesEodZgasRuns_Date_Device");
                entity.HasMany(e => e.Batches)
                    .WithOne(b => b.Run)
                    .HasForeignKey(b => b.RunId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // SalesEodZgasBatches (1 batch = 1 multi-line ZGAS SOAP per transaction type)
            modelBuilder.Entity<SalesEodZgasBatch>(entity =>
            {
                entity.HasKey(e => e.Id);
                entity.Property(e => e.TotalAmount).HasPrecision(18, 4);
                entity.HasIndex(e => new { e.RunId, e.GroupKey })
                    .IsUnique()
                    .HasDatabaseName("UQ_SalesEodZgasBatches_Run_Group");
            });
        }
    }
}
