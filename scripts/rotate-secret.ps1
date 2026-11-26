<#
########################################
# Secret Rotation — Atlas-09
# P9 DIFFERENTIATOR: AzurePowerShell@5
# Updates Key Vault secret via PowerShell cmdlets
# Pipeline verifies pod picks up new value via AzureCLI@2 bash
########################################
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$KeyVaultName,

    [Parameter(Mandatory=$true)]
    [string]$SecretName
)

$ErrorActionPreference = "Stop"

Write-Host "=== Atlas-09: Secret Rotation (PowerShell) ==="
Write-Host "Key Vault: $KeyVaultName"
Write-Host "Secret:    $SecretName"
Write-Host ""

# --- Step 1: Read current secret value ---
Write-Host "--- Reading current secret value ---"
$currentSecret = Get-AzKeyVaultSecret `
    -VaultName $KeyVaultName `
    -Name $SecretName

$currentValue = $currentSecret.SecretValue | ConvertFrom-SecureString -AsPlainText
$currentPreview = $currentValue.Substring(0, [Math]::Min(10, $currentValue.Length))
Write-Host "  Current value preview: ${currentPreview}..."
Write-Host "  Current version: $($currentSecret.Version)"
Write-Host ""

# --- Step 2: Generate new secret value ---
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$newValue = "rotated-${SecretName}-${timestamp}"
Write-Host "--- Setting new secret value ---"
Write-Host "  New value: ${newValue}"

# --- Step 3: Update secret in Key Vault ---
$secureNewValue = ConvertTo-SecureString $newValue -AsPlainText -Force
$updatedSecret = Set-AzKeyVaultSecret `
    -VaultName $KeyVaultName `
    -Name $SecretName `
    -SecretValue $secureNewValue

Write-Host "  Updated! New version: $($updatedSecret.Version)"
Write-Host ""

# --- Step 4: Output for downstream bash verification ---
Write-Host "##vso[task.setvariable variable=ROTATED_SECRET_NAME;isOutput=true]${SecretName}"
Write-Host "##vso[task.setvariable variable=ROTATED_NEW_VALUE;isOutput=true]${newValue}"

Write-Host "=== Secret rotation complete (PowerShell) ==="
Write-Host "  Next: AzureCLI bash step will wait for CSI driver poll + verify pod mount"