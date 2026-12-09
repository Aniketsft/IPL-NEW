using System.Collections.Generic;
using System.Threading.Tasks;
using EnterpriseAuth.Api.Core.Application.DTOs;
using EnterpriseAuth.Api.Core.Domain.Entities;

namespace EnterpriseAuth.Api.Core.Application.Interfaces
{
    public interface ISageX3SoapService
    {
        /// <summary>
        /// Imports a single Sales Order (with multiple lines) into Sage X3 via AOWSIMPORT.
        /// </summary>
        Task<X3ImportResult> ImportSalesOrderAsync(string soNumber, List<Staging> records);

        /// <summary>
        /// Processes all pending records in the Staging table, grouped by SO Number.
        /// </summary>
        Task<EndOfDayResult> ProcessEndOfDayAsync();

        /// <summary>
        /// Processes all pending Production EOD records in the StagingEod table.
        /// </summary>
        Task<EndOfDayResult> ProcessProductionEodAsync();

        /// <summary>
        /// Imports a single Sales Invoice (Header + Lines) into Sage X3 via AOWSIMPORT using the ZSIHWEBA template.
        /// </summary>
        Task<X3ImportResult> ImportSalesInvoiceAsync(StagingSalesInvoiceHeader invoice);

        /// <summary>
        /// Imports a single Credit Note (Header + Lines) into Sage X3 via AOWSIMPORT using the ZSCRWEB template.
        /// </summary>
        Task<X3ImportResult> ImportCreditNoteAsync(StagingSalesInvoiceHeader creditNote);

        /// <summary>
        /// Legacy fallback for StagingCreditNoteHeader.
        /// </summary>
        Task<X3ImportResult> ImportCreditNoteAsync(StagingCreditNoteHeader creditNote);

        /// <summary>
        /// Imports and allocates payments or cash refunds into Sage X3 via AOWSIMPORT using the ZPAYWEBA template.
        /// </summary>
        Task<X3ImportResult> ImportPaymentAsync(List<StagingSalesInvoicePayment> payments);

        /// <summary>
        /// Imports a Miscellaneous Stock Receipt into Sage X3 via AOWSIMPORT using the ZSMRWEBA template.
        /// Physically intakes returned stock into inventory with distinct 'A' (Active) and 'Q' (Quarantine) status routing.
        /// </summary>
        Task<X3ImportResult> ImportMiscReceiptAsync(StagingSalesInvoiceHeader header, List<StagingSalesInvoiceLine> lines);

        /// <summary>
        /// Strictly resolves the Financial Site (FCY) for a site code without silent fallbacks.
        /// Throws InvalidOperationException if the site is empty, ALL, or unrecognized in Sage X3 FACILITY.
        /// </summary>
        Task<string> ResolveStrictFinancialSiteAsync(string? rawSite);

        /// <summary>
        /// Imports one multi-line General Ledger accounting voucher into Sage X3 via AOWSIMPORT using the ZGAS template.
        /// Uses Option A (1 summary Cash/Bank GL offset line per GL account + N individual Customer AR lines) with strict zero-fallback validation.
        /// </summary>
        Task<X3ImportResult> ImportAccountingEntryBatchZgasAsync(ZgasBatchRequest batchRequest);
    }
}
