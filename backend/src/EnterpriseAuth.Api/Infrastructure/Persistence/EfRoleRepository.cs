using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Core.Domain.Interfaces;

namespace EnterpriseAuth.Api.Infrastructure.Persistence
{
    public class EfRoleRepository : IRoleRepository
    {
        private readonly ApplicationDbContext _context;
        private readonly IMemoryCache? _cache;

        public EfRoleRepository(ApplicationDbContext context, IMemoryCache? cache = null)
        {
            _context = context;
            _cache = cache;
        }

        public async Task<Role?> GetByIdAsync(Guid id)
        {
            return await _context.Roles
                .Include(r => r.Permissions)
                .FirstOrDefaultAsync(r => r.Id == id);
        }

        public async Task<Role?> GetByNameAsync(string name)
        {
            return await _context.Roles
                .AsNoTracking()
                .Include(r => r.Permissions)
                .FirstOrDefaultAsync(r => r.Name == name);
        }

        public async Task<IEnumerable<Role>> GetAllAsync()
        {
            return await _context.Roles
                .AsNoTracking()
                .Include(r => r.Permissions)
                .ToListAsync();
        }

        public async Task AddAsync(Role role)
        {
            await _context.Roles.AddAsync(role);
            await _context.SaveChangesAsync();
        }

        public async Task UpdateAsync(Role role)
        {
            _context.Roles.Update(role);

            // Invalidate tokens for all users associated with this role
            var usersInRole = await _context.Users
                .Where(u => u.Roles.Any(r => r.Id == role.Id))
                .ToListAsync();

            foreach (var user in usersInRole)
            {
                user.TokenVersion = Guid.NewGuid();
            }

            await _context.SaveChangesAsync();

            foreach (var user in usersInRole)
            {
                _cache?.Remove($"token_ver_{user.Id}");
            }
        }

        public async Task DeleteAsync(Guid id)
        {
            var role = await _context.Roles.FindAsync(id);
            if (role != null)
            {
                _context.Roles.Remove(role);
                await _context.SaveChangesAsync();
            }
        }
    }
}
