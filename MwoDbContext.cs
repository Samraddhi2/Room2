using Microsoft.EntityFrameworkCore;

namespace Mwo.Api;

public sealed class MwoDbContext(DbContextOptions<MwoDbContext> options) : DbContext(options)
{
    public DbSet<AppUser> Users => Set<AppUser>(); public DbSet<AppRole> Roles => Set<AppRole>(); public DbSet<AppUserRole> UserRoles => Set<AppUserRole>();
    public DbSet<WorkOrder> WorkOrders => Set<WorkOrder>(); public DbSet<WorkOrderHistory> History => Set<WorkOrderHistory>(); public DbSet<WorkOrderAttachment> Attachments => Set<WorkOrderAttachment>(); public DbSet<NotificationOutbox> Outbox => Set<NotificationOutbox>();
    protected override void OnModelCreating(ModelBuilder b)
    {
        b.Entity<AppUser>().HasKey(x => x.AppUserId); b.Entity<AppUser>().Property(x => x.RowVersion).IsRowVersion(); b.Entity<AppUser>().HasIndex(x => x.UserName).IsUnique();
        b.Entity<AppUserRole>().HasKey(x => new { x.AppUserId, x.AppRoleId }); b.Entity<AppUserRole>().HasOne(x => x.User).WithMany(x => x.Roles).HasForeignKey(x => x.AppUserId); b.Entity<AppUserRole>().HasOne(x => x.Role).WithMany().HasForeignKey(x => x.AppRoleId);
        b.Entity<WorkOrder>().Property(x => x.RowVersion).IsRowVersion(); b.Entity<WorkOrder>().Property(x => x.DueDate).HasColumnType("date");
        b.Entity<WorkOrderHistory>().Property(x => x.WorkOrderHistoryId).ValueGeneratedOnAdd(); b.Entity<NotificationOutbox>().Property(x => x.NotificationOutboxId).ValueGeneratedOnAdd();
        b.Entity<NotificationOutbox>().HasIndex(x => x.DedupKey).IsUnique();
    }
}
