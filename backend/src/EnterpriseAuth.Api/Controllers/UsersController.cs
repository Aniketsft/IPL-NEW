using Microsoft.AspNetCore.Mvc;
using EnterpriseAuth.Api.Core.Domain.Entities;
using EnterpriseAuth.Api.Core.Domain.Interfaces;
using EnterpriseAuth.Api.Core.Application.DTOs;
using Microsoft.EntityFrameworkCore;
using EnterpriseAuth.Api.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;

namespace EnterpriseAuth.Api.Controllers
{
    [Authorize]
    [ApiController]
    [Route("api/[controller]")]
    public class UsersController : ControllerBase
    {
        private readonly IUserRepository _userRepository;
        private readonly IPasswordHasher _passwordHasher;
        private readonly ApplicationDbContext _context;

        public UsersController(IUserRepository userRepository, IPasswordHasher passwordHasher, ApplicationDbContext context)
        {
            _userRepository = userRepository;
            _passwordHasher = passwordHasher;
            _context = context;
        }

        [HttpGet]
        public async Task<IActionResult> GetAll()
        {
            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;
            
            var users = await _userRepository.GetAllAsync();
            
            if (!string.IsNullOrEmpty(currentUserSiteCode) && !string.Equals(currentUserSiteCode, "ALL", StringComparison.OrdinalIgnoreCase) && !CanSetSiteCode())
            {
                users = users.Where(u => u.SiteCode == currentUserSiteCode);
            }
            
            var dtos = users.Select(u => new UserDto
            {
                Id = u.Id,
                Username = u.Username,
                Email = u.Email,
                IsActive = u.IsActive,
                SiteCode = u.SiteCode,
                RoleId = u.Roles.FirstOrDefault()?.Id,
                Permissions = u.Roles.SelectMany(r => r.Permissions).Concat(u.Permissions).Select(p => p.Name).Distinct().ToList()
            });
            return Ok(dtos);
        }

        [HttpGet("{id}")]
        public async Task<IActionResult> GetById(Guid id)
        {
            var user = await _userRepository.GetByIdAsync(id);
            if (user == null) return NotFound();
            
            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;
            if (!IsSiteAuthorized(user.SiteCode))
            {
                return Forbid();
            }
            
            var dto = new UserDto
            {
                Id = user.Id,
                Username = user.Username,
                Email = user.Email,
                IsActive = user.IsActive,
                SiteCode = user.SiteCode,
                RoleId = user.Roles.FirstOrDefault()?.Id,
                Permissions = user.Roles.SelectMany(r => r.Permissions).Concat(user.Permissions).Select(p => p.Name).Distinct().ToList()
            };
            return Ok(dto);
        }

        private Guid? GetCurrentUserId()
        {
            var sub = User.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)?.Value
                      ?? User.FindFirst("sub")?.Value;
            return Guid.TryParse(sub, out var id) ? id : null;
        }

        private bool IsSiteAuthorized(string? targetSiteCode)
        {
            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;
            if (string.IsNullOrEmpty(currentUserSiteCode) || 
                string.Equals(currentUserSiteCode, "ALL", StringComparison.OrdinalIgnoreCase) || 
                CanSetSiteCode())
            {
                return true;
            }
            return string.Equals(currentUserSiteCode, targetSiteCode, StringComparison.OrdinalIgnoreCase);
        }

        private bool CanSetSiteCode()
        {
            return User.HasClaim("permission", "administration.user_management.set_site");
        }

        [Authorize(Roles = "Admin,SuperAdmin")]
        [HttpPost]
        public async Task<IActionResult> Create([FromBody] UserCreateRequest request)
        {
            var passwordHash = _passwordHasher.HashPassword(request.Password, out string salt);
            
            var canSetSite = CanSetSiteCode();
            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;

            string? assignedSiteCode;
            if (canSetSite)
            {
                assignedSiteCode = request.SiteCode;
            }
            else
            {
                if (!string.IsNullOrEmpty(request.SiteCode) && !string.Equals(request.SiteCode, currentUserSiteCode, StringComparison.OrdinalIgnoreCase))
                {
                    return StatusCode(403, "Only the authorized administrator can assign or change site codes.");
                }
                assignedSiteCode = currentUserSiteCode;
            }
            
            var user = new User
            {
                Id = Guid.NewGuid(),
                Username = request.Username,
                Email = request.Email,
                PasswordHash = passwordHash,
                Salt = salt,
                IsActive = true,
                SiteCode = assignedSiteCode,
                CreatedAt = DateTime.UtcNow
            };

            // Assign standard role if RoleId is provided
            if (request.RoleId.HasValue && request.RoleId.Value != Guid.Empty)
            {
                var standardRole = await _context.Roles.FindAsync(request.RoleId.Value);
                if (standardRole != null)
                {
                    user.Roles.Add(standardRole);
                }
            }

            // Handle custom permissions directly mapping to User
            if (request.Permissions != null && request.Permissions.Any())
            {
                var normalizedRequestPermissions = request.Permissions.Select(p => p.ToLowerInvariant()).ToList();
                // Never grant set_site permission via creation to anyone other than admin
                if (!request.Username.Equals("admin", StringComparison.OrdinalIgnoreCase))
                {
                    normalizedRequestPermissions.Remove("administration.user_management.set_site");
                }

                var allPermissions = await _context.Permissions.ToListAsync();
                var existingNames = allPermissions.Select(p => p.Name.ToLowerInvariant()).ToHashSet();

                foreach (var permName in normalizedRequestPermissions)
                {
                    if (!existingNames.Contains(permName))
                    {
                        var newPerm = new Permission
                        {
                            Id = Guid.NewGuid(),
                            Name = permName,
                            Description = $"Permission for {permName}"
                        };
                        _context.Permissions.Add(newPerm);
                        allPermissions.Add(newPerm);
                        existingNames.Add(permName);
                    }
                }

                var permissions = allPermissions
                    .Where(p => normalizedRequestPermissions.Contains(p.Name.ToLowerInvariant()))
                    .ToList();

                if (permissions.Any())
                {
                    foreach (var p in permissions) user.Permissions.Add(p);
                }
            }

            await _userRepository.AddAsync(user);
            var responseDto = new UserDto
            {
                Id = user.Id,
                Username = user.Username,
                Email = user.Email,
                IsActive = user.IsActive,
                SiteCode = user.SiteCode,
                RoleId = user.Roles.FirstOrDefault()?.Id,
                Permissions = user.Roles.SelectMany(r => r.Permissions).Concat(user.Permissions).Select(p => p.Name).Distinct().ToList()
            };
            return CreatedAtAction(nameof(GetById), new { id = user.Id }, responseDto);
        }

        [Authorize(Roles = "Admin,SuperAdmin")]
        [HttpPut("{id}")]
        public async Task<IActionResult> Update(Guid id, [FromBody] UserDto dto)
        {
            if (id != dto.Id) return BadRequest();
            
            var user = await _userRepository.GetByIdAsync(id);
            if (user == null) return NotFound();

            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;
            if (!IsSiteAuthorized(user.SiteCode))
            {
                return Forbid();
            }

            // Security Rule: Only User Admin can modify administrative accounts
            bool isTargetAdmin = user.Roles.Any(r => r.Name.Equals("Admin", StringComparison.OrdinalIgnoreCase) 
                                                  || r.Name.Equals("SuperAdmin", StringComparison.OrdinalIgnoreCase))
                                 || user.Username.Equals("admin", StringComparison.OrdinalIgnoreCase);

            if (isTargetAdmin)
            {
                var isCallerSuperAdmin = User.IsInRole("SuperAdmin");
                var isCallerRootAdmin = CanSetSiteCode();

                if (!isCallerSuperAdmin && !isCallerRootAdmin)
                {
                    return StatusCode(403, "Only User Administrator can modify administrative accounts.");
                }
            }

            user.Username = dto.Username;
            user.Email = dto.Email;
            user.IsActive = dto.IsActive;
            
            // Site code updates: restricted strictly to users with CanSetSiteCode permission
            if (!string.Equals(dto.SiteCode, user.SiteCode, StringComparison.OrdinalIgnoreCase))
            {
                if (!CanSetSiteCode())
                {
                    return StatusCode(403, "Only the authorized administrator can modify site codes.");
                }
                user.SiteCode = dto.SiteCode;
            }
            else if (CanSetSiteCode())
            {
                user.SiteCode = dto.SiteCode;
            }
            
            user.UpdatedAt = DateTime.UtcNow;

            // Handle standard role update
            var currentStandardRole = user.Roles.FirstOrDefault();
            if (dto.RoleId.HasValue && dto.RoleId.Value != Guid.Empty)
            {
                if (currentStandardRole == null || currentStandardRole.Id != dto.RoleId.Value)
                {
                    if (currentStandardRole != null)
                    {
                        user.Roles.Remove(currentStandardRole);
                    }
                    var newStandardRole = await _context.Roles.FindAsync(dto.RoleId.Value);
                    if (newStandardRole != null)
                    {
                        user.Roles.Add(newStandardRole);
                    }
                }
            }
            else
            {
                if (currentStandardRole != null)
                {
                    user.Roles.Remove(currentStandardRole);
                }
            }

            await _userRepository.UpdateAsync(user);
            (HttpContext?.RequestServices.GetService(typeof(Microsoft.Extensions.Caching.Memory.IMemoryCache)) as Microsoft.Extensions.Caching.Memory.IMemoryCache)
                ?.Remove($"auth_token_version_{user.Id}");
            return NoContent();
        }

        [Authorize(Roles = "Admin,SuperAdmin")]
        [HttpDelete("{id}")]
        public async Task<IActionResult> Delete(Guid id)
        {
            var user = await _userRepository.GetByIdAsync(id);
            if (user == null) return NotFound();

            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;
            if (!IsSiteAuthorized(user.SiteCode))
            {
                return Forbid();
            }

            await _userRepository.DeleteAsync(id);
            (HttpContext?.RequestServices.GetService(typeof(Microsoft.Extensions.Caching.Memory.IMemoryCache)) as Microsoft.Extensions.Caching.Memory.IMemoryCache)
                ?.Remove($"auth_token_version_{id}");
            return NoContent();
        }

        [Authorize(Roles = "Admin,SuperAdmin")]
        [HttpPut("{id}/permissions")]
        public async Task<IActionResult> UpdatePermissions(Guid id, [FromBody] List<string> permissionNames)
        {
            var user = await _context.Users
                .Include(u => u.Permissions)
                .Include(u => u.Roles)
                .FirstOrDefaultAsync(u => u.Id == id);

            if (user == null) return NotFound();

            var currentUserSiteCode = User.FindFirst("SiteCode")?.Value;
            if (!IsSiteAuthorized(user.SiteCode))
            {
                return Forbid();
            }

            // Security Rule: Only User Admin can update permissions for User Admin
            bool isTargetAdmin = user.Roles.Any(r => r.Name.Equals("Admin", StringComparison.OrdinalIgnoreCase) 
                                                  || r.Name.Equals("SuperAdmin", StringComparison.OrdinalIgnoreCase))
                                 || user.Username.Equals("admin", StringComparison.OrdinalIgnoreCase);

            if (isTargetAdmin)
            {
                var isCallerSuperAdmin = User.IsInRole("SuperAdmin");
                var isCallerRootAdmin = CanSetSiteCode();

                if (!isCallerSuperAdmin && !isCallerRootAdmin)
                {
                    return StatusCode(403, "Only User Administrator can update permissions for administrative accounts.");
                }
            }

            var normalizedRequestPermissions = permissionNames.Select(p => p.ToLowerInvariant()).ToList();
            
            // Safeguard: Only the user 'admin' can have 'administration.user_management.set_site'
            if (!user.Username.Equals("admin", StringComparison.OrdinalIgnoreCase))
            {
                normalizedRequestPermissions.Remove("administration.user_management.set_site");
            }
            else
            {
                if (!normalizedRequestPermissions.Contains("administration.user_management.set_site"))
                {
                    normalizedRequestPermissions.Add("administration.user_management.set_site");
                }
            }

            // Load all permissions first to avoid EF Core translation issues with ToLower inside Contains
            var allPermissions = await _context.Permissions.ToListAsync();
            var existingNames = allPermissions.Select(p => p.Name.ToLowerInvariant()).ToHashSet();

            foreach (var permName in normalizedRequestPermissions)
            {
                if (!existingNames.Contains(permName))
                {
                    var newPerm = new Permission
                    {
                        Id = Guid.NewGuid(),
                        Name = permName,
                        Description = $"Permission for {permName}"
                    };
                    _context.Permissions.Add(newPerm);
                    allPermissions.Add(newPerm);
                    existingNames.Add(permName);
                }
            }

            var permissions = allPermissions
                .Where(p => normalizedRequestPermissions.Contains(p.Name.ToLowerInvariant()))
                .ToList();

            user.Permissions.Clear();
            foreach (var p in permissions)
            {
                user.Permissions.Add(p);
            }

            // Invalidate active JWTs so modified permissions take effect immediately
            var currentUserId = GetCurrentUserId();
            if (currentUserId == null || currentUserId.Value != user.Id)
            {
                user.TokenVersion = Guid.NewGuid();
            }

            await _context.SaveChangesAsync();
            (HttpContext?.RequestServices.GetService(typeof(Microsoft.Extensions.Caching.Memory.IMemoryCache)) as Microsoft.Extensions.Caching.Memory.IMemoryCache)
                ?.Remove($"auth_token_version_{user.Id}");
            return Ok();
        }
    }
}
