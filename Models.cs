using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Mwo.Api;

[Table("AppUser", Schema = "mwo")]
public sealed class AppUser
{
    [Key] public Guid AppUserId { get; set; }
    public string UserName { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string Email { get; set; } = "";
    public string? PasswordHash { get; set; }
    public bool IsActive { get; set; }
    public byte[] RowVersion { get; set; } = [];
    public ICollection<AppUserRole> Roles { get; set; } = [];
}

[Table("AppRole", Schema = "mwo")]
public sealed class AppRole { [Key] public byte AppRoleId { get; set; } public string Code { get; set; } = ""; }
[Table("AppUserRole", Schema = "mwo")]
public sealed class AppUserRole { public Guid AppUserId { get; set; } public byte AppRoleId { get; set; } public AppUser User { get; set; } = null!; public AppRole Role { get; set; } = null!; }

[Table("WorkOrder", Schema = "mwo")]
public sealed class WorkOrder
{
    [Key] public Guid WorkOrderId { get; set; }
    public string Number { get; set; } = ""; public string Title { get; set; } = ""; public string Description { get; set; } = "";
    public byte CategoryId { get; set; } public byte PriorityId { get; set; } public string Plant { get; set; } = ""; public string? Line { get; set; } public string? AssetTag { get; set; }
    public Guid RequesterUserId { get; set; } public Guid? TechnicianUserId { get; set; } public Guid? SupervisorUserId { get; set; } public DateOnly? DueDate { get; set; }
    public string? HoldReason { get; set; } public string? WorkPerformed { get; set; } public int? DowntimeMinutes { get; set; } public string? CompletionNotes { get; set; }
    public byte StatusId { get; set; } public DateTimeOffset CreatedAt { get; set; } public DateTimeOffset? CompletedAt { get; set; } public byte[] RowVersion { get; set; } = [];
}
[Table("WorkOrderHistory", Schema = "mwo")]
public sealed class WorkOrderHistory
{
    [Key] public long WorkOrderHistoryId { get; set; } public Guid WorkOrderId { get; set; } public DateTimeOffset OccurredAt { get; set; } public Guid ChangedByUserId { get; set; }
    public string ActionCode { get; set; } = ""; public string ActionDisplayName { get; set; } = ""; public byte? FromStatusId { get; set; } public byte? ToStatusId { get; set; }
    public string? FieldName { get; set; } public string? OldValue { get; set; } public string? NewValue { get; set; } public string? Comment { get; set; } public Guid? ImportBatchId { get; set; }
}
[Table("NotificationOutbox", Schema = "mwo")]
public sealed class NotificationOutbox
{
    [Key] public long NotificationOutboxId { get; set; } public Guid? WorkOrderId { get; set; } public byte NotificationEventTypeId { get; set; } public byte NotificationChannelId { get; set; }
    public Guid? RecipientUserId { get; set; } public string? RecipientAddress { get; set; } public string? RecipientDisplayName { get; set; } public string DedupKey { get; set; } = ""; public string PayloadJson { get; set; } = "{}";
    public DateTimeOffset CreatedAt { get; set; } public int Attempts { get; set; } public DateTimeOffset NextAttemptAt { get; set; } public DateTimeOffset? SentAt { get; set; } public string? LastError { get; set; }
}
[Table("WorkOrderAttachment", Schema = "mwo")]
public sealed class WorkOrderAttachment
{
    [Key] public Guid WorkOrderAttachmentId { get; set; } public Guid WorkOrderId { get; set; } public string OriginalFileName { get; set; } = ""; public string FileExtension { get; set; } = ""; public string ContentType { get; set; } = ""; public long SizeBytes { get; set; }
    public string Sha256Hex { get; set; } = ""; public string BlobName { get; set; } = ""; public byte ScanStatusId { get; set; } public string? ScanMessage { get; set; } public DateTimeOffset? LastScannedAt { get; set; }
    public Guid UploadedByUserId { get; set; } public DateTimeOffset UploadedAt { get; set; } public Guid? DeletedByUserId { get; set; } public DateTimeOffset? DeletedAt { get; set; }
}

public enum WorkStatus : byte { Draft = 1, Open, InProgress, OnHold, ReadyForReview, Completed, Cancelled }
public enum MwoRole { Requester, Technician, Supervisor }
public sealed record LoginRequest(string UserName, string Password);
public sealed record CreateWorkOrderRequest(string Title, string Description, byte CategoryId, byte PriorityId, string Plant, string? Line, string? AssetTag);
public sealed record OpenWorkOrderRequest(Guid TechnicianUserId, Guid SupervisorUserId, DateOnly DueDate);
public sealed record TransitionRequest(string Action, string? Comment, string? WorkPerformed, int? DowntimeMinutes, string? CompletionNotes);
