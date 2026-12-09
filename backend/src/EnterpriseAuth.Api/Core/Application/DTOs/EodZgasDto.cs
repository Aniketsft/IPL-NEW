using System;
using System.Collections.Generic;

namespace EnterpriseAuth.Api.Core.Application.DTOs
{
    public class ZgasBatchLineItem
    {
        public int PaymentId { get; set; }
        public string DocumentId { get; set; } = string.Empty;
        public string? X3InvoiceDocumentId { get; set; }
        public string CustomerCode { get; set; } = string.Empty;
        public string? CustomerName { get; set; }
        public string PaymentMethod { get; set; } = string.Empty;
        public string NormalizedMethod { get; set; } = string.Empty;
        public string MethodGlAccount { get; set; } = string.Empty;
        public decimal Amount { get; set; }
        public string? ChequeNumber { get; set; }
        public string? QrTransactionRef { get; set; }
    }

    public class ZgasBatchRequest
    {
        public string GroupKey { get; set; } = string.Empty;
        public string TransactionType { get; set; } = string.Empty; // INVOICE_RECEIPT | OPEN_INVOICE_COLLECTION | CREDIT_NOTE_REFUND
        public string EntryType { get; set; } = string.Empty;
        public string Journal { get; set; } = string.Empty;
        public string FinancialSite { get; set; } = string.Empty;
        public string Currency { get; set; } = string.Empty;
        public string AccountingDate { get; set; } = string.Empty; // yyyyMMdd
        public List<ZgasBatchLineItem> Lines { get; set; } = new();
    }

    public class EodZgasRunRequestDto
    {
        /// <summary>
        /// Optional yyyyMMdd date; defaults to today's server local date if omitted.
        /// </summary>
        public string? EodDate { get; set; }
        public string? DeviceId { get; set; }
    }

    public class EodZgasMarkPrintedRequestDto
    {
        public string? EodDate { get; set; }
        public string? DeviceId { get; set; }
        public bool IsReprint { get; set; } = false;
    }
}
