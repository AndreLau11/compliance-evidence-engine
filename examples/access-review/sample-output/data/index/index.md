# Evidence index

Generated: 2027-02-15 | Evidence folders: **2** | Run OK: **2** | Run FAILED: **0** | Integrity valid: **2/2**

| Date | Control | Name | Period | Result | Findings | Integrity | Files | Manifest SHA-256 |
|---|---|---|---|---|---|---|---|---|
| 2027-02-15 | ACCESS-REVIEW | Quarterly access review | 2027-Q1 | OK | 24 | Valid | 12 | `39152c4c9e96d2d8` |
| 2027-02-01 | ACCESS-REVIEW | Quarterly access review | 2027-Q1 | OK |  | Valid | 10 | `31c9f467adff3c8e` |

## File hashes (SHA-256)

### ACCESS-REVIEW - Quarterly access review (2027-02-15) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| accounts-normalized.csv | 3696 | `25e8fa1fba9a822a78a7bb2b11891df9347de71009a64e8acf4286ce593f8728` |
| cross-check.csv | 3434 | `2157007d134cfe15f7e52ad15ab27480e5113106631d348b4a71434802f2c501` |
| findings.csv | 7809 | `3e721bdb734821ab1df4157b2cdaa81ea519e1917007bbd5a47ba8c8861044b3` |
| followup.csv | 1053 | `b354ce7028912ba320627b3aea0c335fef34e96a7fd3f7512d54d036dde47e73` |
| responses/cloud-access-2027-02-01.csv | 736 | `8ba0ff4808f6bb7f7dcb46d4f953284b8bcbe1e19fd89b69cf46a92b840d3a2f` |
| responses/code-members-2027-02-01.csv | 233 | `adbbd5d32f938d796bc34bab9ff273db2a1a904d34558f512b7556de9d4bccb4` |
| responses/directory-users-2027-02-01.csv | 737 | `5c47266df3d20566ff8cdbec026d4dd902f5523a7439f0aa37240c06801925ed` |
| responses/edge-members-2027-02-01.csv | 145 | `418754fed367c47fa86249f26526f020b26aa2350c8a5ff64370c14ccebc1adf` |
| responses/registry-2027-02-01.csv | 510 | `2efb64f0096cf9909deabedf9bbae564af91c0433f45d89f2a361fbdf642fa09` |
| responses/root-summary-2027-02-01.csv | 141 | `37572083816cd761ffc265b957731fda06f8db9e3bf794333a09686a98ca58e0` |
| responses/tickets-users-2027-02-01.csv | 492 | `2858f46f8222245e8945ab28f5e75392aa2ec33a0fbc6e541f25551cec3de194` |
| summary.md | 8612 | `97f333cb84dfa12057da04a911264330215e1c946a990f70e088d543fabd8b3b` |

### ACCESS-REVIEW - Quarterly access review (2027-02-01) - Valid

| File | Bytes | SHA-256 |
|---|---|---|
| requests.csv | 854 | `347041ad0bbe168b9d642edab799bacbcb1775bd58bf77c7329b5f8a2fd155e2` |
| requests/alice.eml | 1249 | `d0b8d348a0f5b21cff98d544f81a8b6d1d82759b3205f92e80f497cdbc180a57` |
| requests/alice.md | 1083 | `4ae895c8d5a4e149d06bba9edc8617c3a8005e43ebdddefa1be8993eadd31714` |
| requests/bob.eml | 1215 | `fe1e00b7c675382f594846b90ad33844fa677261b4b7656411e019edacb72e91` |
| requests/bob.md | 1047 | `44c15ea3125da3018e54b6bf302a9a4d80f2e1d87e93130d35a5b413bd374cd8` |
| requests/carol.eml | 1051 | `a1e7f6c76c259222091c3579f10372711469eb27c357aeaf334a79cf4a002750` |
| requests/carol.md | 889 | `a52de9b3e0f6067566ee4fab0a9ea21a3670811cddf3da9fbd7276c66f15142e` |
| requests/dave.eml | 1224 | `8e8dd4f67972efb66fb2c5d1f362128d9a1a1435c4faf7ca90d1ae852c28d232` |
| requests/dave.md | 1056 | `edab7442ef74d6ec596f3efe0ea29b58aee80de0cba383455a4ed8be998387ef` |
| summary.md | 702 | `493fe5430083b81ef10478b005dd86f60fd57c6ac97cd20fd6b5dec818eeea2a` |

To verify: `Test-EvidenceIntegrity -Root <root>` recomputes every hash against its manifest.