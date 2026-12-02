# MWO Backend API

A local-only ASP.NET Core .NET 11 backend for the Maintenance Work Order requirements, integrated with `mwo_DB.sql`.

## Features

- Local username/password sign-in using `mwo.AppUser.PasswordHash` and secure HttpOnly cookie sessions.
- Server-side `Mwo.Requester`, `Mwo.Technician`, and `Mwo.Supervisor` role and resource checks. A supervisor must also hold the technician role; role switching is not accepted at login.
- Requesters and technicians only see work orders linked to their user ID. Supervisors can see all work orders and user assignment data.
- Requesters can upload attachments. Only technicians and supervisors can list or download them. Uploads are limited to 3 MB and oversized uploads return HTTP 413.
- Versioned `/api/v1` work-order list, detail, create, open, transition, and dashboard endpoints.
- EF Core SQL Server mapping to the supplied work-order, history, attachment, and outbox tables.
- SQL `rowversion` optimistic concurrency, validation responses, immutable-history trigger support, and outbox creation for opened work orders.
- Swagger UI/OpenAPI in Development, `/health` liveness, and `/health/ready` database readiness checks.

## Run locally

1. Install the .NET 11 SDK and SQL Server LocalDB (or change `ConnectionStrings:Mwo` using local user secrets).
2. Execute `mwo_DB.sql` in SSMS/sqlcmd. It creates `MwoDb`, reference data, procedures, triggers, and seed staging/import support.
3. Provision synthetic users in `mwo.AppUser` and role grants in `mwo.AppUserRole`. Password hashes use `iterations$base64Salt$base64Hash` (PBKDF2-SHA256). Never commit passwords or provider credentials.
4. Run `dotnet restore` and `dotnet run --launch-profile Mwo.Api`.
5. Open `https://localhost:7243/swagger`; call `POST /auth/login`, then use the returned session cookie for `/api/v1/*`.

The API does not auto-create or auto-migrate the database: the supplied SQL script is the explicit, repeatable database setup contract. Notifications are queued in `mwo.NotificationOutbox`; delivery providers and Azurite/malware-scanner adapters should be configured through local secrets before enabling them. No hosted deployment is included.

All `/api/*` endpoints require an authenticated cookie and an MWO role. `/auth/*`, health endpoints, and Development Swagger are the anonymous surfaces.
