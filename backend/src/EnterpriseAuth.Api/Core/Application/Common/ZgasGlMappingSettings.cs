using System;
using System.Collections.Generic;

namespace EnterpriseAuth.Api.Core.Application.Common
{
    public class ZgasGlMappingSettings
    {
        public int LedgerType { get; set; }
        public string CustomerCollectiveCode { get; set; } = string.Empty;
        public string CustomerControlAccount { get; set; } = string.Empty;
        public Dictionary<string, ZgasTransactionTypeConfig> TransactionTypes { get; set; } =
            new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, ZgasMethodAccountConfig> MethodAccounts { get; set; } =
            new(StringComparer.OrdinalIgnoreCase);
    }

    public class ZgasTransactionTypeConfig
    {
        public string EntryType { get; set; } = string.Empty;
        public string Journal { get; set; } = string.Empty;
    }

    public class ZgasMethodAccountConfig
    {
        public string Account { get; set; } = string.Empty;
        public string Journal { get; set; } = string.Empty;
    }
}
