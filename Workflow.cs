namespace Mwo.Api;

public static class Workflow
{
    public static bool IsMwoUser(System.Security.Claims.ClaimsPrincipal user) => user.Identity?.IsAuthenticated == true && (Has(user, "Mwo.Requester") || Has(user, "Mwo.Technician") || Has(user, "Mwo.Supervisor"));
    public static bool Has(System.Security.Claims.ClaimsPrincipal user, string role) => user.IsInRole(role);
    public static bool HasValidRoleSet(System.Security.Claims.ClaimsPrincipal user)
    {
        var roles = user.Claims.Where(x => x.Type == System.Security.Claims.ClaimTypes.Role).Select(x => x.Value).ToHashSet(StringComparer.Ordinal);
        return roles.Count > 0 && roles.All(x => x is "Mwo.Requester" or "Mwo.Technician" or "Mwo.Supervisor") && (!roles.Contains("Mwo.Supervisor") || roles.Contains("Mwo.Technician"));
    }
    public static bool IsSupervisor(System.Security.Claims.ClaimsPrincipal user) => Has(user, "Mwo.Supervisor");
    public static bool CanSeeWorkOrder(System.Security.Claims.ClaimsPrincipal user, WorkOrder workOrder)
    {
        if (!Guid.TryParse(user.FindFirst("sub")?.Value, out var userId)) return false;
        return IsSupervisor(user) || workOrder.RequesterUserId == userId || workOrder.TechnicianUserId == userId;
    }
    public static bool CanViewAttachments(System.Security.Claims.ClaimsPrincipal user) => Has(user, "Mwo.Technician") || IsSupervisor(user);
    public static bool IsTechnician(System.Security.Claims.ClaimsPrincipal user, Guid id) => Has(user, "Mwo.Supervisor") || (Has(user, "Mwo.Technician") && Guid.TryParse(user.FindFirst("sub")?.Value, out var current) && current == id);
    public static bool CanTransition(WorkStatus from, string action, System.Security.Claims.ClaimsPrincipal user) => action switch
    {
        "open" => from == WorkStatus.Draft && Has(user, "Mwo.Requester"),
        "start" => from == WorkStatus.Open && Has(user, "Mwo.Technician"),
        "hold" => from == WorkStatus.InProgress && Has(user, "Mwo.Technician"),
        "resume" => from == WorkStatus.OnHold && Has(user, "Mwo.Technician"),
        "review" => from == WorkStatus.InProgress && Has(user, "Mwo.Technician"),
        "complete" => from == WorkStatus.ReadyForReview && Has(user, "Mwo.Supervisor"),
        "sendback" => from == WorkStatus.ReadyForReview && Has(user, "Mwo.Supervisor"),
        "cancel" => from is not (WorkStatus.Completed or WorkStatus.Cancelled) && Has(user, "Mwo.Supervisor"),
        _ => false
    };
    public static WorkStatus Next(WorkStatus from, string action) => action switch { "open" => WorkStatus.Open, "start" => WorkStatus.InProgress, "hold" => WorkStatus.OnHold, "resume" => WorkStatus.InProgress, "review" => WorkStatus.ReadyForReview, "complete" => WorkStatus.Completed, "sendback" => WorkStatus.InProgress, "cancel" => WorkStatus.Cancelled, _ => from };
}
