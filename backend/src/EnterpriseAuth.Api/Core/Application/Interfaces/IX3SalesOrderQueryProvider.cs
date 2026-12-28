using System.Collections.Generic;
using System.Threading.Tasks;
using EnterpriseAuth.Api.Core.Application.DTOs;

namespace EnterpriseAuth.Api.Core.Application.Interfaces
{
    public interface IX3SalesOrderQueryProvider
    {
        bool IsDeliveryBasedSite(string? site);
        Task<IEnumerable<SalesOrderHeaderDto>> FetchOrderHeadersAsync(string site);
        Task<IEnumerable<SalesOrderDetailDto>> FetchOrderDetailsAsync(string site);
    }
}
