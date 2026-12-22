# AWS Backup verification

Reference time: 2026-10-02 00:00 UTC | Freshness threshold: 48 h | Failed-jobs window: 2026-09

**5 resource(s): 1 stale (>48 h), 0 without recovery point; 2 failed job(s) in 2026-09**

## Latest recovery point per resource

| Resource | Type | Last recovery point (UTC) | Age (h) | Status |
|---|---|---|---|---|
| vol-reports | EBS | 2026-09-26T14:00:00Z | 130 | STALE |
| audit-log | DynamoDB | 2026-10-01T04:00:00Z | 20 | OK |
| orders-db | RDS | 2026-10-01T15:00:00Z | 9 | OK |
| shared-files | EFS | 2026-10-01T02:00:00Z | 22 | OK |
| vol-app-01 | EBS | 2026-10-01T14:30:00Z | 9.5 | OK |

## Failed jobs

| Job | Resource | Created (UTC) | Message |
|---|---|---|---|
| job-0001 | orders-db | 2026-09-14T03:00:00Z | Insufficient permissions on the backup role |
| job-0002 | vol-app-01 | 2026-09-27T03:30:00Z | Snapshot timed out |