using System.Security.Authentication;
using System.Text;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.IdentityModel.Tokens;
using EnterpriseAuth.Api.Core.Application.Interfaces;
using EnterpriseAuth.Api.Core.Domain.Interfaces;
using EnterpriseAuth.Api.Infrastructure.Persistence;
using EnterpriseAuth.Api.Infrastructure.Security;
using EnterpriseAuth.Api.Core.Application.Services;
using EnterpriseAuth.Api.Core.Application.Common;
using EnterpriseAuth.Api.Infrastructure.Features.SchemaManagement;

var builder = WebApplication.CreateBuilder(args);

// Enforce TLS 1.2 / TLS 1.3 only on all Kestrel HTTPS endpoints (disables legacy SSLv3, TLS 1.0, TLS 1.1).
// In Development, Kestrel automatically binds the ASP.NET Core dev certificate on https://0.0.0.0:7176.
// In Production (Option A: Internal Domain + Enterprise/Public CA), supply Kestrel:Endpoints:Https:Certificate:Path
// and Password via appsettings.Production.json or environment variables.
builder.WebHost.ConfigureKestrel(serverOptions =>
{
    serverOptions.ConfigureHttpsDefaults(httpsOptions =>
    {
        httpsOptions.SslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13;
    });
});

builder.Services.AddHsts(options =>
{
    options.Preload = true;
    options.IncludeSubDomains = true;
    options.MaxAge = TimeSpan.FromDays(365);
});

builder.Services.AddHttpsRedirection(options =>
{
    options.HttpsPort = builder.Configuration.GetValue<int?>("Tls:HttpsPort") ?? 7176;
});

// SCANPRODUCTION SCHEMA DEBUG
try {
    string connStr = builder.Configuration.GetConnectionString("ScanProduction")!;
    using var conn = new Microsoft.Data.SqlClient.SqlConnection(connStr);
    conn.Open();
    Console.WriteLine("--- SCHEMA DEBUG (production_scan) ---");
    var command = conn.CreateCommand();
    command.CommandText = "SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'production_scan'";
    using (var reader = command.ExecuteReader())
    {
        while (reader.Read())
        {
            Console.WriteLine($"DB COLUMN: {reader.GetString(0)}");
        }
    }
} catch (Exception ex) { Console.WriteLine("DEBUG SCAN SCHEMA ERROR: " + ex.Message); }
// END SCANPRODUCTION SCHEMA DEBUG

// Add services to the container.
builder.Services.AddControllers()
    .AddJsonOptions(options =>
    {
        options.JsonSerializerOptions.ReferenceHandler = System.Text.Json.Serialization.ReferenceHandler.IgnoreCycles;
    });
builder.Services.AddSwaggerGen();
builder.Services.AddMemoryCache();

builder.Services.AddCors(options =>
{
    options.AddDefaultPolicy(policy =>
    {
        if (builder.Environment.IsDevelopment())
        {
            policy.AllowAnyOrigin()
                  .AllowAnyHeader()
                  .AllowAnyMethod();
        }
        else
        {
            // Restricting CORS to a specific frontend domain in production
            policy.WithOrigins("https://trusted-frontend.example.com")
                  .AllowAnyHeader()
                  .AllowAnyMethod();
        }
    });
});

// 1. Data Protection API
builder.Services.AddDataProtection();

// 2. Global & Endpoint Rate Limiting
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.AddFixedWindowLimiter("FixedPolicy", opt =>
    {
        opt.PermitLimit = 100;
        opt.Window = TimeSpan.FromMinutes(1);
    });
    options.AddFixedWindowLimiter("AuthPolicy", opt =>
    {
        opt.PermitLimit = 15;
        opt.Window = TimeSpan.FromSeconds(15);
    });
});

// 3. Fallback Authorization Policy (Secure by default)
builder.Services.AddAuthorization(options =>
{
    options.FallbackPolicy = new AuthorizationPolicyBuilder()
        .RequireAuthenticatedUser()
        .Build();
});

// Dynamic Database Selection
var dbSource = builder.Configuration["DatabaseSource"];
builder.Services.AddDbContext<ApplicationDbContext>(options =>
{
    if (dbSource == "Postgres")
    {
        options.UseNpgsql(builder.Configuration.GetConnectionString("Postgres"));
    }
    else
    {
        options.UseSqlServer(builder.Configuration.GetConnectionString("SqlServer"));
    }
});

// Dedicated context for new ScanProduction database
builder.Services.AddDbContext<ScanProductionDbContext>(options =>
{
    options.UseSqlServer(builder.Configuration.GetConnectionString("ScanProduction"));
});

// Dependency Injection
builder.Services.AddScoped<IUserRepository, EfUserRepository>();
builder.Services.AddScoped<IRoleRepository, EfRoleRepository>();
builder.Services.AddScoped<ISitesRepository, EfSitesRepository>();

builder.Services.AddScoped<ILogisticsRepository, EfLogisticsRepository>();
builder.Services.AddScoped<ILogisticsService, LogisticsService>();
builder.Services.AddScoped<ISyncRepository, EfSyncRepository>();
builder.Services.AddScoped<IPasswordHasher, BCryptPasswordHasher>();
builder.Services.AddScoped<ITokenService, JwtTokenService>();
builder.Services.AddScoped<IAuthService, AuthService>();
builder.Services.AddScoped<IStagingService, StagingService>();
builder.Services.AddScoped<ISageX3SoapService, SageX3SoapService>();
builder.Services.AddHttpClient();
builder.Services.AddHttpContextAccessor();
builder.Services.AddScoped<IX3SchemaProvider, HeaderX3SchemaProvider>();

// Configure SyncSettings
builder.Services.Configure<SyncSettings>(builder.Configuration.GetSection("SyncSettings"));

// Configure EodSettings
builder.Services.Configure<EodSettings>(builder.Configuration.GetSection("EodSettings"));

// JWT Authentication
var jwtSettings = builder.Configuration.GetSection("Jwt");
var jwtKey = jwtSettings["Key"];
if (!builder.Environment.IsDevelopment() && (string.IsNullOrEmpty(jwtKey) || jwtKey.Contains("DevelopmentPurposesOnly") || jwtKey.Length < 32))
{
    throw new InvalidOperationException("CRITICAL SECURITY VIOLATION: A production-grade cryptographic JWT Key (minimum 256 bits) must be provided via the 'Jwt__Key' environment variable.");
}

builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        options.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = true,
            ValidateAudience = true,
            ValidateLifetime = true,
            ValidateIssuerSigningKey = true,
            ValidIssuer = jwtSettings["Issuer"],
            ValidAudience = jwtSettings["Audience"],
            IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(jwtKey!))
        };

        options.Events = new JwtBearerEvents
        {
            OnTokenValidated = async context =>
            {
                var path = context.Request.Path.Value?.ToLowerInvariant();
                var isRefreshEndpoint = path != null && path.Contains("auth/refresh");

                var userIdString = context.Principal?.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)?.Value;
                var tokenVersionString = context.Principal?.FindFirst("TokenVersion")?.Value;

                if (Guid.TryParse(userIdString, out var userId) && Guid.TryParse(tokenVersionString, out var tokenVersion))
                {
                    var cache = context.HttpContext.RequestServices.GetRequiredService<Microsoft.Extensions.Caching.Memory.IMemoryCache>();
                    var cacheKey = $"token_ver_{userId}";
                    if (!cache.TryGetValue(cacheKey, out Guid userTokenVersion))
                    {
                        var dbContext = context.HttpContext.RequestServices.GetRequiredService<ApplicationDbContext>();
                        userTokenVersion = await dbContext.Users
                            .AsNoTracking()
                            .Where(u => u.Id == userId)
                            .Select(u => u.TokenVersion)
                            .FirstOrDefaultAsync();
                        cache.Set(cacheKey, userTokenVersion, TimeSpan.FromSeconds(30));
                    }

                    if (!isRefreshEndpoint && userTokenVersion != tokenVersion)
                    {
                        context.Fail("Token is invalid because permissions have changed.");
                    }
                }
                else
                {
                    if (!isRefreshEndpoint)
                    {
                        context.Fail("Token is missing required claims.");
                    }
                }
            }
        };
    });

var app = builder.Build();

// Seed Primary Database and Create ScanProduction database
using (var scope = app.Services.CreateScope())
{
    // Primary auth & user management seed
    var context = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();
    var hasher = scope.ServiceProvider.GetRequiredService<IPasswordHasher>();
    await DbInitializer.SeedAsync(context, hasher);
    
    // Automatically create ScanProduction database if it doesn't exist
    var scanContext = scope.ServiceProvider.GetRequiredService<ScanProductionDbContext>();
    scanContext.Database.EnsureCreated();
    await DbInitializer.MigrateScanProductionAsync(scanContext);
    await DbInitializer.MigrateEnterpriseRedesignAsync(scanContext);
    await DbInitializer.MigrateFinalDecommissionAsync(scanContext);
    await DbInitializer.MigrateStagingTableAsync(scanContext);
}

// Configure the HTTP request pipeline.
// 4. Global Exception Handler
app.UseExceptionHandler(errorApp =>
{
    errorApp.Run(async context =>
    {
        context.Response.StatusCode = 500;
        context.Response.ContentType = "application/json";
        await context.Response.WriteAsJsonAsync(new { error = "An unexpected error occurred." });
    });
});

// 5. Security Headers
app.Use(async (context, next) =>
{
    context.Response.Headers.Append("X-Content-Type-Options", "nosniff");
    context.Response.Headers.Append("X-Frame-Options", "DENY");
    context.Response.Headers.Append("X-XSS-Protection", "1; mode=block");
    context.Response.Headers.Append("Referrer-Policy", "no-referrer");
    await next();
});

// Swagger enabled for all environments (IIS InProcess doesn't reliably detect Development mode)
app.UseSwagger();
app.UseSwaggerUI();

// 6. HSTS & HTTPS Enforcement (in Production)
if (!app.Environment.IsDevelopment())
{
    app.UseHsts();
    app.UseHttpsRedirection();
}

app.UseCors();

// 7. Apply Rate Limiting Pipeline
app.UseRateLimiter();

app.UseAuthentication();
app.UseAuthorization();

app.MapControllers();

app.Run();
