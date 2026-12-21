# AWS Backup verification

Reference time: 2026-10-02 00:00 UTC | Freshness threshold: 36 h | Failed-jobs window: 2026-10

**5 resource(s): 1 stale (>36 h), 1 without recovery point; 0 failed job(s) in 2026-10**

## Latest recovery point per resource

| Resource | Type | Last recovery point (UTC) | Age (h) | Status |
|---|---|---|---|---|
| audit-log | DynamoDB |  |  | NO_BACKUP |
| vol-reports | EBS | 2026-09-26T14:00:00Z | 130 | STALE |
| orders-db | RDS | 2026-10-01T15:00:00Z | 9 | OK |
| shared-files | EFS | 2026-10-01T02:00:00Z | 22 | OK |
| vol-app-01 | EBS | 2026-10-01T14:30:00Z | 9.5 | OK |

## Failed jobs

No failed jobs in the window.