# Evidence index

Generated: 2026-10-06 | Evidence folders: **6** | Run OK: **5** | Run FAILED: **1** | Integrity valid: **6/6**

| Date | Control | Name | Period | Result | Findings | Integrity | Files | Manifest SHA-256 |
|---|---|---|---|---|---|---|---|---|
| 2026-10-02_2 | CTRL-004 | Respaldos: frescura de los últimos puntos de recuperación | 2026-10-02 | OK | 1 | Valid | 4 | `9b861e658dbe7740` |
| 2026-10-02 | CTRL-002 | Respaldos: trabajos fallidos del mes anterior | 2026-10 | OK | 3 | Valid | 4 | `f8b68c96e0b979c1` |
| 2026-10-02 | CTRL-004 | Respaldos: frescura de los últimos puntos de recuperación | 2026-10-01 | OK | 1 | Valid | 4 | `f987dc2042c12049` |
| 2026-10-01 | CTRL-001 | Credenciales IAM sin uso por más de 90 días | 2026-10 | OK | 4 | Valid | 4 | `c97792b5e73825f4` |
| 2026-10-01 | CTRL-003 | Inventario de llaves SSH de EC2 | 2026-Q4 | OK | 2 | Valid | 3 | `e422ba3721d91e3d` |
| 2026-10-01 | CTRL-004 | Respaldos: frescura de los últimos puntos de recuperación | 2026-10-01 | FAILED |  | Valid | 0 | `7d5f8a26c85043f0` |

## File hashes (SHA-256)

### CTRL-004 - Respaldos: frescura de los últimos puntos de recuperación (2026-10-02_2) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| backup-failed-jobs.csv | 65 | `4b4a7bd9641d63c3b4365190b9821aff5cbb63f515c8d3aaa8dce82ab4f5d3d6` |
| backup-last-recovery-points.csv | 465 | `90895f7035e6108dc6ef17e770c3a66540c4f63c0abb9285e6f8da3e4800b189` |
| findings.json | 624 | `b1071d4cf6a67d9a8755a89d382c79b9e576e6a93ce0b9017f1fa9b5199cdf13` |
| summary.md | 667 | `a895be61611729291e4c1c055d74b73687c019325f3f4e7fcc4d93b2bb9911b4` |

### CTRL-002 - Respaldos: trabajos fallidos del mes anterior (2026-10-02) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| backup-failed-jobs.csv | 263 | `0f51421efa4035cb2e8b7e74bf70feed8288d8fc42fdcdcb65b8e7c1bf1e1300` |
| backup-last-recovery-points.csv | 465 | `90895f7035e6108dc6ef17e770c3a66540c4f63c0abb9285e6f8da3e4800b189` |
| findings.json | 1305 | `1aa9803ed9321ef1c4a252b63bfa27a8e4a173f77878a7ead90bc07859f90629` |
| summary.md | 864 | `81f458c3609ff27f0f325dc22ddf00606a9f2799f5c282cd2522280a17917557` |

### CTRL-004 - Respaldos: frescura de los últimos puntos de recuperación (2026-10-02) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| backup-failed-jobs.csv | 65 | `4b4a7bd9641d63c3b4365190b9821aff5cbb63f515c8d3aaa8dce82ab4f5d3d6` |
| backup-last-recovery-points.csv | 465 | `90895f7035e6108dc6ef17e770c3a66540c4f63c0abb9285e6f8da3e4800b189` |
| findings.json | 624 | `b1071d4cf6a67d9a8755a89d382c79b9e576e6a93ce0b9017f1fa9b5199cdf13` |
| summary.md | 667 | `a895be61611729291e4c1c055d74b73687c019325f3f4e7fcc4d93b2bb9911b4` |

### CTRL-001 - Credenciales IAM sin uso por más de 90 días (2026-10-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| credential-report.raw.csv | 1100 | `1047700bdd46f48cd8d5bd38bcb4c987044a76e5d76384361a8851e9908cdda1` |
| findings.json | 1535 | `bdf64c33d2d6cd3177d3217468d0591aff1092cfaae7d4138ebce277d1194d20` |
| iam-unused-credentials.csv | 357 | `8cab0adb8c23aeb86c4c3f757952c1da60c68860134611fed46bf383c4b6281c` |
| summary.md | 558 | `407eabca19b8905d6e1f301c99a3708cadc285ed3acfc63d97ce519bce6a3efe` |

### CTRL-003 - Inventario de llaves SSH de EC2 (2026-10-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| ec2-keypairs.csv | 401 | `cee36a6d64e64cf5b977919f5679607971d1c6ea0c636326faec239b7f3b3d43` |
| findings.json | 772 | `754fab695b61d799519e531d57ef1191af291b9f54370959aea9acc009d4ebd9` |
| summary.md | 507 | `20f9ee943eef28693ccdd9fdf3142488f6600c5fa51322d157899474ce48f156` |

### CTRL-004 - Respaldos: frescura de los últimos puntos de recuperación (2026-10-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|

To verify: `Test-EvidenceIntegrity -Root <root>` recomputes every hash against its manifest.