using System.Data;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text.Json;
using Mwo.Api;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.OpenApi.Models;


var builder = WebApplication.CreateBuilder(args);
var connectionString = builder.Configuration.GetConnectionString("Mwo") ?? throw new InvalidOperationException("ConnectionStrings:Mwo is required.");
builder.Services.AddDbContext<MwoDbContext>(o => o.UseSqlServer(connectionString, sql => sql.EnableRetryOnFailure(3)));
builder.Services.AddHealthChecks().AddDbContextCheck<MwoDbContext>("database", tags: ["ready"]);
builder.Services.AddProblemDetails();
builder.Services.Configure<FormOptions>(o => o.MultipartBodyLengthLimit = 3 * 1024 * 1024 + 64 * 1024);
builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme).AddCookie(o =>
{
    o.Cookie.Name = builder.Configuration["Authentication:CookieName"] ?? "mwo.session";
    o.Cookie.HttpOnly = true; o.Cookie.SecurePolicy = CookieSecurePolicy.Always; o.Cookie.SameSite = SameSiteMode.Strict;
    o.LoginPath = "/auth/login"; o.Events.OnRedirectToLogin = ctx => { ctx.Response.StatusCode = StatusCodes.Status401Unauthorized; return Task.CompletedTask; };
    o.Events.OnRedirectToAccessDenied = ctx => { ctx.Response.StatusCode = StatusCodes.Status403Forbidden; return Task.CompletedTask; };
});

builder.Services.AddAuthorization(o => { o.FallbackPolicy = new Microsoft.AspNetCore.Authorization.AuthorizationPolicyBuilder().RequireAuthenticatedUser().Build(); });
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen(o => o.SwaggerDoc("v1", new OpenApiInfo { Title = "MWO API", Version = "v1", Description = "Maintenance Work Order API" }));
builder.Services.AddAntiforgery();

var app = builder.Build();

app.UseExceptionHandler();
app.UseHsts();
app.UseHttpsRedirection();

if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();
}

app.Use(async (ctx, next) =>
{
    ctx.Response.Headers["X-Content-Type-Options"] = "nosniff";
    ctx.Response.Headers["X-Frame-Options"] = "DENY";
    await next();
});

app.UseAuthentication();
app.UseAuthorization();

app.MapHealthChecks("/health").AllowAnonymous();
app.MapHealthChecks("/health/ready", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions { Predicate = r => r.Tags.Contains("ready") }).AllowAnonymous();

var auth = app.MapGroup("/auth").AllowAnonymous();
auth.MapPost("/login", async Task<Results<Ok<object>, UnauthorizedHttpResult>>(LoginRequest request, MwoDbContext db, HttpContext http) =>
{
    var user = await db.Users.Include(x => x.Roles).ThenInclude(x => x.Role).SingleOrDefaultAsync(x => x.UserName == request.UserName && x.IsActive);
    if (user is null || string.IsNullOrWhiteSpace(user.PasswordHash) || !PasswordHasher.Verify(request.Password, user.PasswordHash)) return TypedResults.Unauthorized();
    var roleCodes = user.Roles.Select(x => x.Role.Code).ToHashSet(StringComparer.Ordinal);
    if (roleCodes.Count == 0 || roleCodes.Any(x => x is not ("Mwo.Requester" or "Mwo.Technician" or "Mwo.Supervisor")) || (roleCodes.Contains("Mwo.Supervisor") && !roleCodes.Contains("Mwo.Technician"))) return TypedResults.Unauthorized();
    var claims = new List<Claim> { new("sub", user.AppUserId.ToString()), new(ClaimTypes.Name, user.UserName), new("display_name", user.DisplayName) };
    claims.AddRange(user.Roles.Select(x => new Claim(ClaimTypes.Role, x.Role.Code)));
    await http.SignInAsync(CookieAuthenticationDefaults.AuthenticationScheme, new ClaimsPrincipal(new ClaimsIdentity(claims, CookieAuthenticationDefaults.AuthenticationScheme)));
    return TypedResults.Ok<object>(new { user.AppUserId, user.UserName, user.DisplayName, roles = user.Roles.Select(x => x.Role.Code) });
});
auth.MapPost("/logout", async (HttpContext http) => { await http.SignOutAsync(); return Results.NoContent(); });

auth = app.MapGroup("/api/v1").RequireAuthorization();
var api = auth.MapGroup("/work-orders");
api.MapGet("/{id:guid}/attachments", async (Guid id, MwoDbContext db, ClaimsPrincipal principal) =>
{
    if (!Workflow.CanViewAttachments(principal)) return Results.Forbid();
    var wo = await db.WorkOrders.AsNoTracking().SingleOrDefaultAsync(x => x.WorkOrderId == id); if (wo is null) return Results.NotFound(); if (!Workflow.CanSeeWorkOrder(principal, wo)) return Results.Forbid();
    return Results.Ok(await db.Attachments.AsNoTracking().Where(x => x.WorkOrderId == id && x.DeletedAt == null).Select(x => new { x.WorkOrderAttachmentId, x.OriginalFileName, x.ContentType, x.SizeBytes, x.ScanStatusId, x.UploadedByUserId, x.UploadedAt }).ToListAsync());
});
api.MapPost("/{id:guid}/attachments", async (Guid id, HttpRequest request, MwoDbContext db, ClaimsPrincipal principal, IWebHostEnvironment environment) =>
{
    var wo = await db.WorkOrders.SingleOrDefaultAsync(x => x.WorkOrderId == id); if (wo is null) return Results.NotFound();
    var uid = Guid.Parse(principal.FindFirstValue("sub")!); if (!Workflow.Has(principal, "Mwo.Requester") || wo.RequesterUserId != uid || wo.StatusId is (byte)WorkStatus.Completed or (byte)WorkStatus.Cancelled) return Results.Forbid();
    if (request.ContentLength is > 3 * 1024 * 1024 + 64 * 1024) return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);
    IFormCollection form; try { form = await request.ReadFormAsync(); } catch (InvalidDataException) { return Results.StatusCode(StatusCodes.Status413PayloadTooLarge); }
    var file = form.Files.SingleOrDefault(); if (file is null || file.Length is < 1 or > 3 * 1024 * 1024) return Results.BadRequest("A single file between 1 byte and 3 MB is required.");
    var extension = Path.GetExtension(file.FileName).ToLowerInvariant(); var allowed = new[] { ".jpg", ".png", ".heic", ".pdf", ".docx", ".xlsx", ".pptx", ".txt", ".csv" }; if (!allowed.Contains(extension)) return Results.BadRequest("File type is not allowed.");
    var content = new byte[file.Length]; await using (var input = file.OpenReadStream()) { var read = 0; while (read < content.Length) { var n = await input.ReadAsync(content.AsMemory(read)); if (n == 0) break; read += n; } if (read != content.Length) return Results.BadRequest("The upload could not be read completely."); }
    if (!HasRecognizedSignature(extension, content)) return Results.BadRequest("The file content does not match its extension.");
    var attachmentId = Guid.NewGuid(); var root = Path.Combine(environment.ContentRootPath, "private-attachments", id.ToString("N")); Directory.CreateDirectory(root); var blobName = $"{id:N}/{attachmentId:N}"; await File.WriteAllBytesAsync(Path.Combine(root, attachmentId.ToString("N")), content);
    var attachment = new WorkOrderAttachment { WorkOrderAttachmentId = attachmentId, WorkOrderId = id, OriginalFileName = Path.GetFileName(file.FileName), FileExtension = extension, ContentType = file.ContentType ?? "application/octet-stream", SizeBytes = content.LongLength, Sha256Hex = Convert.ToHexString(SHA256.HashData(content)), BlobName = blobName, ScanStatusId = 2, UploadedByUserId = uid, UploadedAt = DateTimeOffset.UtcNow };
    db.Attachments.Add(attachment); db.History.Add(new WorkOrderHistory { WorkOrderId = id, ChangedByUserId = uid, OccurredAt = DateTimeOffset.UtcNow, ActionCode = "AttachmentAdded", ActionDisplayName = "Attachment added", Comment = attachment.OriginalFileName }); await db.SaveChangesAsync(); return Results.Ok(new { attachment.WorkOrderAttachmentId, attachment.OriginalFileName, attachment.SizeBytes, scanStatus = "Scanning" });
}).AddEndpointFilter(async (context, next) => Workflow.CanViewAttachments(context.HttpContext.User) ? await next(context) : Results.Forbid());
api.MapGet("/{id:guid}/attachments/{attachmentId:guid}/download", async (Guid id, Guid attachmentId, MwoDbContext db, IWebHostEnvironment environment) =>
{
    var attachment = await db.Attachments.AsNoTracking().SingleOrDefaultAsync(x => x.WorkOrderId == id && x.WorkOrderAttachmentId == attachmentId && x.DeletedAt == null); if (attachment is null) return Results.NotFound(); if (attachment.ScanStatusId != 3) return Results.Problem("Attachment is not available until malware scanning reports Clean.", statusCode: StatusCodes.Status423Locked);
    var path = Path.Combine(environment.ContentRootPath, "private-attachments", id.ToString("N"), attachmentId.ToString("N")); if (!File.Exists(path)) return Results.NotFound(); return Results.File(path, attachment.ContentType, attachment.OriginalFileName, enableRangeProcessing: false);
});

api.MapGet("/users/technicians", async (MwoDbContext db, ClaimsPrincipal principal) =>
{
    if (!Workflow.IsSupervisor(principal)) return Results.Forbid();
    var users = await db.Users.AsNoTracking().Where(x => x.IsActive && x.Roles.Any(r => r.Role.Code == "Mwo.Technician" || r.Role.Code == "Mwo.Supervisor")).Select(x => new { x.AppUserId, x.UserName, x.DisplayName, x.Email, roles = x.Roles.Select(r => r.Role.Code) }).ToListAsync();
    return Results.Ok(users);
});
api.MapDelete("/{id:guid}/attachments/{attachmentId:guid}", async (Guid id, Guid attachmentId, MwoDbContext db, ClaimsPrincipal principal) =>
{
    var attachment = await db.Attachments.SingleOrDefaultAsync(x => x.WorkOrderId == id && x.WorkOrderAttachmentId == attachmentId && x.DeletedAt == null); if (attachment is null) return Results.NotFound(); var uid = Guid.Parse(principal.FindFirstValue("sub")!); if (attachment.UploadedByUserId != uid && !Workflow.Has(principal, "Mwo.Supervisor")) return Results.Forbid(); var wo = await db.WorkOrders.FindAsync(id); if (wo is null || wo.StatusId is (byte)WorkStatus.Completed or (byte)WorkStatus.Cancelled) return Results.Conflict("Attachments are read-only after completion or cancellation."); attachment.DeletedByUserId = uid; attachment.DeletedAt = DateTimeOffset.UtcNow; db.History.Add(new WorkOrderHistory { WorkOrderId = id, ChangedByUserId = uid, OccurredAt = DateTimeOffset.UtcNow, ActionCode = "AttachmentRemoved", ActionDisplayName = "Attachment removed", Comment = attachment.OriginalFileName }); await db.SaveChangesAsync(); return Results.NoContent();
});
api.MapGet("", async (MwoDbContext db, ClaimsPrincipal principal, string? status, string? priority, string? plant, bool? overdue, string? search, int page = 1, int pageSize = 25) =>
{
    page = Math.Max(page, 1); pageSize = Math.Clamp(pageSize, 1, 100);
    var q = db.WorkOrders.AsNoTracking().AsQueryable();
    if (!Workflow.IsSupervisor(principal))
    {
        if (!Guid.TryParse(principal.FindFirstValue("sub"), out var userId)) return Results.Unauthorized();
        q = q.Where(x => x.RequesterUserId == userId || x.TechnicianUserId == userId);
    }
    if (byte.TryParse(status, out var s)) q = q.Where(x => x.StatusId == s); if (byte.TryParse(priority, out var p)) q = q.Where(x => x.PriorityId == p);
    if (!string.IsNullOrWhiteSpace(plant)) q = q.Where(x => x.Plant == plant); if (!string.IsNullOrWhiteSpace(search)) q = q.Where(x => x.Number.Contains(search) || x.Title.Contains(search) || (x.AssetTag != null && x.AssetTag.Contains(search)));
    if (overdue == true) q = q.Where(x => x.DueDate < DateOnly.FromDateTime(DateTime.UtcNow.Date) && x.StatusId != (byte)WorkStatus.Completed && x.StatusId != (byte)WorkStatus.Cancelled);
    var total = await q.CountAsync(); var rows = await q.OrderBy(x => x.DueDate).ThenByDescending(x => x.CreatedAt).Skip((page - 1) * pageSize).Take(pageSize).ToListAsync();
    return Results.Ok(new { page, pageSize, total, items = rows });
});
api.MapGet("/{id:guid}", async Task<Results<Ok<object>, NotFound, ForbidHttpResult>> (Guid id, MwoDbContext db, ClaimsPrincipal principal) =>
{
    var wo = await db.WorkOrders.AsNoTracking().SingleOrDefaultAsync(x => x.WorkOrderId == id); if (wo is null) return TypedResults.NotFound();
    if (!Workflow.CanSeeWorkOrder(principal, wo)) return TypedResults.Forbid();
    var history = await db.History.AsNoTracking().Where(x => x.WorkOrderId == id).OrderByDescending(x => x.OccurredAt).ToListAsync();
    var attachments = Workflow.CanViewAttachments(principal) ? await db.Attachments.AsNoTracking().Where(x => x.WorkOrderId == id && x.DeletedAt == null).ToListAsync() : [];
    return TypedResults.Ok<object>(new { workOrder = wo, history, attachments });
});
api.MapPost("", async Task<Results<Created<object>, ValidationProblem>> (CreateWorkOrderRequest request, MwoDbContext db, ClaimsPrincipal principal) =>
{
    if (string.IsNullOrWhiteSpace(request.Title) || request.Title.Length > 200 || string.IsNullOrWhiteSpace(request.Description) || request.Description.Length > 4000 || string.IsNullOrWhiteSpace(request.Plant)) return TypedResults.ValidationProblem(new Dictionary<string, string[]> { ["request"] = ["Title, description and plant are required and within their limits."] });
    if (!Guid.TryParse(principal.FindFirstValue("sub"), out var userId)) return TypedResults.ValidationProblem(new Dictionary<string, string[]> { ["user"] = ["Authenticated user is invalid."] });
    var wo = new WorkOrder { WorkOrderId = Guid.NewGuid(), Number = await GetNextNumber(db), Title = request.Title.Trim(), Description = request.Description.Trim(), CategoryId = request.CategoryId, PriorityId = request.PriorityId, Plant = request.Plant.Trim(), Line = request.Line?.Trim(), AssetTag = request.AssetTag?.Trim(), RequesterUserId = userId, StatusId = (byte)WorkStatus.Draft, CreatedAt = DateTimeOffset.UtcNow };
    await using var tx = await db.Database.BeginTransactionAsync(); db.WorkOrders.Add(wo); db.History.Add(new WorkOrderHistory { WorkOrderId = wo.WorkOrderId, ChangedByUserId = userId, OccurredAt = DateTimeOffset.UtcNow, ActionCode = "Create", ActionDisplayName = "Created", ToStatusId = wo.StatusId }); await db.SaveChangesAsync(); await tx.CommitAsync();
    return TypedResults.Created<object>($"/api/v1/work-orders/{wo.WorkOrderId}", wo);
});
api.MapPost("/{id:guid}/open", async Task<Results<Ok<WorkOrder>, NotFound, ForbidHttpResult, ValidationProblem>> (Guid id, OpenWorkOrderRequest request, MwoDbContext db, ClaimsPrincipal principal) =>
{
    var wo = await db.WorkOrders.SingleOrDefaultAsync(x => x.WorkOrderId == id); if (wo is null) return TypedResults.NotFound(); if (!Workflow.Has(principal, "Mwo.Requester") || wo.RequesterUserId != Guid.Parse(principal.FindFirstValue("sub")!)) return TypedResults.Forbid();
    if (wo.StatusId != (byte)WorkStatus.Draft || request.DueDate < DateOnly.FromDateTime(DateTime.UtcNow.Date)) return TypedResults.ValidationProblem(new Dictionary<string, string[]> { ["request"] = ["Draft work orders require a due date of today or later."] });
    wo.TechnicianUserId = request.TechnicianUserId; wo.SupervisorUserId = request.SupervisorUserId; wo.DueDate = request.DueDate; wo.StatusId = (byte)WorkStatus.Open; var uid = Guid.Parse(principal.FindFirstValue("sub")!);
    db.History.Add(new WorkOrderHistory { WorkOrderId = id, ChangedByUserId = uid, OccurredAt = DateTimeOffset.UtcNow, ActionCode = "Open", ActionDisplayName = "Opened", FromStatusId = (byte)WorkStatus.Draft, ToStatusId = wo.StatusId }); db.Outbox.AddRange(await NotificationFactory.ForOpen(db, wo));
    try { await db.SaveChangesAsync(); return TypedResults.Ok(wo); } catch (DbUpdateConcurrencyException) { return TypedResults.ValidationProblem(new Dictionary<string, string[]> { ["concurrency"] = ["This work order changed; reload and retry."] }); }
});
api.MapPost("/{id:guid}/transitions", async Task<Results<Ok<WorkOrder>, NotFound, ForbidHttpResult, ValidationProblem>> (Guid id, TransitionRequest request, MwoDbContext db, ClaimsPrincipal principal) =>
{
    var wo = await db.WorkOrders.SingleOrDefaultAsync(x => x.WorkOrderId == id); if (wo is null) return TypedResults.NotFound(); var from = (WorkStatus)wo.StatusId;
    if (!Workflow.CanTransition(from, request.Action, principal)) return TypedResults.Forbid();
    if (request.Action is "hold" or "sendback" or "cancel" && string.IsNullOrWhiteSpace(request.Comment) || request.Action == "review" && (string.IsNullOrWhiteSpace(request.WorkPerformed) || request.DowntimeMinutes is < 0 or > 10000) || request.Action == "complete" && string.IsNullOrWhiteSpace(request.CompletionNotes)) return TypedResults.ValidationProblem(new Dictionary<string, string[]> { ["request"] = ["The transition requires its reason and/or required fields."] });
    var uid = Guid.Parse(principal.FindFirstValue("sub")!); wo.StatusId = (byte)Workflow.Next(from, request.Action); if (request.Action == "hold") wo.HoldReason = request.Comment; if (request.Action == "review") { wo.WorkPerformed = request.WorkPerformed; wo.DowntimeMinutes = request.DowntimeMinutes; } if (request.Action == "complete") { wo.CompletionNotes = request.CompletionNotes; wo.CompletedAt = DateTimeOffset.UtcNow; }
    db.History.Add(new WorkOrderHistory { WorkOrderId = id, ChangedByUserId = uid, OccurredAt = DateTimeOffset.UtcNow, ActionCode = request.Action, ActionDisplayName = request.Action, FromStatusId = (byte)from, ToStatusId = wo.StatusId, Comment = request.Comment });
    try { await db.SaveChangesAsync(); return TypedResults.Ok(wo); } catch (DbUpdateConcurrencyException) { return TypedResults.ValidationProblem(new Dictionary<string, string[]> { ["concurrency"] = ["This work order changed; reload and retry."] }); }
});

api.MapGet("/dashboard", async (MwoDbContext db, ClaimsPrincipal principal) =>
{
    var q = db.WorkOrders.AsNoTracking().AsQueryable(); if (!Workflow.IsSupervisor(principal)) { if (!Guid.TryParse(principal.FindFirstValue("sub"), out var userId)) return Results.Unauthorized(); q = q.Where(x => x.RequesterUserId == userId || x.TechnicianUserId == userId); }
    return Results.Ok(new { byStatus = await q.GroupBy(x => x.StatusId).Select(x => new { statusId = x.Key, count = x.Count() }).ToListAsync(), byPriority = await q.GroupBy(x => x.PriorityId).Select(x => new { priorityId = x.Key, count = x.Count() }).ToListAsync(), overdue = await q.CountAsync(x => x.DueDate < DateOnly.FromDateTime(DateTime.UtcNow.Date) && x.StatusId != 6 && x.StatusId != 7) });
});

app.Run();

static async Task<string> GetNextNumber(MwoDbContext db)
{
    var connection = db.Database.GetDbConnection(); await connection.OpenAsync(); await using var command = connection.CreateCommand(); command.CommandText = "mwo.usp_GetNextWorkOrderNumber"; command.CommandType = CommandType.StoredProcedure; var output = new SqlParameter("@WorkOrderNumber", System.Data.SqlDbType.NVarChar, 20) { Direction = ParameterDirection.Output }; command.Parameters.Add(output); await command.ExecuteNonQueryAsync(); return (string)output.Value!;
}
static bool HasRecognizedSignature(string extension, byte[] bytes) => extension switch
{
    ".jpg" => bytes.Length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff,
    ".png" => bytes.Length >= 8 && Convert.ToHexString(bytes[..8]) == "89504E470D0A1A0A",
    ".pdf" => bytes.Length >= 5 && System.Text.Encoding.ASCII.GetString(bytes[..5]) == "%PDF-",
    ".txt" or ".csv" => bytes.All(b => b == 9 || b == 10 || b == 13 || b >= 32),
    ".heic" or ".docx" or ".xlsx" or ".pptx" => bytes.Length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4b && bytes[2] == 0x03 && bytes[3] == 0x04,
    _ => false
};

static class PasswordHasher
{
    public static bool Verify(string password, string encoded) { try { var parts = encoded.Split('$'); if (parts.Length != 3 || !int.TryParse(parts[0], out var iterations)) return false; var salt = Convert.FromBase64String(parts[1]); var expected = Convert.FromBase64String(parts[2]); var actual = Rfc2898DeriveBytes.Pbkdf2(password, salt, iterations, HashAlgorithmName.SHA256, expected.Length); return CryptographicOperations.FixedTimeEquals(actual, expected); } catch (FormatException) { return false; } }
}
static class NotificationFactory
{
    public static async Task<List<NotificationOutbox>> ForOpen(MwoDbContext db, WorkOrder wo) { var users = await db.Users.Where(x => x.AppUserId == wo.TechnicianUserId || x.AppUserId == wo.SupervisorUserId).ToListAsync(); return users.Select(u => new NotificationOutbox { WorkOrderId = wo.WorkOrderId, NotificationEventTypeId = 1, NotificationChannelId = 1, RecipientUserId = u.AppUserId, RecipientAddress = u.Email, RecipientDisplayName = u.DisplayName, DedupKey = $"opened:{wo.WorkOrderId}:{u.AppUserId}", PayloadJson = JsonSerializer.Serialize(new { wo.Number, wo.Title, priority = wo.PriorityId, status = wo.StatusId, wo.DueDate }) }).ToList(); }
}
public partial class Program { }
