/* ============================================================
   MWO - SQL Server / SSMS Master Script
   Based on:
   - 02-product-requirements.md
   - 04-architecture-guidelines.md
   - 05-one-day-build-plan.md
   - appendix-a-seed-data.md
   ============================================================ */

SET NOCOUNT ON;
GO

IF DB_ID(N'MwoDb') IS NULL
BEGIN
    CREATE DATABASE [MwoDb];
END
GO

USE [MwoDb];
GO

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'ref')
BEGIN
    EXEC(N'CREATE SCHEMA [ref]');
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'mwo')
BEGIN
    EXEC(N'CREATE SCHEMA [mwo]');
END
GO

/* ============================================================
   Reference tables
   ============================================================ */

IF OBJECT_ID(N'ref.WorkOrderStatus', N'U') IS NULL
BEGIN
    CREATE TABLE [ref].[WorkOrderStatus]
    (
        [StatusId]       TINYINT        NOT NULL,
        [Code]           VARCHAR(30)    NOT NULL,
        [DisplayName]    NVARCHAR(50)   NOT NULL,
        [IsFinal]        BIT            NOT NULL,
        CONSTRAINT [PK_WorkOrderStatus] PRIMARY KEY ([StatusId]),
        CONSTRAINT [UQ_WorkOrderStatus_Code] UNIQUE ([Code])
    );
END
GO

IF OBJECT_ID(N'ref.WorkOrderCategory', N'U') IS NULL
BEGIN
    CREATE TABLE [ref].[WorkOrderCategory]
    (
        [CategoryId]     TINYINT        NOT NULL,
        [Code]           VARCHAR(30)    NOT NULL,
        [DisplayName]    NVARCHAR(50)   NOT NULL,
        CONSTRAINT [PK_WorkOrderCategory] PRIMARY KEY ([CategoryId]),
        CONSTRAINT [UQ_WorkOrderCategory_Code] UNIQUE ([Code])
    );
END
GO

IF OBJECT_ID(N'ref.WorkOrderPriority', N'U') IS NULL
BEGIN
    CREATE TABLE [ref].[WorkOrderPriority]
    (
        [PriorityId]     TINYINT        NOT NULL,
        [Code]           VARCHAR(30)    NOT NULL,
        [DisplayName]    NVARCHAR(50)   NOT NULL,
        [SortOrder]      TINYINT        NOT NULL,
        CONSTRAINT [PK_WorkOrderPriority] PRIMARY KEY ([PriorityId]),
        CONSTRAINT [UQ_WorkOrderPriority_Code] UNIQUE ([Code])
    );
END
GO

IF OBJECT_ID(N'ref.AttachmentScanStatus', N'U') IS NULL
BEGIN
    CREATE TABLE [ref].[AttachmentScanStatus]
    (
        [ScanStatusId]       TINYINT        NOT NULL,
        [Code]               VARCHAR(30)    NOT NULL,
        [DisplayName]        NVARCHAR(50)   NOT NULL,
        [IsDownloadAllowed]  BIT            NOT NULL,
        CONSTRAINT [PK_AttachmentScanStatus] PRIMARY KEY ([ScanStatusId]),
        CONSTRAINT [UQ_AttachmentScanStatus_Code] UNIQUE ([Code])
    );
END
GO

IF OBJECT_ID(N'ref.NotificationChannel', N'U') IS NULL
BEGIN
    CREATE TABLE [ref].[NotificationChannel]
    (
        [NotificationChannelId] TINYINT       NOT NULL,
        [Code]                  VARCHAR(20)   NOT NULL,
        [DisplayName]           NVARCHAR(50)  NOT NULL,
        CONSTRAINT [PK_NotificationChannel] PRIMARY KEY ([NotificationChannelId]),
        CONSTRAINT [UQ_NotificationChannel_Code] UNIQUE ([Code])
    );
END
GO

IF OBJECT_ID(N'ref.NotificationEventType', N'U') IS NULL
BEGIN
    CREATE TABLE [ref].[NotificationEventType]
    (
        [NotificationEventTypeId] TINYINT       NOT NULL,
        [Code]                    VARCHAR(50)   NOT NULL,
        [DisplayName]             NVARCHAR(100) NOT NULL,
        CONSTRAINT [PK_NotificationEventType] PRIMARY KEY ([NotificationEventTypeId]),
        CONSTRAINT [UQ_NotificationEventType_Code] UNIQUE ([Code])
    );
END
GO

IF OBJECT_ID(N'mwo.AppRole', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[AppRole]
    (
        [AppRoleId]      TINYINT        NOT NULL,
        [Code]           VARCHAR(50)    NOT NULL,
        [DisplayName]    NVARCHAR(100)  NOT NULL,
        CONSTRAINT [PK_AppRole] PRIMARY KEY ([AppRoleId]),
        CONSTRAINT [UQ_AppRole_Code] UNIQUE ([Code])
    );
END
GO

/* ============================================================
   Core identity tables
   ============================================================ */

IF OBJECT_ID(N'mwo.AppUser', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[AppUser]
    (
        [AppUserId]          UNIQUEIDENTIFIER   NOT NULL
            CONSTRAINT [DF_AppUser_AppUserId] DEFAULT NEWSEQUENTIALID(),
        [UserName]           NVARCHAR(100)      NOT NULL,
        [DisplayName]        NVARCHAR(200)      NOT NULL,
        [Email]              NVARCHAR(320)      NOT NULL,
        [ProviderName]       NVARCHAR(50)       NULL,
        [ProviderIssuer]     NVARCHAR(300)      NULL,
        [ProviderSubject]    NVARCHAR(300)      NULL,
        [PasswordHash]       NVARCHAR(512)      NULL,
        [IsActive]           BIT                NOT NULL
            CONSTRAINT [DF_AppUser_IsActive] DEFAULT (1),
        [CreatedAt]          DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_AppUser_CreatedAt] DEFAULT SYSUTCDATETIME(),
        [ModifiedAt]         DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_AppUser_ModifiedAt] DEFAULT SYSUTCDATETIME(),
        [RowVersion]         ROWVERSION         NOT NULL,
        CONSTRAINT [PK_AppUser] PRIMARY KEY ([AppUserId]),
        CONSTRAINT [UQ_AppUser_UserName] UNIQUE ([UserName]),
        CONSTRAINT [UQ_AppUser_Email] UNIQUE ([Email])
    );

    CREATE UNIQUE INDEX [UX_AppUser_ProviderIssuerSubject]
        ON [mwo].[AppUser] ([ProviderIssuer], [ProviderSubject])
        WHERE [ProviderIssuer] IS NOT NULL AND [ProviderSubject] IS NOT NULL;
END
GO

IF OBJECT_ID(N'mwo.AppUserRole', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[AppUserRole]
    (
        [AppUserId]      UNIQUEIDENTIFIER   NOT NULL,
        [AppRoleId]      TINYINT            NOT NULL,
        [GrantedAt]      DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_AppUserRole_GrantedAt] DEFAULT SYSUTCDATETIME(),
        [GrantedByUserId] UNIQUEIDENTIFIER  NULL,
        CONSTRAINT [PK_AppUserRole] PRIMARY KEY ([AppUserId], [AppRoleId]),
        CONSTRAINT [FK_AppUserRole_AppUser] FOREIGN KEY ([AppUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [FK_AppUserRole_AppRole] FOREIGN KEY ([AppRoleId]) REFERENCES [mwo].[AppRole]([AppRoleId]),
        CONSTRAINT [FK_AppUserRole_GrantedBy] FOREIGN KEY ([GrantedByUserId]) REFERENCES [mwo].[AppUser]([AppUserId])
    );
END
GO

/* ============================================================
   Work order numbering allocator
   ============================================================ */

IF OBJECT_ID(N'mwo.WorkOrderNumberAllocator', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[WorkOrderNumberAllocator]
    (
        [CalendarYear]   SMALLINT          NOT NULL,
        [NextSequence]   INT               NOT NULL,
        [ModifiedAt]     DATETIMEOFFSET(0) NOT NULL
            CONSTRAINT [DF_WorkOrderNumberAllocator_ModifiedAt] DEFAULT SYSUTCDATETIME(),
        CONSTRAINT [PK_WorkOrderNumberAllocator] PRIMARY KEY ([CalendarYear]),
        CONSTRAINT [CK_WorkOrderNumberAllocator_Year] CHECK ([CalendarYear] BETWEEN 2000 AND 9999),
        CONSTRAINT [CK_WorkOrderNumberAllocator_NextSequence] CHECK ([NextSequence] BETWEEN 1 AND 9999)
    );
END
GO

/* ============================================================
   Work order core tables
   ============================================================ */

IF OBJECT_ID(N'mwo.WorkOrder', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[WorkOrder]
    (
        [WorkOrderId]         UNIQUEIDENTIFIER   NOT NULL
            CONSTRAINT [DF_WorkOrder_WorkOrderId] DEFAULT NEWSEQUENTIALID(),
        [Number]              NVARCHAR(20)       NOT NULL,
        [Title]               NVARCHAR(200)      NOT NULL,
        [Description]         NVARCHAR(4000)     NOT NULL,
        [CategoryId]          TINYINT            NOT NULL,
        [PriorityId]          TINYINT            NOT NULL,
        [Plant]               NVARCHAR(200)      NOT NULL,
        [Line]                NVARCHAR(100)      NULL,
        [AssetTag]            NVARCHAR(100)      NULL,
        [RequesterUserId]     UNIQUEIDENTIFIER   NOT NULL,
        [TechnicianUserId]    UNIQUEIDENTIFIER   NULL,
        [SupervisorUserId]    UNIQUEIDENTIFIER   NULL,
        [DueDate]             DATE               NULL,
        [HoldReason]          NVARCHAR(4000)     NULL,
        [WorkPerformed]       NVARCHAR(4000)     NULL,
        [DowntimeMinutes]     INT                NULL,
        [CompletionNotes]     NVARCHAR(4000)     NULL,
        [StatusId]            TINYINT            NOT NULL,
        [CreatedAt]           DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_WorkOrder_CreatedAt] DEFAULT SYSUTCDATETIME(),
        [CompletedAt]         DATETIMEOFFSET(0)  NULL,
        [RowVersion]          ROWVERSION         NOT NULL,
        CONSTRAINT [PK_WorkOrder] PRIMARY KEY ([WorkOrderId]),
        CONSTRAINT [UQ_WorkOrder_Number] UNIQUE ([Number]),
        CONSTRAINT [FK_WorkOrder_Category] FOREIGN KEY ([CategoryId]) REFERENCES [ref].[WorkOrderCategory]([CategoryId]),
        CONSTRAINT [FK_WorkOrder_Priority] FOREIGN KEY ([PriorityId]) REFERENCES [ref].[WorkOrderPriority]([PriorityId]),
        CONSTRAINT [FK_WorkOrder_Status] FOREIGN KEY ([StatusId]) REFERENCES [ref].[WorkOrderStatus]([StatusId]),
        CONSTRAINT [FK_WorkOrder_Requester] FOREIGN KEY ([RequesterUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [FK_WorkOrder_Technician] FOREIGN KEY ([TechnicianUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [FK_WorkOrder_Supervisor] FOREIGN KEY ([SupervisorUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [CK_WorkOrder_Number_Format]
            CHECK ([Number] LIKE N'MWO-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]'),
        CONSTRAINT [CK_WorkOrder_Title_NotBlank]
            CHECK (LEN(LTRIM(RTRIM([Title]))) > 0),
        CONSTRAINT [CK_WorkOrder_Description_NotBlank]
            CHECK (LEN(LTRIM(RTRIM([Description]))) > 0),
        CONSTRAINT [CK_WorkOrder_Plant_NotBlank]
            CHECK (LEN(LTRIM(RTRIM([Plant]))) > 0),
        CONSTRAINT [CK_WorkOrder_Downtime]
            CHECK ([DowntimeMinutes] IS NULL OR ([DowntimeMinutes] BETWEEN 0 AND 10000)),
        CONSTRAINT [CK_WorkOrder_Assignment_When_OpenOrBeyond]
            CHECK (
                [StatusId] NOT IN (2, 3, 4, 5, 6)
                OR ([TechnicianUserId] IS NOT NULL AND [SupervisorUserId] IS NOT NULL AND [DueDate] IS NOT NULL)
            ),
        CONSTRAINT [CK_WorkOrder_OnHold_RequiresHoldReason]
            CHECK (
                [StatusId] <> 4
                OR LEN(LTRIM(RTRIM(ISNULL([HoldReason], N'')))) > 0
            ),
        CONSTRAINT [CK_WorkOrder_ReadyForReview_RequiresWork]
            CHECK (
                [StatusId] <> 5
                OR (
                    LEN(LTRIM(RTRIM(ISNULL([WorkPerformed], N'')))) > 0
                    AND [DowntimeMinutes] IS NOT NULL
                )
            ),
        CONSTRAINT [CK_WorkOrder_Completed_RequiresCompletionNotes]
            CHECK (
                [StatusId] <> 6
                OR (
                    LEN(LTRIM(RTRIM(ISNULL([CompletionNotes], N'')))) > 0
                    AND [CompletedAt] IS NOT NULL
                )
            ),
        CONSTRAINT [CK_WorkOrder_CompletedAt_OnlyWhenCompleted]
            CHECK (
                [StatusId] = 6
                OR [CompletedAt] IS NULL
            )
    );

    CREATE INDEX [IX_WorkOrder_Status_DueDate]
        ON [mwo].[WorkOrder] ([StatusId], [DueDate]);

    CREATE INDEX [IX_WorkOrder_Technician_Status_DueDate]
        ON [mwo].[WorkOrder] ([TechnicianUserId], [StatusId], [DueDate]);

    CREATE INDEX [IX_WorkOrder_Plant_Status_DueDate]
        ON [mwo].[WorkOrder] ([Plant], [StatusId], [DueDate]);

    CREATE INDEX [IX_WorkOrder_CreatedAt]
        ON [mwo].[WorkOrder] ([CreatedAt]);

    CREATE INDEX [IX_WorkOrder_AssetTag]
        ON [mwo].[WorkOrder] ([AssetTag]);

    CREATE INDEX [IX_WorkOrder_Title]
        ON [mwo].[WorkOrder] ([Title]);
END
GO

IF OBJECT_ID(N'mwo.WorkOrderHistory', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[WorkOrderHistory]
    (
        [WorkOrderHistoryId]  BIGINT             NOT NULL IDENTITY(1,1),
        [WorkOrderId]         UNIQUEIDENTIFIER   NOT NULL,
        [OccurredAt]          DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_WorkOrderHistory_OccurredAt] DEFAULT SYSUTCDATETIME(),
        [ChangedByUserId]     UNIQUEIDENTIFIER   NOT NULL,
        [ActionCode]          VARCHAR(40)        NOT NULL,
        [ActionDisplayName]   NVARCHAR(100)      NOT NULL,
        [FromStatusId]        TINYINT            NULL,
        [ToStatusId]          TINYINT            NULL,
        [FieldName]           NVARCHAR(128)      NULL,
        [OldValue]            NVARCHAR(4000)     NULL,
        [NewValue]            NVARCHAR(4000)     NULL,
        [Comment]             NVARCHAR(4000)     NULL,
        [ImportBatchId]       UNIQUEIDENTIFIER   NULL,
        CONSTRAINT [PK_WorkOrderHistory] PRIMARY KEY ([WorkOrderHistoryId]),
        CONSTRAINT [FK_WorkOrderHistory_WorkOrder] FOREIGN KEY ([WorkOrderId]) REFERENCES [mwo].[WorkOrder]([WorkOrderId]),
        CONSTRAINT [FK_WorkOrderHistory_ChangedBy] FOREIGN KEY ([ChangedByUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [FK_WorkOrderHistory_FromStatus] FOREIGN KEY ([FromStatusId]) REFERENCES [ref].[WorkOrderStatus]([StatusId]),
        CONSTRAINT [FK_WorkOrderHistory_ToStatus] FOREIGN KEY ([ToStatusId]) REFERENCES [ref].[WorkOrderStatus]([StatusId])
    );

    CREATE INDEX [IX_WorkOrderHistory_WorkOrder_OccurredAt]
        ON [mwo].[WorkOrderHistory] ([WorkOrderId], [OccurredAt] DESC);
END
GO

IF OBJECT_ID(N'mwo.WorkOrderAttachment', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[WorkOrderAttachment]
    (
        [WorkOrderAttachmentId] UNIQUEIDENTIFIER   NOT NULL
            CONSTRAINT [DF_WorkOrderAttachment_Id] DEFAULT NEWSEQUENTIALID(),
        [WorkOrderId]           UNIQUEIDENTIFIER   NOT NULL,
        [OriginalFileName]      NVARCHAR(260)      NOT NULL,
        [FileExtension]         NVARCHAR(20)       NOT NULL,
        [ContentType]           NVARCHAR(200)      NOT NULL,
        [SizeBytes]             BIGINT             NOT NULL,
        [Sha256Hex]             CHAR(64)           NOT NULL,
        [BlobName]              NVARCHAR(300)      NOT NULL,
        [ScanStatusId]          TINYINT            NOT NULL,
        [ScanMessage]           NVARCHAR(1000)     NULL,
        [LastScannedAt]         DATETIMEOFFSET(0)  NULL,
        [UploadedByUserId]      UNIQUEIDENTIFIER   NOT NULL,
        [UploadedAt]            DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_WorkOrderAttachment_UploadedAt] DEFAULT SYSUTCDATETIME(),
        [DeletedByUserId]       UNIQUEIDENTIFIER   NULL,
        [DeletedAt]             DATETIMEOFFSET(0)  NULL,
        CONSTRAINT [PK_WorkOrderAttachment] PRIMARY KEY ([WorkOrderAttachmentId]),
        CONSTRAINT [FK_WorkOrderAttachment_WorkOrder] FOREIGN KEY ([WorkOrderId]) REFERENCES [mwo].[WorkOrder]([WorkOrderId]),
        CONSTRAINT [FK_WorkOrderAttachment_ScanStatus] FOREIGN KEY ([ScanStatusId]) REFERENCES [ref].[AttachmentScanStatus]([ScanStatusId]),
        CONSTRAINT [FK_WorkOrderAttachment_UploadedBy] FOREIGN KEY ([UploadedByUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [FK_WorkOrderAttachment_DeletedBy] FOREIGN KEY ([DeletedByUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [UQ_WorkOrderAttachment_BlobName] UNIQUE ([BlobName]),
        CONSTRAINT [CK_WorkOrderAttachment_Size]
            CHECK ([SizeBytes] BETWEEN 1 AND 26214400),
        CONSTRAINT [CK_WorkOrderAttachment_DeleteFields]
            CHECK (
                ([DeletedAt] IS NULL AND [DeletedByUserId] IS NULL)
                OR ([DeletedAt] IS NOT NULL AND [DeletedByUserId] IS NOT NULL)
            )
    );

    CREATE INDEX [IX_WorkOrderAttachment_WorkOrder_Active]
        ON [mwo].[WorkOrderAttachment] ([WorkOrderId], [DeletedAt], [UploadedAt] DESC);
END
GO

IF OBJECT_ID(N'mwo.NotificationOutbox', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[NotificationOutbox]
    (
        [NotificationOutboxId]    BIGINT             NOT NULL IDENTITY(1,1),
        [WorkOrderId]             UNIQUEIDENTIFIER   NULL,
        [NotificationEventTypeId] TINYINT            NOT NULL,
        [NotificationChannelId]   TINYINT            NOT NULL,
        [RecipientUserId]         UNIQUEIDENTIFIER   NULL,
        [RecipientAddress]        NVARCHAR(320)      NULL,
        [RecipientDisplayName]    NVARCHAR(200)      NULL,
        [DedupKey]                NVARCHAR(200)      NOT NULL,
        [PayloadJson]             NVARCHAR(MAX)      NOT NULL,
        [CreatedAt]               DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_NotificationOutbox_CreatedAt] DEFAULT SYSUTCDATETIME(),
        [Attempts]                INT                NOT NULL
            CONSTRAINT [DF_NotificationOutbox_Attempts] DEFAULT (0),
        [NextAttemptAt]           DATETIMEOFFSET(0)  NOT NULL
            CONSTRAINT [DF_NotificationOutbox_NextAttemptAt] DEFAULT SYSUTCDATETIME(),
        [LockedAt]                DATETIMEOFFSET(0)  NULL,
        [SentAt]                  DATETIMEOFFSET(0)  NULL,
        [LastError]               NVARCHAR(4000)     NULL,
        [ProviderMessageId]       NVARCHAR(200)      NULL,
        CONSTRAINT [PK_NotificationOutbox] PRIMARY KEY ([NotificationOutboxId]),
        CONSTRAINT [FK_NotificationOutbox_WorkOrder] FOREIGN KEY ([WorkOrderId]) REFERENCES [mwo].[WorkOrder]([WorkOrderId]),
        CONSTRAINT [FK_NotificationOutbox_EventType] FOREIGN KEY ([NotificationEventTypeId]) REFERENCES [ref].[NotificationEventType]([NotificationEventTypeId]),
        CONSTRAINT [FK_NotificationOutbox_Channel] FOREIGN KEY ([NotificationChannelId]) REFERENCES [ref].[NotificationChannel]([NotificationChannelId]),
        CONSTRAINT [FK_NotificationOutbox_RecipientUser] FOREIGN KEY ([RecipientUserId]) REFERENCES [mwo].[AppUser]([AppUserId]),
        CONSTRAINT [UQ_NotificationOutbox_DedupKey] UNIQUE ([DedupKey]),
        CONSTRAINT [CK_NotificationOutbox_PayloadJson] CHECK (ISJSON([PayloadJson]) = 1),
        CONSTRAINT [CK_NotificationOutbox_Attempts] CHECK ([Attempts] >= 0)
    );

    CREATE INDEX [IX_NotificationOutbox_DispatchQueue]
        ON [mwo].[NotificationOutbox] ([SentAt], [NextAttemptAt], [Attempts])
        INCLUDE ([NotificationChannelId], [NotificationEventTypeId], [WorkOrderId], [RecipientUserId], [RecipientAddress])
        WHERE [SentAt] IS NULL;

    CREATE INDEX [IX_NotificationOutbox_WorkOrder]
        ON [mwo].[NotificationOutbox] ([WorkOrderId], [CreatedAt] DESC);
END
GO

/* ============================================================
   Staging table for mwo-seed.csv
   ============================================================ */

IF OBJECT_ID(N'mwo.WorkOrderSeedStaging', N'U') IS NULL
BEGIN
    CREATE TABLE [mwo].[WorkOrderSeedStaging]
    (
        [StageId]               INT               NOT NULL IDENTITY(1,1),
        [Number]                NVARCHAR(50)      NULL,
        [Title]                 NVARCHAR(200)     NULL,
        [Description]           NVARCHAR(4000)    NULL,
        [Category]              NVARCHAR(50)      NULL,
        [Priority]              NVARCHAR(50)      NULL,
        [Plant]                 NVARCHAR(200)     NULL,
        [Line]                  NVARCHAR(100)     NULL,
        [AssetTag]              NVARCHAR(100)     NULL,
        [Requester]             NVARCHAR(320)     NULL,
        [Technician]            NVARCHAR(320)     NULL,
        [Supervisor]            NVARCHAR(320)     NULL,
        [DueDate]               NVARCHAR(50)      NULL,
        [HoldReason]            NVARCHAR(4000)    NULL,
        [WorkPerformed]         NVARCHAR(4000)    NULL,
        [DowntimeMinutes]       NVARCHAR(50)      NULL,
        [CompletionNotes]       NVARCHAR(4000)    NULL,
        [Status]                NVARCHAR(50)      NULL,
        [CreatedAt]             NVARCHAR(100)     NULL,
        [CompletedAt]           NVARCHAR(100)     NULL,
        [CancellationComment]   NVARCHAR(4000)    NULL,
        [ProcessedAt]           DATETIMEOFFSET(0) NULL,
        [ProcessedResult]       NVARCHAR(50)      NULL,
        [ProcessedBatchId]      UNIQUEIDENTIFIER  NULL,
        [ImportedWorkOrderId]   UNIQUEIDENTIFIER  NULL,
        CONSTRAINT [PK_WorkOrderSeedStaging] PRIMARY KEY ([StageId]),
        CONSTRAINT [FK_WorkOrderSeedStaging_ImportedWorkOrder] FOREIGN KEY ([ImportedWorkOrderId]) REFERENCES [mwo].[WorkOrder]([WorkOrderId])
    );
END
GO

/* ============================================================
   Static seed data
   ============================================================ */

MERGE [ref].[WorkOrderStatus] AS target
USING
(
    VALUES
        (1, 'Draft',          N'Draft',            0),
        (2, 'Open',           N'Open',             0),
        (3, 'InProgress',     N'In Progress',      0),
        (4, 'OnHold',         N'On Hold',          0),
        (5, 'ReadyForReview', N'Ready For Review', 0),
        (6, 'Completed',      N'Completed',        1),
        (7, 'Cancelled',      N'Cancelled',        1)
) AS source ([StatusId], [Code], [DisplayName], [IsFinal])
ON target.[StatusId] = source.[StatusId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName],
        [IsFinal] = source.[IsFinal]
WHEN NOT MATCHED THEN
    INSERT ([StatusId], [Code], [DisplayName], [IsFinal])
    VALUES (source.[StatusId], source.[Code], source.[DisplayName], source.[IsFinal]);
GO

MERGE [ref].[WorkOrderCategory] AS target
USING
(
    VALUES
        (1, 'Mechanical', N'Mechanical'),
        (2, 'Electrical', N'Electrical'),
        (3, 'Hydraulic',  N'Hydraulic'),
        (4, 'Facility',   N'Facility')
) AS source ([CategoryId], [Code], [DisplayName])
ON target.[CategoryId] = source.[CategoryId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName]
WHEN NOT MATCHED THEN
    INSERT ([CategoryId], [Code], [DisplayName])
    VALUES (source.[CategoryId], source.[Code], source.[DisplayName]);
GO

MERGE [ref].[WorkOrderPriority] AS target
USING
(
    VALUES
        (1, 'Low',       N'Low',       1),
        (2, 'Medium',    N'Medium',    2),
        (3, 'High',      N'High',      3),
        (4, 'Emergency', N'Emergency', 4)
) AS source ([PriorityId], [Code], [DisplayName], [SortOrder])
ON target.[PriorityId] = source.[PriorityId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName],
        [SortOrder] = source.[SortOrder]
WHEN NOT MATCHED THEN
    INSERT ([PriorityId], [Code], [DisplayName], [SortOrder])
    VALUES (source.[PriorityId], source.[Code], source.[DisplayName], source.[SortOrder]);
GO

MERGE [ref].[AttachmentScanStatus] AS target
USING
(
    VALUES
        (1, 'Pending',  N'Pending',  0),
        (2, 'Scanning', N'Scanning', 0),
        (3, 'Clean',    N'Clean',    1),
        (4, 'Blocked',  N'Blocked',  0),
        (5, 'Failed',   N'Failed',   0)
) AS source ([ScanStatusId], [Code], [DisplayName], [IsDownloadAllowed])
ON target.[ScanStatusId] = source.[ScanStatusId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName],
        [IsDownloadAllowed] = source.[IsDownloadAllowed]
WHEN NOT MATCHED THEN
    INSERT ([ScanStatusId], [Code], [DisplayName], [IsDownloadAllowed])
    VALUES (source.[ScanStatusId], source.[Code], source.[DisplayName], source.[IsDownloadAllowed]);
GO

MERGE [ref].[NotificationChannel] AS target
USING
(
    VALUES
        (1, 'Email', N'Email'),
        (2, 'Teams', N'Teams')
) AS source ([NotificationChannelId], [Code], [DisplayName])
ON target.[NotificationChannelId] = source.[NotificationChannelId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName]
WHEN NOT MATCHED THEN
    INSERT ([NotificationChannelId], [Code], [DisplayName])
    VALUES (source.[NotificationChannelId], source.[Code], source.[DisplayName]);
GO

MERGE [ref].[NotificationEventType] AS target
USING
(
    VALUES
        (1, 'WorkOrderOpened',        N'Work Order Opened'),
        (2, 'TechnicianReassigned',   N'Technician Reassigned'),
        (3, 'SentForReview',          N'Sent For Review'),
        (4, 'SentBack',               N'Sent Back'),
        (5, 'Completed',              N'Completed'),
        (6, 'Cancelled',              N'Cancelled'),
        (7, 'DueSoonReminder',        N'Due Soon Reminder'),
        (8, 'OverdueReminder',        N'Overdue Reminder'),
        (9, 'OverdueDigest',          N'Overdue Digest')
) AS source ([NotificationEventTypeId], [Code], [DisplayName])
ON target.[NotificationEventTypeId] = source.[NotificationEventTypeId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName]
WHEN NOT MATCHED THEN
    INSERT ([NotificationEventTypeId], [Code], [DisplayName])
    VALUES (source.[NotificationEventTypeId], source.[Code], source.[DisplayName]);
GO

MERGE [mwo].[AppRole] AS target
USING
(
    VALUES
        (1, 'Mwo.Requester',  N'Requester'),
        (2, 'Mwo.Technician', N'Technician'),
        (3, 'Mwo.Supervisor', N'Supervisor')
) AS source ([AppRoleId], [Code], [DisplayName])
ON target.[AppRoleId] = source.[AppRoleId]
WHEN MATCHED THEN
    UPDATE SET
        [Code] = source.[Code],
        [DisplayName] = source.[DisplayName]
WHEN NOT MATCHED THEN
    INSERT ([AppRoleId], [Code], [DisplayName])
    VALUES (source.[AppRoleId], source.[Code], source.[DisplayName]);
GO

MERGE [mwo].[WorkOrderNumberAllocator] AS target
USING
(
    VALUES
        (CAST(2026 AS SMALLINT), 21)
) AS source ([CalendarYear], [NextSequence])
ON target.[CalendarYear] = source.[CalendarYear]
WHEN MATCHED AND target.[NextSequence] < source.[NextSequence] THEN
    UPDATE SET
        [NextSequence] = source.[NextSequence],
        [ModifiedAt] = SYSUTCDATETIME()
WHEN NOT MATCHED THEN
    INSERT ([CalendarYear], [NextSequence], [ModifiedAt])
    VALUES (source.[CalendarYear], source.[NextSequence], SYSUTCDATETIME());
GO

/* ============================================================
   Triggers
   ============================================================ */

CREATE OR ALTER TRIGGER [mwo].[tr_WorkOrderHistory_Immutable]
ON [mwo].[WorkOrderHistory]
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52010, 'WorkOrderHistory is append-only and cannot be updated or deleted.', 1;
END
GO

CREATE OR ALTER TRIGGER [mwo].[tr_WorkOrderAttachment_Max20Active]
ON [mwo].[WorkOrderAttachment]
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM [mwo].[WorkOrderAttachment] a
        INNER JOIN
        (
            SELECT [WorkOrderId] FROM inserted
            UNION
            SELECT [WorkOrderId] FROM deleted
        ) changed
            ON changed.[WorkOrderId] = a.[WorkOrderId]
        WHERE a.[DeletedAt] IS NULL
        GROUP BY a.[WorkOrderId]
        HAVING COUNT(*) > 20
    )
    BEGIN
        THROW 52011, 'A work order cannot have more than 20 active attachments.', 1;
    END
END
GO

/* ============================================================
   Procedures
   ============================================================ */

CREATE OR ALTER PROCEDURE [mwo].[usp_GetNextWorkOrderNumber]
    @WorkOrderYear SMALLINT = NULL,
    @WorkOrderNumber NVARCHAR(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TargetYear SMALLINT = ISNULL(@WorkOrderYear, DATEPART(YEAR, SYSUTCDATETIME()));
    DECLARE @SequenceNumber INT;

    IF @TargetYear NOT BETWEEN 2000 AND 9999
    BEGIN
        THROW 52020, 'Work order year must be between 2000 and 9999.', 1;
    END;

    BEGIN TRANSACTION;

    UPDATE [mwo].[WorkOrderNumberAllocator] WITH (UPDLOCK, HOLDLOCK)
    SET
        @SequenceNumber = [NextSequence],
        [NextSequence] = [NextSequence] + 1,
        [ModifiedAt] = SYSUTCDATETIME()
    WHERE [CalendarYear] = @TargetYear;

    IF @@ROWCOUNT = 0
    BEGIN
        INSERT INTO [mwo].[WorkOrderNumberAllocator]
        (
            [CalendarYear],
            [NextSequence],
            [ModifiedAt]
        )
        VALUES
        (
            @TargetYear,
            2,
            SYSUTCDATETIME()
        );

        SET @SequenceNumber = 1;
    END;

    COMMIT TRANSACTION;

    SET @WorkOrderNumber =
        N'MWO-' +
        CONVERT(NVARCHAR(4), @TargetYear) +
        N'-' +
        RIGHT(N'0000' + CONVERT(NVARCHAR(10), @SequenceNumber), 4);
END
GO

CREATE OR ALTER PROCEDURE [mwo].[usp_ReconcileWorkOrderNumberAllocator]
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH Parsed AS
    (
        SELECT
            TRY_CONVERT(SMALLINT, SUBSTRING([Number], 5, 4)) AS [CalendarYear],
            TRY_CONVERT(INT, RIGHT([Number], 4)) + 1 AS [NextSequence]
        FROM [mwo].[WorkOrder]
        WHERE [Number] LIKE N'MWO-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]'
    ),
    MaxPerYear AS
    (
        SELECT
            [CalendarYear],
            MAX([NextSequence]) AS [NextSequence]
        FROM Parsed
        WHERE [CalendarYear] IS NOT NULL
          AND [NextSequence] IS NOT NULL
        GROUP BY [CalendarYear]
    )
    MERGE [mwo].[WorkOrderNumberAllocator] AS target
    USING MaxPerYear AS source
        ON target.[CalendarYear] = source.[CalendarYear]
    WHEN MATCHED AND target.[NextSequence] < source.[NextSequence] THEN
        UPDATE SET
            [NextSequence] = source.[NextSequence],
            [ModifiedAt] = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN
        INSERT ([CalendarYear], [NextSequence], [ModifiedAt])
        VALUES (source.[CalendarYear], source.[NextSequence], SYSUTCDATETIME());
END
GO

CREATE OR ALTER PROCEDURE [mwo].[usp_ImportSeedWorkOrders_FromStaging]
    @ImportedByUserId UNIQUEIDENTIFIER,
    @BatchId UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @BatchId IS NULL
    BEGIN
        SET @BatchId = NEWID();
    END;

    IF NOT EXISTS
    (
        SELECT 1
        FROM [mwo].[AppUser]
        WHERE [AppUserId] = @ImportedByUserId
    )
    BEGIN
        THROW 52030, 'ImportedByUserId does not exist in mwo.AppUser.', 1;
    END;

    IF OBJECT_ID('tempdb..#ResolvedSeed') IS NOT NULL
    BEGIN
        DROP TABLE #ResolvedSeed;
    END;

    SELECT
        s.[StageId],
        LTRIM(RTRIM(s.[Number])) AS [Number],
        NULLIF(LTRIM(RTRIM(s.[Title])), N'') AS [Title],
        NULLIF(LTRIM(RTRIM(s.[Description])), N'') AS [Description],
        NULLIF(LTRIM(RTRIM(s.[Plant])), N'') AS [Plant],
        NULLIF(LTRIM(RTRIM(s.[Line])), N'') AS [Line],
        NULLIF(LTRIM(RTRIM(s.[AssetTag])), N'') AS [AssetTag],
        NULLIF(LTRIM(RTRIM(s.[HoldReason])), N'') AS [HoldReason],
        NULLIF(LTRIM(RTRIM(s.[WorkPerformed])), N'') AS [WorkPerformed],
        NULLIF(LTRIM(RTRIM(s.[CompletionNotes])), N'') AS [CompletionNotes],
        NULLIF(LTRIM(RTRIM(s.[CancellationComment])), N'') AS [CancellationComment],
        TRY_CONVERT(DATE, NULLIF(LTRIM(RTRIM(s.[DueDate])), N'')) AS [DueDate],
        TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(s.[DowntimeMinutes])), N'')) AS [DowntimeMinutes],
        TRY_CONVERT(DATETIMEOFFSET(0), NULLIF(LTRIM(RTRIM(s.[CreatedAt])), N'')) AS [CreatedAtUtc],
        TRY_CONVERT(DATETIMEOFFSET(0), NULLIF(LTRIM(RTRIM(s.[CompletedAt])), N'')) AS [CompletedAtUtc],
        cat.[CategoryId],
        pri.[PriorityId],
        sts.[StatusId],
        req.[AppUserId] AS [RequesterUserId],
        tech.[AppUserId] AS [TechnicianUserId],
        sup.[AppUserId] AS [SupervisorUserId]
    INTO #ResolvedSeed
    FROM [mwo].[WorkOrderSeedStaging] s
    LEFT JOIN [ref].[WorkOrderCategory] cat
        ON cat.[Code] = LTRIM(RTRIM(s.[Category]))
    LEFT JOIN [ref].[WorkOrderPriority] pri
        ON pri.[Code] = LTRIM(RTRIM(s.[Priority]))
    LEFT JOIN [ref].[WorkOrderStatus] sts
        ON sts.[Code] = LTRIM(RTRIM(s.[Status]))
    LEFT JOIN [mwo].[AppUser] req
        ON LOWER(req.[Email]) = LOWER(LTRIM(RTRIM(s.[Requester])))
    LEFT JOIN [mwo].[AppUser] tech
        ON LOWER(tech.[Email]) = LOWER(LTRIM(RTRIM(s.[Technician])))
    LEFT JOIN [mwo].[AppUser] sup
        ON LOWER(sup.[Email]) = LOWER(LTRIM(RTRIM(s.[Supervisor])))
    WHERE s.[ProcessedAt] IS NULL;

    IF NOT EXISTS (SELECT 1 FROM #ResolvedSeed)
    BEGIN
        RETURN;
    END;

    DECLARE @Invalid TABLE
    (
        [StageId] INT NOT NULL,
        [Number] NVARCHAR(50) NULL,
        [Reason] NVARCHAR(4000) NOT NULL
    );

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Number is missing or invalid.'
    FROM #ResolvedSeed
    WHERE [Number] IS NULL
       OR [Number] NOT LIKE N'MWO-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]';

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Title is required.'
    FROM #ResolvedSeed
    WHERE [Title] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Description is required.'
    FROM #ResolvedSeed
    WHERE [Description] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Plant is required.'
    FROM #ResolvedSeed
    WHERE [Plant] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Category could not be resolved.'
    FROM #ResolvedSeed
    WHERE [CategoryId] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Priority could not be resolved.'
    FROM #ResolvedSeed
    WHERE [PriorityId] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Status could not be resolved.'
    FROM #ResolvedSeed
    WHERE [StatusId] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Requester could not be resolved to mwo.AppUser.Email.'
    FROM #ResolvedSeed
    WHERE [RequesterUserId] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'CreatedAt could not be converted to datetimeoffset.'
    FROM #ResolvedSeed
    WHERE [CreatedAtUtc] IS NULL;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'DowntimeMinutes must be between 0 and 10000 when supplied.'
    FROM #ResolvedSeed
    WHERE [DowntimeMinutes] IS NOT NULL
      AND [DowntimeMinutes] NOT BETWEEN 0 AND 10000;

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Open/InProgress/OnHold/ReadyForReview/Completed rows require Technician, Supervisor and DueDate.'
    FROM #ResolvedSeed
    WHERE [StatusId] IN (2, 3, 4, 5, 6)
      AND ([TechnicianUserId] IS NULL OR [SupervisorUserId] IS NULL OR [DueDate] IS NULL);

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'OnHold rows require HoldReason.'
    FROM #ResolvedSeed
    WHERE [StatusId] = 4
      AND ([HoldReason] IS NULL OR LEN(LTRIM(RTRIM([HoldReason]))) = 0);

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'ReadyForReview rows require WorkPerformed and DowntimeMinutes.'
    FROM #ResolvedSeed
    WHERE [StatusId] = 5
      AND (
            [WorkPerformed] IS NULL
            OR LEN(LTRIM(RTRIM([WorkPerformed]))) = 0
            OR [DowntimeMinutes] IS NULL
          );

    INSERT INTO @Invalid ([StageId], [Number], [Reason])
    SELECT [StageId], [Number], N'Completed rows require CompletionNotes and CompletedAt.'
    FROM #ResolvedSeed
    WHERE [StatusId] = 6
      AND (
            [CompletionNotes] IS NULL
            OR LEN(LTRIM(RTRIM([CompletionNotes]))) = 0
            OR [CompletedAtUtc] IS NULL
          );

    IF EXISTS (SELECT 1 FROM @Invalid)
    BEGIN
        SELECT [StageId], [Number], [Reason]
        FROM @Invalid
        ORDER BY [StageId], [Reason];

        THROW 52031, 'Seed staging contains invalid rows. Correct the staging data and run the import again.', 1;
    END;

    DECLARE @Inserted TABLE
    (
        [WorkOrderId] UNIQUEIDENTIFIER NOT NULL,
        [Number] NVARCHAR(20) NOT NULL
    );

    BEGIN TRANSACTION;

    INSERT INTO [mwo].[WorkOrder]
    (
        [Number],
        [Title],
        [Description],
        [CategoryId],
        [PriorityId],
        [Plant],
        [Line],
        [AssetTag],
        [RequesterUserId],
        [TechnicianUserId],
        [SupervisorUserId],
        [DueDate],
        [HoldReason],
        [WorkPerformed],
        [DowntimeMinutes],
        [CompletionNotes],
        [StatusId],
        [CreatedAt],
        [CompletedAt]
    )
    OUTPUT
        inserted.[WorkOrderId],
        inserted.[Number]
    INTO @Inserted
    SELECT
        src.[Number],
        src.[Title],
        src.[Description],
        src.[CategoryId],
        src.[PriorityId],
        src.[Plant],
        src.[Line],
        src.[AssetTag],
        src.[RequesterUserId],
        src.[TechnicianUserId],
        src.[SupervisorUserId],
        src.[DueDate],
        src.[HoldReason],
        src.[WorkPerformed],
        src.[DowntimeMinutes],
        src.[CompletionNotes],
        src.[StatusId],
        src.[CreatedAtUtc],
        src.[CompletedAtUtc]
    FROM #ResolvedSeed src
    WHERE NOT EXISTS
    (
        SELECT 1
        FROM [mwo].[WorkOrder] w
        WHERE w.[Number] = src.[Number]
    );

    INSERT INTO [mwo].[WorkOrderHistory]
    (
        [WorkOrderId],
        [OccurredAt],
        [ChangedByUserId],
        [ActionCode],
        [ActionDisplayName],
        [FromStatusId],
        [ToStatusId],
        [FieldName],
        [OldValue],
        [NewValue],
        [Comment],
        [ImportBatchId]
    )
    SELECT
        i.[WorkOrderId],
        rs.[CreatedAtUtc],
        @ImportedByUserId,
        'SeedImport',
        N'Seed Import',
        NULL,
        rs.[StatusId],
        NULL,
        NULL,
        NULL,
        CASE
            WHEN rs.[CancellationComment] IS NOT NULL
                THEN N'Seed import snapshot from mwo-seed.csv. Cancellation comment: ' + rs.[CancellationComment]
            ELSE N'Seed import snapshot from mwo-seed.csv.'
        END,
        @BatchId
    FROM @Inserted i
    INNER JOIN #ResolvedSeed rs
        ON rs.[Number] = i.[Number];

    UPDATE s
    SET
        [ProcessedAt] = SYSUTCDATETIME(),
        [ProcessedResult] = CASE WHEN i.[WorkOrderId] IS NULL THEN N'SkippedExists' ELSE N'Inserted' END,
        [ProcessedBatchId] = @BatchId,
        [ImportedWorkOrderId] = i.[WorkOrderId]
    FROM [mwo].[WorkOrderSeedStaging] s
    INNER JOIN #ResolvedSeed rs
        ON rs.[StageId] = s.[StageId]
    LEFT JOIN @Inserted i
        ON i.[Number] = rs.[Number]
    WHERE s.[ProcessedAt] IS NULL;

    EXEC [mwo].[usp_ReconcileWorkOrderNumberAllocator];

    COMMIT TRANSACTION;

    SELECT
        [ProcessedResult],
        COUNT(*) AS [RowCount]
    FROM [mwo].[WorkOrderSeedStaging]
    WHERE [ProcessedBatchId] = @BatchId
    GROUP BY [ProcessedResult]
    ORDER BY [ProcessedResult];
END
GO

/* ============================================================
   Helpful view
   ============================================================ */

CREATE OR ALTER VIEW [mwo].[vw_WorkOrderList]
AS
SELECT
    w.[WorkOrderId],
    w.[Number],
    w.[Title],
    w.[Description],
    c.[Code] AS [CategoryCode],
    c.[DisplayName] AS [CategoryName],
    p.[Code] AS [PriorityCode],
    p.[DisplayName] AS [PriorityName],
    s.[Code] AS [StatusCode],
    s.[DisplayName] AS [StatusName],
    w.[Plant],
    w.[Line],
    w.[AssetTag],
    w.[RequesterUserId],
    req.[DisplayName] AS [RequesterName],
    req.[Email] AS [RequesterEmail],
    w.[TechnicianUserId],
    tech.[DisplayName] AS [TechnicianName],
    tech.[Email] AS [TechnicianEmail],
    w.[SupervisorUserId],
    sup.[DisplayName] AS [SupervisorName],
    sup.[Email] AS [SupervisorEmail],
    w.[DueDate],
    w.[CreatedAt],
    w.[CompletedAt],
    CASE
        WHEN w.[DueDate] < CONVERT(DATE, SYSUTCDATETIME()) AND s.[IsFinal] = 0 THEN CAST(1 AS BIT)
        ELSE CAST(0 AS BIT)
    END AS [IsOverdue]
FROM [mwo].[WorkOrder] w
INNER JOIN [ref].[WorkOrderCategory] c
    ON c.[CategoryId] = w.[CategoryId]
INNER JOIN [ref].[WorkOrderPriority] p
    ON p.[PriorityId] = w.[PriorityId]
INNER JOIN [ref].[WorkOrderStatus] s
    ON s.[StatusId] = w.[StatusId]
INNER JOIN [mwo].[AppUser] req
    ON req.[AppUserId] = w.[RequesterUserId]
LEFT JOIN [mwo].[AppUser] tech
    ON tech.[AppUserId] = w.[TechnicianUserId]
LEFT JOIN [mwo].[AppUser] sup
    ON sup.[AppUserId] = w.[SupervisorUserId];
GO

/* ============================================================
   Embedded seed data from mwo-seed.csv
   ============================================================ */

MERGE [mwo].[AppUser] AS target
USING
(
    VALUES
        (N'requester-a',  N'Requester A',  N'requester-a@acme.test'),
        (N'requester-b',  N'Requester B',  N'requester-b@acme.test'),
        (N'technician-a', N'Technician A', N'technician-a@acme.test'),
        (N'technician-b', N'Technician B', N'technician-b@acme.test'),
        (N'technician-c', N'Technician C', N'technician-c@acme.test'),
        (N'supervisor-a', N'Supervisor A', N'supervisor-a@acme.test'),
        (N'supervisor-b', N'Supervisor B', N'supervisor-b@acme.test'),
        (N'mwo-bootstrap', N'MWO Bootstrap Import', N'mwo-bootstrap@acme.test')
) AS source ([UserName], [DisplayName], [Email])
ON target.[Email] = source.[Email]
WHEN MATCHED THEN
    UPDATE SET
        [UserName] = source.[UserName],
        [DisplayName] = source.[DisplayName],
        [ModifiedAt] = SYSUTCDATETIME()
WHEN NOT MATCHED THEN
    INSERT
    (
        [UserName],
        [DisplayName],
        [Email],
        [ProviderName],
        [ProviderIssuer],
        [ProviderSubject],
        [PasswordHash],
        [IsActive],
        [CreatedAt],
        [ModifiedAt]
    )
    VALUES
    (
        source.[UserName],
        source.[DisplayName],
        source.[Email],
        N'LocalSeed',
        NULL,
        NULL,
        NULL,
        1,
        SYSUTCDATETIME(),
        SYSUTCDATETIME()
    );
GO

;WITH DesiredUserRoles AS
(
    SELECT u.[AppUserId], r.[AppRoleId]
    FROM [mwo].[AppUser] u
    INNER JOIN [mwo].[AppRole] r
        ON u.[Email] = N'requester-a@acme.test' AND r.[Code] = 'Mwo.Requester'
    UNION ALL
    SELECT u.[AppUserId], r.[AppRoleId]
    FROM [mwo].[AppUser] u
    INNER JOIN [mwo].[AppRole] r
        ON u.[Email] = N'requester-b@acme.test' AND r.[Code] = 'Mwo.Requester'
    UNION ALL
    SELECT u.[AppUserId], r.[AppRoleId]
    FROM [mwo].[AppUser] u
    INNER JOIN [mwo].[AppRole] r
        ON u.[Email] IN (N'technician-a@acme.test', N'technician-b@acme.test', N'technician-c@acme.test')
       AND r.[Code] IN ('Mwo.Requester', 'Mwo.Technician')
    UNION ALL
    SELECT u.[AppUserId], r.[AppRoleId]
    FROM [mwo].[AppUser] u
    INNER JOIN [mwo].[AppRole] r
        ON u.[Email] IN (N'supervisor-a@acme.test', N'supervisor-b@acme.test')
       AND r.[Code] IN ('Mwo.Requester', 'Mwo.Technician', 'Mwo.Supervisor')
)
MERGE [mwo].[AppUserRole] AS target
USING DesiredUserRoles AS source
    ON target.[AppUserId] = source.[AppUserId]
   AND target.[AppRoleId] = source.[AppRoleId]
WHEN NOT MATCHED THEN
    INSERT ([AppUserId], [AppRoleId], [GrantedAt], [GrantedByUserId])
    VALUES (source.[AppUserId], source.[AppRoleId], SYSUTCDATETIME(), NULL);
GO

TRUNCATE TABLE [mwo].[WorkOrderSeedStaging];
GO

INSERT INTO [mwo].[WorkOrderSeedStaging]
(
    [Number],
    [Title],
    [Description],
    [Category],
    [Priority],
    [Plant],
    [Line],
    [AssetTag],
    [Requester],
    [Technician],
    [Supervisor],
    [DueDate],
    [HoldReason],
    [WorkPerformed],
    [DowntimeMinutes],
    [CompletionNotes],
    [Status],
    [CreatedAt],
    [CompletedAt],
    [CancellationComment]
)
VALUES
(N'MWO-2026-0001', N'Press hydraulic leak', N'A fictional press showed oil under the cylinder after the morning shift.', N'Hydraulic', N'High', N'Acme Rockets - Plant 1', N'Press Line A', N'AT-1001', N'requester-a@acme.test', N'technician-a@acme.test', N'supervisor-a@acme.test', N'2026-09-20', NULL, N'Replaced the cylinder seal and refilled the hydraulic oil.', N'90', N'Fifty test cycles ran with no leak.', N'Completed', N'2026-09-01T09:00:00Z', N'2026-09-17T15:00:00Z', NULL),
(N'MWO-2026-0002', N'Conveyor belt noise', N'A noise was reported on a fictional conveyor belt.', N'Mechanical', N'Low', N'Acme Rockets - Plant 1', N'Conveyor Line A', N'AT-1002', N'requester-b@acme.test', N'technician-b@acme.test', N'supervisor-b@acme.test', N'2026-09-22', NULL, NULL, NULL, NULL, N'Cancelled', N'2026-09-03T10:00:00Z', NULL, N'Duplicate of a request raised separately.'),
(N'MWO-2026-0003', N'Spray booth fan vibration', N'The extraction fan in a fictional spray booth vibrated during operation.', N'Mechanical', N'Medium', N'Acme Rockets - Plant 2', N'Coating Line A', N'AT-1003', N'requester-a@acme.test', N'technician-c@acme.test', N'supervisor-a@acme.test', N'2026-09-28', NULL, N'Rebalanced the fan and replaced two bearings.', N'240', N'Vibration stayed within limits after a two-hour run.', N'Completed', N'2026-09-10T08:30:00Z', N'2026-10-03T14:00:00Z', NULL),
(N'MWO-2026-0004', N'Reported lighting fault', N'A lighting fault was reported for a fictional packing area.', N'Facility', N'Low', N'Acme Rockets - Plant 2', N'Packaging Line A', N'AT-1004', N'requester-b@acme.test', N'technician-a@acme.test', N'supervisor-b@acme.test', N'2026-10-22', NULL, NULL, NULL, NULL, N'Cancelled', N'2026-10-01T11:00:00Z', NULL, N'The report came from a training exercise.'),
(N'MWO-2026-0005', N'Weld clamp slipping', N'A clamp in a fictional weld cell slipped between cycles.', N'Mechanical', N'High', N'Acme Rockets - Plant 1', N'Weld Cell B', N'AT-1005', N'requester-a@acme.test', N'technician-b@acme.test', N'supervisor-a@acme.test', N'2026-11-15', NULL, N'Replaced the clamp pad and tightened the mount.', N'45', NULL, N'ReadyForReview', N'2026-10-12T09:15:00Z', NULL, NULL),
(N'MWO-2026-0006', N'Label printer jams', N'A fictional label printer jammed several times per shift.', N'Electrical', N'High', N'Acme Rockets - Plant 2', N'Packaging Line A', N'AT-1006', N'requester-b@acme.test', N'technician-c@acme.test', N'supervisor-b@acme.test', N'2026-11-25', NULL, N'Cleaned the feed path and replaced the roller.', N'30', NULL, N'ReadyForReview', N'2026-10-20T13:00:00Z', NULL, NULL),
(N'MWO-2026-0007', N'Chiller temperature drift', N'A fictional chiller drifted above its set temperature.', N'Facility', N'Medium', N'Acme Rockets - Plant 1', N'Utilities', N'AT-1007', N'requester-a@acme.test', N'technician-a@acme.test', N'supervisor-a@acme.test', N'2026-12-03', NULL, NULL, NULL, NULL, N'InProgress', N'2026-10-25T08:00:00Z', NULL, NULL),
(N'MWO-2026-0008', N'Charger not charging', N'A fictional forklift charger did not start a charge cycle.', N'Electrical', N'Emergency', N'Acme Rockets - Plant 1', N'Receiving A', N'AT-1008', N'requester-b@acme.test', N'technician-b@acme.test', N'supervisor-b@acme.test', N'2026-11-25', NULL, NULL, NULL, NULL, N'Open', N'2026-10-28T10:20:00Z', NULL, NULL),
(N'MWO-2026-0009', N'Air compressor pressure low', N'A fictional compressor could not hold its target pressure.', N'Mechanical', N'High', N'Acme Rockets - Plant 2', N'Utilities', N'AT-1009', N'requester-a@acme.test', N'technician-c@acme.test', N'supervisor-a@acme.test', N'2026-11-27', NULL, NULL, NULL, NULL, N'InProgress', N'2026-11-01T09:45:00Z', NULL, NULL),
(N'MWO-2026-0010', N'Dock door sensor stuck', N'A sensor on a fictional dock door stayed in the closed state.', N'Electrical', N'Medium', N'Acme Rockets - Plant 2', N'Packaging Line B', N'AT-1010', N'requester-b@acme.test', N'technician-a@acme.test', N'supervisor-b@acme.test', N'2026-11-30', N'Waiting for a replacement sensor.', NULL, NULL, NULL, N'OnHold', N'2026-11-03T14:15:00Z', NULL, NULL),
(N'MWO-2026-0011', N'Wrapper film tension', N'A fictional pallet wrapper applied uneven film tension.', N'Mechanical', N'Medium', N'Acme Rockets - Plant 1', N'Assembly Line A', N'AT-1011', N'requester-a@acme.test', N'technician-b@acme.test', N'supervisor-a@acme.test', N'2026-12-15', NULL, NULL, NULL, NULL, N'InProgress', N'2026-11-05T11:30:00Z', NULL, NULL),
(N'MWO-2026-0012', N'Crane limit switch', N'A limit switch on a fictional overhead crane did not stop travel.', N'Electrical', N'Emergency', N'Acme Rockets - Plant 1', N'Fabrication A', N'AT-1012', N'requester-b@acme.test', N'technician-c@acme.test', N'supervisor-b@acme.test', N'2026-12-18', NULL, N'Replaced the limit switch and tested the stop positions.', N'120', NULL, N'ReadyForReview', N'2026-11-07T08:40:00Z', NULL, NULL),
(N'MWO-2026-0013', N'Coolant pump noise', N'A fictional coolant pump made a grinding noise.', N'Hydraulic', N'Medium', N'Acme Rockets - Plant 2', N'Assembly Line C', N'AT-1013', N'requester-a@acme.test', N'technician-a@acme.test', N'supervisor-a@acme.test', N'2026-12-12', NULL, NULL, NULL, NULL, N'InProgress', N'2026-11-10T09:10:00Z', NULL, NULL),
(N'MWO-2026-0014', N'Hand dryer out of order', N'A fictional hand dryer in the packing area did not start.', N'Facility', N'Medium', N'Acme Rockets - Plant 2', N'Packaging Line B', N'AT-1014', N'requester-b@acme.test', N'technician-b@acme.test', N'supervisor-b@acme.test', N'2026-12-01', NULL, NULL, NULL, NULL, N'Open', N'2026-11-14T12:00:00Z', NULL, NULL),
(N'MWO-2026-0015', N'Gripper false fault', N'A fictional robot gripper raised repeated false faults.', N'Electrical', N'Low', N'Acme Rockets - Plant 1', N'Fabrication B', N'AT-1015', N'requester-a@acme.test', N'technician-c@acme.test', N'supervisor-a@acme.test', N'2026-12-20', NULL, NULL, NULL, NULL, N'InProgress', N'2026-11-16T10:00:00Z', NULL, NULL),
(N'MWO-2026-0016', N'Heater tripping', N'A fictional paint line heater tripped its breaker.', N'Electrical', N'High', N'Acme Rockets - Plant 2', N'Coating Line A', N'AT-1016', N'requester-b@acme.test', N'technician-a@acme.test', N'supervisor-b@acme.test', N'2026-12-23', N'Waiting for the next maintenance window.', NULL, NULL, NULL, N'OnHold', N'2026-11-18T15:25:00Z', NULL, NULL),
(N'MWO-2026-0017', N'Dust extractor filter blocked', N'A fictional dust extractor showed a blocked filter alarm.', N'Facility', N'Low', N'Acme Rockets - Plant 2', N'Packaging Line A', N'AT-1017', N'requester-a@acme.test', N'technician-b@acme.test', N'supervisor-a@acme.test', N'2026-12-02', NULL, NULL, NULL, NULL, N'Open', N'2026-11-20T08:50:00Z', NULL, NULL),
(N'MWO-2026-0018', N'Test bench calibration', N'A fictional test bench was due for calibration.', N'Mechanical', N'Low', N'Acme Rockets - Plant 1', N'Training Bay', N'AT-1018', N'requester-b@acme.test', N'technician-c@acme.test', N'supervisor-b@acme.test', N'2026-12-05', NULL, NULL, NULL, NULL, N'Open', N'2026-11-22T13:30:00Z', NULL, NULL),
(N'MWO-2026-0019', N'Mezzanine guard rail loose', N'A fictional guard rail on a mezzanine moved when touched.', N'Facility', N'Medium', N'Acme Rockets - Plant 1', N'Receiving A', N'AT-1019', N'requester-a@acme.test', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Draft', N'2026-11-25T09:00:00Z', NULL, NULL),
(N'MWO-2026-0020', N'Strobe light not flashing', N'A fictional warning strobe did not flash during a test.', N'Electrical', N'Low', N'Acme Rockets - Plant 2', N'Packaging Line B', N'AT-1020', N'requester-b@acme.test', N'technician-a@acme.test', N'supervisor-b@acme.test', N'2026-12-31', NULL, NULL, NULL, NULL, N'Draft', N'2026-11-26T14:20:00Z', NULL, NULL);
GO

DECLARE @BootstrapUserId UNIQUEIDENTIFIER =
(
    SELECT [AppUserId]
    FROM [mwo].[AppUser]
    WHERE [Email] = N'mwo-bootstrap@acme.test'
);

EXEC [mwo].[usp_ImportSeedWorkOrders_FromStaging]
    @ImportedByUserId = @BootstrapUserId;
GO

EXEC [mwo].[usp_ReconcileWorkOrderNumberAllocator];
GO

SELECT s.[Code] AS [Status], COUNT(*) AS [Count]
FROM [mwo].[WorkOrder] w
INNER JOIN [ref].[WorkOrderStatus] s
    ON s.[StatusId] = w.[StatusId]
GROUP BY s.[Code]
ORDER BY s.[Code];

SELECT [CalendarYear], [NextSequence]
FROM [mwo].[WorkOrderNumberAllocator]
WHERE [CalendarYear] = 2026;
GO