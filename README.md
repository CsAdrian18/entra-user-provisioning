# Entra ID Bulk User Provisioning

[![CI](https://github.com/CsAdrian18/entra-user-provisioning/actions/workflows/ci.yml/badge.svg)](https://github.com/CsAdrian18/entra-user-provisioning/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-334155.svg)](./LICENSE)

PowerShell + Microsoft Graph SDK script that automates the **Joiner** stage of the Joiner–Mover–Leaver (JML) identity lifecycle from a CSV of new hires — with idempotent duplicate checks, `-WhatIf` dry-run support, department-to-group mapping, and CSV audit logging.

Companion to [entra-user-offboarding](https://github.com/CsAdrian18/entra-user-offboarding), which handles the **Leaver** side.

> [!IMPORTANT]
> **Sandbox / Test Tenant Only:** This repository ships strictly with synthetic Contoso sample data (`sample-newhires.csv`). Test against a personal Microsoft 365 / Entra ID sandbox tenant and always validate with `-WhatIf` before any live execution.

---

## Dry-Run Output (`-WhatIf` on Synthetic Contoso CSV)

<p align="center">
  <img src="./docs/screenshots/whatif-dry-run.svg" alt="New-EntraUsers.ps1 -WhatIf dry-run output and provisioning audit log preview" width="100%" />
</p>

---

## Why I Built It

In mid-to-large directories, onboarding a batch of new hires manually means repeating the same sequence of clicks — create the account, set `UsageLocation` so licensing doesn't fail, apply the license SKU, and add department security/distribution groups — for every person, every onboarding cycle. Manual clicks are slow, and one missed group or license turns into day-one access tickets.

`New-EntraUsers.ps1` turns that workflow into a single, repeatable, logged operation.

---

## How It Works

```mermaid
flowchart LR
    CSV["sample-newhires.csv\n(Name, Dept, Title, Location)"] --> CHECK{"UPN exists in\nEntra ID?"}
    CHECK -->|"Yes"| SKIP["Log [SKIPPED]\n(Idempotent — no duplicate)"]
    CHECK -->|"No"| CREATE["Create Entra User\n(Force password reset on 1st sign-in)"]
    CREATE --> LIC["Set UsageLocation &\nAssign License SKU"]
    LIC --> GRP["Map Department ->\nSecurity & M365 Groups"]
    GRP --> LOG["Append timestamped row\nto provisioning-log.csv"]
    SKIP --> LOG
```

| Step | Detail |
| :--- | :--- |
| **Idempotent UPN check** | Queries existing UPN first so re-running the same CSV safely skips already-created accounts. |
| **Create user** | Builds predictable `first.last@domain` UPN, sets display name, department, job title, `UsageLocation`, and a random temporary password with `ForceChangePasswordNextSignIn = $true`. |
| **Assign license** | Resolves the tenant's subscribed SKU once (e.g., `ENTERPRISEPACK`) and assigns it cleanly. |
| **Department group mapping** | Maps each department (`$DepartmentGroups`) to its baseline security and SSO groups. |
| **Dry-run (`-WhatIf`)** | Uses PowerShell `SupportsShouldProcess` so operators can preview every Graph mutation before touching a directory. |
| **CSV audit trail** | Writes every success, skip, dry-run, or error to a timestamped CSV (`provisioning-log.csv`, gitignored). |

---

## Tech & Requirements

- **PowerShell 7+** (`pwsh`)
- **Microsoft Graph PowerShell SDK:**
  ```powershell
  Install-Module Microsoft.Graph -Scope CurrentUser
  ```
- **Least-Privilege Delegated Scopes:** `User.ReadWrite.All`, `Group.ReadWrite.All`, `Organization.Read.All`

---

## Setup & Usage

```powershell
git clone https://github.com/CsAdrian18/entra-user-provisioning.git
cd entra-user-provisioning

# 1. Always validate with a dry run first (-WhatIf)
.\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv -WhatIf

# 2. Run against a personal test tenant with custom domain & SKU
.\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv `
    -UpnDomain "contoso.com" `
    -LicenseSku "ENTERPRISEPACK" `
    -LogPath ".\provisioning-log.csv"
```

### Input CSV Format (`sample-newhires.csv`)

```csv
FirstName,LastName,Department,JobTitle,UsageLocation
Jordan,Rivera,Engineering,Software Engineer I,US
Priya,Nair,Finance,Financial Analyst,US
```

---

## Project Status

**Status:** **Working** — validated with PowerShell AST checks in CI and tested against synthetic Contoso CSV inputs.

## What I Learned & Next Steps

- **What I learned:** Entra ID refuses license assignment (`Set-MgUserLicense`) unless `UsageLocation` (ISO 3166-1 alpha-2 country code like `US`) is populated on the user object first — baking `UsageLocation` directly into the CSV validation and user-creation payload eliminated the most common Graph provisioning failure. Wiring native `CmdletBinding(SupportsShouldProcess)` also made `-WhatIf` work consistently across user creation, licensing, and group membership calls.
- **Next steps:**
  - **Leaver stage:** Implemented in companion repo [entra-user-offboarding](https://github.com/CsAdrian18/entra-user-offboarding).
  - **Mover stage:** Add department-transfer diffing (remove prior department baseline groups, add new department groups).
  - Handle UPN collisions (e.g., two `Jordan Rivera` hires) with automatic middle-initial or numeric suffix fallback and manager (`Set-MgUserManagerByRef`) assignment.

---

## License

Released under the [MIT License](./LICENSE).
