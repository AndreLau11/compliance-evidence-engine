# Evidence index

Generated: 2026-10-06 | Evidence folders: **6** | Run OK: **5** | Run FAILED: **1** | Integrity valid: **6/6**

| Date | Control | Name | Period | Result | Findings | Integrity | Files | Manifest SHA-256 |
|---|---|---|---|---|---|---|---|---|
| 2026-10-02_2 | CTRL-004 | Backups: freshness of the latest recovery points | 2026-10-02 | OK | 2 | Valid | 3 | `9b8e394a493607af` |
| 2026-10-02 | CTRL-002 | Backups: failed jobs of the previous month | 2026-10 | OK | 4 | Valid | 3 | `ad9d44ec560b113f` |
| 2026-10-02 | CTRL-004 | Backups: freshness of the latest recovery points | 2026-10-01 | OK | 2 | Valid | 3 | `fb2bf4ea15245125` |
| 2026-10-01 | CTRL-001 | IAM credentials unused for more than 90 days | 2026-10 | OK | 4 | Valid | 3 | `4376598735ab26e6` |
| 2026-10-01 | CTRL-003 | EC2 key pair inventory | 2026-Q4 | OK | 2 | Valid | 2 | `206d73ee98aad280` |
| 2026-10-01 | CTRL-004 | Backups: freshness of the latest recovery points | 2026-10-01 | FAILED |  | Valid | 0 | `c7d0f751575204c6` |

## File hashes (SHA-256)

### CTRL-004 - Backups: freshness of the latest recovery points (2026-10-02_2) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| backup-failed-jobs.csv | 65 | `4b4a7bd9641d63c3b4365190b9821aff5cbb63f515c8d3aaa8dce82ab4f5d3d6` |
| backup-last-recovery-points.csv | 448 | `3bd96b2974c88f5be860e9aed46fe164ac1c3daf33c634a96ec0b418489e35f3` |
| summary.md | 652 | `037d1fa6cc0dbcf25a8ff83c3335ef05e30c6b2af5aa542f318d4c208e7cb0fb` |

### CTRL-002 - Backups: failed jobs of the previous month (2026-10-02) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| backup-failed-jobs.csv | 263 | `0f51421efa4035cb2e8b7e74bf70feed8288d8fc42fdcdcb65b8e7c1bf1e1300` |
| backup-last-recovery-points.csv | 448 | `3bd96b2974c88f5be860e9aed46fe164ac1c3daf33c634a96ec0b418489e35f3` |
| summary.md | 849 | `7630aeefc1da680ad76fbafe5206bbb3d1f9865e475dcec4fd0870794b674b56` |

### CTRL-004 - Backups: freshness of the latest recovery points (2026-10-02) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| backup-failed-jobs.csv | 65 | `4b4a7bd9641d63c3b4365190b9821aff5cbb63f515c8d3aaa8dce82ab4f5d3d6` |
| backup-last-recovery-points.csv | 448 | `3bd96b2974c88f5be860e9aed46fe164ac1c3daf33c634a96ec0b418489e35f3` |
| summary.md | 652 | `037d1fa6cc0dbcf25a8ff83c3335ef05e30c6b2af5aa542f318d4c208e7cb0fb` |

### CTRL-001 - IAM credentials unused for more than 90 days (2026-10-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| credential-report.raw.csv | 1100 | `1047700bdd46f48cd8d5bd38bcb4c987044a76e5d76384361a8851e9908cdda1` |
| iam-unused-credentials.csv | 357 | `8cab0adb8c23aeb86c4c3f757952c1da60c68860134611fed46bf383c4b6281c` |
| summary.md | 558 | `407eabca19b8905d6e1f301c99a3708cadc285ed3acfc63d97ce519bce6a3efe` |

### CTRL-003 - EC2 key pair inventory (2026-10-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| ec2-keypairs.csv | 401 | `cee36a6d64e64cf5b977919f5679607971d1c6ea0c636326faec239b7f3b3d43` |
| summary.md | 507 | `20f9ee943eef28693ccdd9fdf3142488f6600c5fa51322d157899474ce48f156` |

### CTRL-004 - Backups: freshness of the latest recovery points (2026-10-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|

To verify: `Test-EvidenceIntegrity -Root <root>` recomputes every hash against its manifest.