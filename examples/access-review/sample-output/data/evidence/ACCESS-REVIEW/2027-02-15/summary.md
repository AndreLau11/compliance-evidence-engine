# Access review 2027-Q1 - close

Cut-off date: **2027-02-15** | Inactivity threshold: **90 days** | Framework: ISO 27001:2022 A.5.18 / A.8.2 | SOC 2 CC6.2 / CC6.3

Findings: **24** (critical 5, high 6, medium 10, low 3) | Limitations: **0**

## Verdict by system

| System | Verdict | Detail | Source file |
|---|---|---|---|
| HR access registry | **REFERENCE** | 7 person(s) in registry-2027-02-01.csv | registry-2027-02-01.csv |
| Identity directory | **NON-COMPLIANT** | 1 critical, 1 high, 2 medium, 2 low | directory-users-2027-02-01.csv |
| DNS / edge console | **NON-COMPLIANT** | 0 critical, 1 high, 1 medium, 0 low | edge-members-2027-02-01.csv |
| Ticketing suite | **NON-COMPLIANT** | 1 critical, 0 high, 3 medium, 1 low | tickets-users-2027-02-01.csv |
| Source hosting | **NON-COMPLIANT** | 1 critical, 1 high, 1 medium, 0 low | code-members-2027-02-01.csv |
| Cloud accounts | **NON-COMPLIANT** | 2 critical, 3 high, 3 medium, 0 low | cloud-access-2027-02-01.csv |

## Findings

| Id | Severity | System | Rule | Finding | Action | Owner |
|---|---|---|---|---|---|---|
| Q1-001 | Critical | cloud | ROOT_NO_MFA | The root account of prod has NO MFA (get-account-summary: AccountMFAEnabled = 0). | Enable MFA on the root account now and keep its credentials in escrow. | Dave Devops |
| Q1-002 | Critical | cloud | ROOT_ACCESS_KEY | The root account of prod has an ACTIVE access key (get-account-summary: AccountAccessKeysPresent = 1). | Delete the root access key and use roles instead. | Dave Devops |
| Q1-003 | Critical | directory | TERMINATED_ACTIVE | Terminated in the registry but the account is still ACTIVE in Identity directory: Frank Former (frank.former@example.com). | Disable the account and review the activity after the termination date. Confirm the date with HR. | Alice Example |
| Q1-004 | Critical | tickets | TERMINATED_ACTIVE | Terminated in the registry but the account is still ACTIVE in Ticketing suite: Frank Former (frank.former@example.com). | Disable the account and review the activity after the termination date. Confirm the date with HR. | Bob Builder |
| Q1-005 | Critical | code | TERMINATED_ACTIVE | Terminated in the registry but the account is still ACTIVE in Source hosting: Frank Former (frankf). | Disable the account and review the activity after the termination date. Confirm the date with HR. | Bob Builder |
| Q1-006 | High | directory | NO_MFA | 1 active account(s) without MFA / 2FA in Identity directory: Carol Compliance (carol.compliance@example.com). | Enforce MFA / 2FA, or remove the account. Ask the owner to enable it and turn on the organisation-level requirement. | Alice Example |
| Q1-007 | High | edge | NO_MFA | 1 active account(s) without MFA / 2FA in DNS / edge console: Bob Builder (bob.builder@example.com). | Enforce MFA / 2FA, or remove the account. Ask the owner to enable it and turn on the organisation-level requirement. | Alice Example |
| Q1-008 | High | code | NO_MFA | 1 active account(s) without MFA / 2FA in Source hosting: Dave Devops (davedev). | Enforce MFA / 2FA, or remove the account. Ask the owner to enable it and turn on the organisation-level requirement. | Bob Builder |
| Q1-009 | High | cloud | NO_MFA | 1 active account(s) without MFA / 2FA in Cloud accounts: old-contractor. | Enforce MFA / 2FA, or remove the account. Ask the owner to enable it and turn on the organisation-level requirement. | Dave Devops |
| Q1-010 | High | cloud | ADMIN_DIRECT_NOT_REGISTERED | Privileged access assigned DIRECTLY and not recorded in the registry (Cloud accounts): Dave Devops - AdministratorAccess (direct) in prod. | Confirm the need with management; remove the direct privileged assignment or record it in the registry. | Carol Compliance |
| Q1-011 | High | cloud | PRIVILEGED_SERVICE_NO_OWNER | Privileged service / IAM accounts with no owner in Cloud accounts: legacy-deploy. | Assign an owner and scope the permissions; disable and delete it if nobody claims it. | Dave Devops |
| Q1-012 | Medium | directory | NOT_IN_REGISTRY | 1 active account(s) in Identity directory that match nobody in the registry: Mallory Unknown (mallory.unknown@example.com). | Identify the person and their manager; register the access or remove the account. | Carol Compliance |
| Q1-013 | Medium | directory | SERVICE_NO_OWNER | 1 service / IAM account(s) with no owner in Identity directory: Mailer service (svc-mailer@example.com). | Assign an owner (a tag or an entry in the registry); delete the accounts nobody claims. | Alice Example |
| Q1-014 | Medium | edge | ACCESS_NOT_REGISTERED | People with an account in DNS / edge console whose registry entry does not list that system: Bob Builder (bob.builder@example.com). | Record the access in the registry or remove it if it is not needed. | Carol Compliance |
| Q1-015 | Medium | tickets | ADMIN_NOT_REGISTERED | Administrator in Ticketing suite and the registry does not record an administrator role: Bob Builder (bob.builder@example.com) (Org admin). | Record the administrator role in the registry, or remove it if it is not needed. | Carol Compliance |
| Q1-016 | Medium | tickets | NOT_IN_REGISTRY | 1 active account(s) in Ticketing suite that match nobody in the registry: Heidi Hansen (heidi.hansen@example.com). | Identify the person and their manager; register the access or remove the account. | Carol Compliance |
| Q1-017 | Medium | tickets | ADMIN_UNUSED | Administrator accounts with no activity for more than 90 days in Ticketing suite: Heidi Hansen (heidi.hansen@example.com) [198 d]. | Confirm that the administrator role is still needed; if not, remove it. | Bob Builder |
| Q1-018 | Medium | code | NOT_IN_REGISTRY | 1 active account(s) in Source hosting that match nobody in the registry: random-contrib. | Identify the person and their manager; register the access or remove the account. | Carol Compliance |
| Q1-019 | Medium | cloud | ACCESS_NOT_REGISTERED | People with an account in Cloud accounts whose registry entry does not list that system: Bob Builder. | Record the access in the registry or remove it if it is not needed. | Carol Compliance |
| Q1-020 | Medium | cloud | SERVICE_UNUSED | Service / IAM accounts unused for more than 90 days in Cloud accounts: legacy-deploy [259 d]. | Disable, and after confirming with the integration owner, delete. | Dave Devops |
| Q1-021 | Medium | cloud | SERVICE_NO_OWNER | 1 service / IAM account(s) with no owner in Cloud accounts: old-contractor. | Assign an owner (a tag or an entry in the registry); delete the accounts nobody claims. | Dave Devops |
| Q1-022 | Low | directory | UNUSED_STALE | Accounts with no activity for more than 90 days in Identity directory: Erin Engineer (erin.engineer@example.com) [167 d]. | Confirm that the people still need the access; remove it otherwise. | Alice Example |
| Q1-023 | Low | directory | LEGACY_DOMAIN | Accounts in Identity directory outside the corporate domain: legacy domain: grace.gamma@example.net. | Confirm the domain is still under company control and migrate the accounts to the corporate domain. | Alice Example |
| Q1-024 | Low | tickets | UNUSED_STALE | Accounts with no activity for more than 90 days in Ticketing suite: Erin Engineer (erin.engineer@example.com) [136 d]. | Confirm that the people still need the access; remove it otherwise. | Bob Builder |

## Follow-up of the previous cycle

| Previous id | Severity | System | Rule | Status | Detail |
|---|---|---|---|---|---|
| Q4-001 | Critical | directory | TERMINATED_ACTIVE | Persists | Still present: frank.former@example.com. No longer present: ivan.ex@example.com. |
| Q4-002 | Critical | cloud | ROOT_NO_MFA | Corrected (verified 2027-02-15) | No longer present: staging; the rule fires for other cases (Q1-001). |
| Q4-003 | High | code | NO_MFA | Persists | Still present: davedev. No longer present: octo-fan. |
| Q4-004 | Medium | tickets | NOT_IN_REGISTRY | Persists | Still present: heidi.hansen@example.com. |
| Q4-005 | Low | directory | LEGACY_DOMAIN | Corrected (verified 2027-02-15) | No longer present: judy.old@example.net; the rule fires for other cases (Q1-023). |
| Q4-006 | Limitation | edge | NO_EVIDENCE | Corrected (verified 2027-02-15) | The rule no longer detects the case with this cycle's data. |

## Files used

- registry: registry-2027-02-01.csv
- directory: directory-users-2027-02-01.csv
- edge: edge-members-2027-02-01.csv
- tickets: tickets-users-2027-02-01.csv
- code: code-members-2027-02-01.csv
- cloud: cloud-access-2027-02-01.csv
- root: root-summary-2027-02-01.csv

The sealed hashes of every file in this folder are in `manifest.json`.
