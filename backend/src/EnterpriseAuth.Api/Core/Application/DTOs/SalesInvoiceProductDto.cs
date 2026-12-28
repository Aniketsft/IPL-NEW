using System;

namespace EnterpriseAuth.Api.Core.Application.DTOs
{
    public class SalesInvoiceProductDto
    {
        public string Sku { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public double StockQty { get; set; }
        public string Warehouse { get; set; } = string.Empty;
        public string SalesUnit { get; set; } = string.Empty;
        public string StockStatus { get; set; } = "A";
        public DateTime? ExpiryDate { get; set; }
        public bool IsExpired { get; set; }
    }
}
