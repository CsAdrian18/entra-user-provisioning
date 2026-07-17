<#
.SYNOPSIS
    Bulk-provisions new-hire user accounts in Microsoft Entra ID from a CSV file.

.DESCRIPTION
    Reads a CSV of new hires and, for each row, creates an Entra ID user via the
    Microsoft Graph PowerShell SDK, assigns a usage location, applies a license,
    and adds the user to the correct security/distribution groups based on their
    department. Every action is written to a timestamped log so the run can be
    audited. This is the "Joiner" half of the Joiner-Mover-Leaver (JML) lifecycle.

    The script is idempotent-friendly: if a user already exists (matched on UPN),
    it is skipped rather than duplicated.

.NOTES
    Author : Adrian Williams
    Requires: Microsoft.Graph PowerShell SDK  (Install-Module Microsoft.Graph)
    Scopes  : User.ReadWrite.All, Group.ReadWrite.All, Organization.Read.All

    SAFETY: This repo ships with FAKE sample data (Contoso). Point it at a test
    tenant only. Never run against production without change control and approval.

.EXAMPLE
    .\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv -WhatIf
    Dry run: shows what would happen without making any changes.

.EXAMPLE
    .\New-EntraUsers.ps1 -CsvPath .\sample-newhires.csv
    Live run against the connected tenant.
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path $_ })]
    [string]$CsvPath,

    # Domain used to build the UserPrincipalName, e.g. first.last@contoso.com
    [Parameter(Mandatory = $false)]
    [string]$UpnDomain = "contoso.com",

    # SkuPartNumber of the license to assign, e.g. "ENTERPRISEPACK" (Office 365 E3)
    [Parameter(Mandatory = $false)]
    [string]$LicenseSku = "ENTERPRISEPACK",

    [Parameter(Mandatory = $false)]
    [string]$LogPath = ".\provisioning-log.csv"
)

# --- Temp password generator -----------------------------------------------------
# 16 chars, mixed set. Real environments should use a vault / self-service reset.
function New-TempPassword {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789!@#$%'
    -join (1..16 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
}

# --- Department-to-group mapping -------------------------------------------------
# In a real tenant these would be group object IDs or names that already exist.
# Kept as a simple hashtable here so the logic is easy to read and extend.
$DepartmentGroups = @{
    "Engineering" = @("All-Engineering", "VPN-Users", "GitHub-SSO")
    "Finance"     = @("All-Finance", "VPN-Users", "SharePoint-Finance")
    "Sales"       = @("All-Sales", "CRM-Users", "VPN-Users")
    "HR"          = @("All-HR", "SharePoint-HR")
    "IT"          = @("All-IT", "VPN-Users", "Admin-Portal-Access")
}

# --- Logging helper --------------------------------------------------------------
$script:LogEntries = New-Object System.Collections.Generic.List[object]

function Write-Log {
    param(
        [string]$Upn,
        [string]$Action,
        [ValidateSet("SUCCESS", "SKIPPED", "ERROR", "WHATIF")]
        [string]$Status,
        [string]$Detail
    )
    $entry = [pscustomobject]@{
        Timestamp = (Get-Date).ToString("s")
        Upn       = $Upn
        Action    = $Action
        Status    = $Status
        Detail    = $Detail
    }
    $script:LogEntries.Add($entry)

    $color = switch ($Status) {
        "SUCCESS" { "Green" }
        "SKIPPED" { "Yellow" }
        "ERROR"   { "Red" }
        default   { "Cyan" }
    }
    Write-Host ("[{0}] {1,-8} {2,-24} {3}" -f $Status, $Action, $Upn, $Detail) -ForegroundColor $color
}

# --- Connect to Microsoft Graph --------------------------------------------------
function Connect-Tenant {
    $required = @("User.ReadWrite.All", "Group.ReadWrite.All", "Organization.Read.All")
    try {
        $ctx = Get-MgContext -ErrorAction SilentlyContinue
        if (-not $ctx) {
            Write-Host "Connecting to Microsoft Graph..." -ForegroundColor Cyan
            Connect-MgGraph -Scopes $required -NoWelcome
        }
    }
    catch {
        throw "Failed to connect to Microsoft Graph: $($_.Exception.Message)"
    }
}

# --- Resolve the license SKU GUID once -------------------------------------------
function Get-LicenseSkuId {
    param([string]$SkuPartNumber)
    $sku = Get-MgSubscribedSku -All | Where-Object SkuPartNumber -eq $SkuPartNumber
    if (-not $sku) {
        Write-Warning "License SKU '$SkuPartNumber' not found in tenant. Licenses will be skipped."
        return $null
    }
    return $sku.SkuId
}

# --- Main ------------------------------------------------------------------------
Connect-Tenant
$skuId = Get-LicenseSkuId -SkuPartNumber $LicenseSku

$newHires = Import-Csv -Path $CsvPath
Write-Host ("Loaded {0} new-hire record(s) from {1}`n" -f $newHires.Count, $CsvPath) -ForegroundColor Cyan

foreach ($hire in $newHires) {

    # Build a predictable UPN: first.last@domain
    $first = $hire.FirstName.Trim()
    $last  = $hire.LastName.Trim()
    $upn   = ("{0}.{1}@{2}" -f $first, $last, $UpnDomain).ToLower()
    $displayName = "$first $last"

    # --- Skip if the user already exists -----------------------------------------
    $existing = Get-MgUser -Filter "userPrincipalName eq '$upn'" -ErrorAction SilentlyContinue
    if ($existing) {
        Write-Log -Upn $upn -Action "CreateUser" -Status "SKIPPED" -Detail "User already exists"
        continue
    }

    # --- Create the user ---------------------------------------------------------
    if ($PSCmdlet.ShouldProcess($upn, "Create Entra ID user")) {
        try {
            $passwordProfile = @{
                Password                      = (New-TempPassword)
                ForceChangePasswordNextSignIn = $true
            }
            $params = @{
                AccountEnabled    = $true
                DisplayName       = $displayName
                GivenName         = $first
                Surname           = $last
                UserPrincipalName = $upn
                MailNickname      = ("{0}.{1}" -f $first, $last).ToLower()
                Department        = $hire.Department
                JobTitle          = $hire.JobTitle
                UsageLocation     = $hire.UsageLocation
                PasswordProfile   = $passwordProfile
            }
            $user = New-MgUser @params
            Write-Log -Upn $upn -Action "CreateUser" -Status "SUCCESS" -Detail "Object ID $($user.Id)"
        }
        catch {
            Write-Log -Upn $upn -Action "CreateUser" -Status "ERROR" -Detail $_.Exception.Message
            continue
        }

        # --- Assign license ------------------------------------------------------
        if ($skuId) {
            try {
                Set-MgUserLicense -UserId $user.Id `
                    -AddLicenses @{ SkuId = $skuId } -RemoveLicenses @() | Out-Null
                Write-Log -Upn $upn -Action "AssignLicense" -Status "SUCCESS" -Detail $LicenseSku
            }
            catch {
                Write-Log -Upn $upn -Action "AssignLicense" -Status "ERROR" -Detail $_.Exception.Message
            }
        }

        # --- Add to department groups --------------------------------------------
        $groups = $DepartmentGroups[$hire.Department]
        if (-not $groups) {
            Write-Log -Upn $upn -Action "AddToGroups" -Status "SKIPPED" `
                -Detail "No group mapping for department '$($hire.Department)'"
        }
        else {
            foreach ($groupName in $groups) {
                try {
                    $group = Get-MgGroup -Filter "displayName eq '$groupName'" -ErrorAction Stop | Select-Object -First 1
                    if (-not $group) {
                        Write-Log -Upn $upn -Action "AddToGroups" -Status "ERROR" -Detail "Group '$groupName' not found"
                        continue
                    }
                    New-MgGroupMember -GroupId $group.Id -DirectoryObjectId $user.Id -ErrorAction Stop
                    Write-Log -Upn $upn -Action "AddToGroups" -Status "SUCCESS" -Detail $groupName
                }
                catch {
                    Write-Log -Upn $upn -Action "AddToGroups" -Status "ERROR" -Detail "$groupName : $($_.Exception.Message)"
                }
            }
        }
    }
    else {
        # -WhatIf path
        Write-Log -Upn $upn -Action "CreateUser" -Status "WHATIF" -Detail "Would create $displayName ($($hire.Department))"
    }
}

# --- Write the run log -----------------------------------------------------------
$script:LogEntries | Export-Csv -Path $LogPath -NoTypeInformation
Write-Host ("`nRun complete. Log written to {0}" -f $LogPath) -ForegroundColor Cyan
