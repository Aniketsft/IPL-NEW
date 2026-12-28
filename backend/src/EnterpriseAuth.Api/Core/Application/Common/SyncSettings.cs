namespace EnterpriseAuth.Api.Core.Application.Common;

public class SyncSettings
{
    public int SyncWindowDays { get; set; } = 7;
    public string X3DatabaseName { get; set; } = "x3";
    public string X3SchemaName { get; set; } = "INLDRYRUN";
    public string AppDatabaseName { get; set; } = "Hipo";
    /// <summary>
    /// X3 company code used to filter SPRICCONF by PLICPY_0 (e.g. "INL").
    /// Matches the X3 UAT spec: WHERE PLICPY_0 = 'INL' AND PLIENAFLG_0 = 2
    /// </summary>
    public string X3CompanyCode { get; set; } = "INL";

    /// <summary>
    /// Sites whose sales orders are populated from the shipment/consolidation query
    /// (ZCONSORDERS + SDELIVERYD/SDELIVERY joined to the original SORDER) rather than SORDER directly.
    /// </summary>
    public string[] DeliveryBasedOrderSites { get; set; } = new[] { "POD", "PTT" };
}
