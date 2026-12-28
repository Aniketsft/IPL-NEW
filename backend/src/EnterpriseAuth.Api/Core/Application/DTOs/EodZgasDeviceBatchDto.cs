using System.Collections.Generic;

namespace EnterpriseAuth.Api.Core.Application.DTOs
{
    public class EodZgasDeviceSubmitRequestDto
    {
        public string? EodDate { get; set; }
        public string? DeviceId { get; set; }
        public List<EodZgasDeviceBatchDto> Batches { get; set; } = new();
    }

    public class EodZgasDeviceBatchDto
    {
        public string TransactionType { get; set; } = string.Empty; // INVOICE_RECEIPT | OPEN_INVOICE_COLLECTION | CREDIT_NOTE_REFUND
        public string? FinancialSite { get; set; }
        public string Currency { get; set; } = "MUR";
        public string? ClientBatchKey { get; set; }
        public List<EodZgasDeviceLineDto> Lines { get; set; } = new();
    }

    public class EodZgasDeviceLineDto
    {
        public string SourceTable { get; set; } = string.Empty; // SI_PAYMENT | CREDIT_NOTE_REFUND | OPEN_INVOICE_PAYMENT
        public string LocalPaymentId { get; set; } = string.Empty;
        public string DocumentType { get; set; } = string.Empty; // INVOICE | CREDIT_NOTE | OPEN_INVOICE_COLLECTION
        public string DocumentId { get; set; } = string.Empty;
        public string? X3InvoiceDocumentId { get; set; }
        public string CustomerCode { get; set; } = string.Empty;
        public string? CustomerName { get; set; }
        public string PaymentMethod { get; set; } = string.Empty;
        public decimal Amount { get; set; }
        public string? ChequeNumber { get; set; }
        public string? QrTransactionRef { get; set; }
    }
}
