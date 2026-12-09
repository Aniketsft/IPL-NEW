using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace EnterpriseAuth.Api.Core.Domain.Entities
{
    [Table("SalesEodZgasRuns")]
    public class SalesEodZgasRun
    {
        [Key]
        public Guid Id { get; set; } = Guid.NewGuid();

        /// <summary>
        /// Accounting EOD date in yyyyMMdd format.
        /// </summary>
        [Required]
        [MaxLength(8)]
        public string EodDate { get; set; } = string.Empty;

        /// <summary>
        /// Per-device lock scope key (registered tablet DeviceId).
        /// Unique together with EodDate.
        /// </summary>
        [Required]
        [MaxLength(255)]
        public string DeviceId { get; set; } = string.Empty;

        [MaxLength(50)]
        public string SiteCode { get; set; } = string.Empty;

        /// <summary>
        /// IN_PROGRESS | PARTIAL_FAILED | COMPLETED
        /// </summary>
        [Required]
        [MaxLength(30)]
        public string Status { get; set; } = "IN_PROGRESS";

        public int TotalBatches { get; set; }
        public int SucceededBatches { get; set; }
        public int FailedBatches { get; set; }
        public int TotalTransactions { get; set; }

        [Required]
        [MaxLength(200)]
        public string TriggeredBy { get; set; } = string.Empty;

        public DateTime StartedAtUtc { get; set; } = DateTime.UtcNow;
        public DateTime? CompletedAtUtc { get; set; }

        public string? ErrorSummary { get; set; }

        // ── EOD Single-Printout Lock & Authorized Reprint Audit ─────────────
        public bool HasPrinted { get; set; } = false;
        public int PrintCount { get; set; } = 0;
        public DateTime? PrintedAtUtc { get; set; }

        [MaxLength(200)]
        public string? PrintedBy { get; set; }

        [MaxLength(255)]
        public string? PrintedDeviceId { get; set; }

        public DateTime? LastReprintedAtUtc { get; set; }

        [MaxLength(200)]
        public string? LastReprintedBy { get; set; }

        public List<SalesEodZgasBatch> Batches { get; set; } = new();
    }

    [Table("SalesEodZgasBatches")]
    public class SalesEodZgasBatch
    {
        [Key]
        public Guid Id { get; set; } = Guid.NewGuid();

        [Required]
        public Guid RunId { get; set; }

        /// <summary>
        /// Unique grouping key within a run (e.g. INVOICE_RECEIPT|CGD|MUR|REC01|MCB92).
        /// </summary>
        [Required]
        [MaxLength(150)]
        public string GroupKey { get; set; } = string.Empty;

        /// <summary>
        /// INVOICE_RECEIPT | OPEN_INVOICE_COLLECTION | CREDIT_NOTE_REFUND
        /// </summary>
        [Required]
        [MaxLength(50)]
        public string TransactionType { get; set; } = string.Empty;

        [Required]
        [MaxLength(20)]
        public string EntryType { get; set; } = string.Empty;

        [Required]
        [MaxLength(20)]
        public string Journal { get; set; } = string.Empty;

        [Required]
        [MaxLength(20)]
        public string FinancialSite { get; set; } = string.Empty;

        [Required]
        [MaxLength(10)]
        public string Currency { get; set; } = string.Empty;

        public int TransactionCount { get; set; }

        [Column(TypeName = "decimal(18, 4)")]
        public decimal TotalAmount { get; set; }

        /// <summary>
        /// PENDING | SUCCESS | FAILED
        /// </summary>
        [Required]
        [MaxLength(20)]
        public string Status { get; set; } = "PENDING";

        [MaxLength(100)]
        public string? X3JournalDocId { get; set; }

        [MaxLength(100)]
        public string? SoapRequestNumber { get; set; }

        public string? ErrorMessage { get; set; }

        public DateTime? ProcessedAtUtc { get; set; }

        [ForeignKey(nameof(RunId))]
        public SalesEodZgasRun? Run { get; set; }
    }
}
