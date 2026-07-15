# Entra ID Bulk User Provisioning

Automates the **Joiner** stage of the Joiner–Mover–Leaver (JML) identity lifecycle.
Given a CSV of new hires, this PowerShell script creates each account in
Microsoft Entra ID via the Microsoft Graph SDK, assigns a usage location and
license, adds the user to the right security/distribution groups based on their
department, and writes an auditable log of every action.

Built to replace the repetitive, error-prone manual steps that identity and
access teams perform every onboarding cycle.

---

## Why this exists

In a mid-to-large environment, onboarding a batch of new hires by hand means
repeating the same clicks — create the account, set usage location, assign a
license, add group memberships — for every person, every time. It's slow and
mistakes (a missed group, a wrong license) turn into access tickets later.

This script turns that into a single, repeatable, logged operation:

```
CSV of new hires  ──►  Create user  ──►  Assign license  ──►  Add to groups  ──►  Audit log
```

---

## What it does

| Step | Detail |
|------|--------|
| **Create user** | Builds a predictable UPN (`first.last@domain`), sets display name, department, job title, usage location, and a force-change temporary password. |
| **Skip duplicates** | Checks for an existing UPN first, so re-running the same CSV won't create duplicate accounts. |
| **Assign license** | Resolves the tenant's license SKU once and assigns it (e.g. Office 365 E3). |
| **Group membership** | Maps each department to its correct security/distribution groups (VPN, SSO apps, SharePoint sites, etc.) and adds the user to each. |
| **Audit log** | Every action — success, skip, or error — is written to a timestamped CSV for review. |
| **Dry run** | Full `-WhatIf` support to preview exactly what would happen before touching the tenant. |

---

## Requirements

- PowerShell 7+
- [Microsoft Graph PowerShell SDK](https://learn.microsoft.com/powershell/microsoftgraph/installation)
  ```powershell
  Install-Module Microsoft.Graph -Scope CurrentUser
  ```
- Delegated permissions granted on first sign-in:
  `User.ReadWrite.All`, `Group.ReadWrite.All`, `Organization.Read.All`

---

## Usage

**Dry run (recommended first):**
```powershell
.\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv -WhatIf
```

**Live run:**
```powershell
.\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv
```

**Optional parameters:**
```powershell
.\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv `
    -UpnDomain "contoso.com" `
    -LicenseSku "ENTERPRISEPACK" `
    -LogPath ".\provisioning-log.csv"
```

---

## Input format

`sample-newhires.csv`:

```csv
FirstName,LastName,Department,JobTitle,UsageLocation
Jordan,Rivera,Engineering,Software Engineer I,US
Priya,Nair,Finance,Financial Analyst,US
```

Department drives group assignment. The mapping lives in the `$DepartmentGroups`
hashtable near the top of the script and is easy to extend.

---

## Sample output

```
[SUCCESS] CreateUser    jordan.rivera@contoso.com   Object ID 8f2c...
[SUCCESS] AssignLicense jordan.rivera@contoso.com   ENTERPRISEPACK
[SUCCESS] AddToGroups   jordan.rivera@contoso.com   All-Engineering
[SUCCESS] AddToGroups   jordan.rivera@contoso.com   VPN-Users
[SUCCESS] AddToGroups   jordan.rivera@contoso.com   GitHub-SSO
[SKIPPED] CreateUser    priya.nair@contoso.com      User already exists
```

---

## Safety notes

- Ships with **fake sample data only** (Contoso). Intended for a **test tenant**.
- Never run against production without change control, approval, and a validated dry run.
- Temporary passwords are randomly generated and force a reset at first sign-in.
  A production deployment should integrate a secrets vault or self-service reset.

---

## Roadmap

- [ ] **Mover** — attribute/department change handler (group add/remove on transfer)
- [ ] **Leaver** — offboarding: disable account, revoke sessions, strip group membership
- [ ] Manager assignment and dynamic group support
- [ ] Optional Teams/welcome email notification on successful provisioning

---

## License

MIT
