using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Core.Domain.Interfaces;

namespace EnterpriseAuth.Api.Infrastructure.Persistence
{
    public class EfUserRepository : IUserRepository
    {
        private readonly ApplicationDbContext _context;
        private readonly IMemoryCache? _cache;

        public EfUserRepository(ApplicationDbContext context, IMemoryCache? cache = null)
        {
            _context = context;
            _cache = cache;
        }

        public async Task<User?> GetByIdAsync(Guid id)
        {
            return await _context.Users
                .Include(u => u.Roles)
                .ThenInclude(r => r.Permissions)
                .Include(u => u.Permissions)
                .AsSplitQuery()
                .FirstOrDefaultAsync(u => u.Id == id);
        }

        public async Task<User?> GetByEmailAsync(string email)
        {
            return await _context.Users
                .AsNoTracking()
                .Include(u => u.Roles)
                .ThenInclude(r => r.Permissions)
                .Include(u => u.Permissions)
                .AsSplitQuery()
                .FirstOrDefaultAsync(u => u.Email == email);
        }

        public async Task<User?> GetByUsernameAsync(string username)
        {
            var normalized = username.Trim().ToLower();
            return await _context.Users
                .AsNoTracking()
                .Include(u => u.Roles)
                .ThenInclude(r => r.Permissions)
                .Include(u => u.Permissions)
                .AsSplitQuery()
                .FirstOrDefaultAsync(u => u.Username.ToLower() == normalized);
        }

        public async Task<IEnumerable<User>> GetAllAsync()
        {
            return await _context.Users
                .AsNoTracking()
                .Include(u => u.Roles)
                .ThenInclude(r => r.Permissions)
                .Include(u => u.Permissions)
                .AsSplitQuery()
                .ToListAsync();
        }

        public async Task AddAsync(User user)
        {
            await _context.Users.AddAsync(user);
            await _context.SaveChangesAsync();
        }

        public async Task UpdateAsync(User user)
        {
            user.TokenVersion = Guid.NewGuid(); // Invalidate token on update
            _context.Users.Update(user);
            await _context.SaveChangesAsync();
            _cache?.Remove($"token_ver_{user.Id}");
        }

        public async Task DeleteAsync(Guid id)
        {
            var user = await _context.Users.FindAsync(id);
            if (user != null)
            {
                _context.Users.Remove(user);
                await _context.SaveChangesAsync();
                _cache?.Remove($"token_ver_{id}");
            }
        }
    }
}
