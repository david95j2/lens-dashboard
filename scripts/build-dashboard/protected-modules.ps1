function Get-ModuleSnapshot([string]$LensRoot) {
    $snapshot = & node.exe (Join-Path $PSScriptRoot 'module-inputs.mjs') $LensRoot --snapshot
    if ($LASTEXITCODE -ne 0 -or $snapshot -cnotmatch '^[a-f0-9]{64}$') { throw 'Could not snapshot LENS module inputs.' }
    return $snapshot
}

# Only these protected outputs are eligible. Neither the launcher nor App may use a source key.
function Select-ProtectedModules {
    param($Plan, [hashtable]$Modules, [string]$LensRoot, [string]$Stage, [string]$ToolDirectory)
    $keys = & node.exe (Join-Path $PSScriptRoot 'module-inputs.mjs') $LensRoot $Stage $ToolDirectory
    if ($LASTEXITCODE -ne 0) { throw 'Could not evaluate LENS build inputs.' }
    $keys = $keys | ConvertFrom-Json
    foreach ($name in 'SiriusLens.Infrastructure.dll','SiriusLens.Algorithms.dll','SiriusLens.Algorithms.Native.dll') {
        $module = @{ InputKey=$keys.$name; SignedHash=$null }
        $Modules[$name] = $module
        if (!$module.InputKey) {
            Write-Warning "Module reuse disabled for $name (unresolved inputs)."
            continue
        }
        Restore-ProtectedModule $Plan $module $name $Stage
    }
}

function Get-ModuleRecordPath($Plan, $Module) {
    if ($Module.InputKey -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid module input key.' }
    Join-Path $Plan.Directory "lens-$($Module.InputKey).sha256"
}

function Restore-ProtectedModule($Plan, $Module, $Name, $Stage) {
    $record = Get-ModuleRecordPath $Plan $Module
    $prior = Join-Path $Plan.PreviousRoot $Name
    $target = Join-Path $Stage $Name
    if (![IO.File]::Exists($record) -or ![IO.File]::Exists($prior)) { return }
    foreach ($path in $record,$Plan.PreviousRoot,$prior,$target) {
        if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Linked module input: $path"
        }
    }
    $expected = [IO.File]::ReadAllText($record).Trim()
    if ($expected -notmatch '^[a-f0-9]{64}$') { throw "Invalid module record: $Name" }
    if ((Get-FileHash -LiteralPath $prior).Hash -ne $expected) { return }
    $signature = Assert-ReleaseSignature -Path $prior -RequireTimestamp
    if ($signature.SignerCertificate.Thumbprint -ne $Plan.Thumbprint) { throw "Unexpected module signer: $Name" }
    if ((Get-AuthenticodeSignature -LiteralPath $target).Status -ne 'NotSigned') {
        throw "Expected unsigned protected build output: $Name"
    }
    [IO.File]::Copy($prior,$target,$true)
    if ((Get-FileHash -LiteralPath $target).Hash -ne $expected) { throw "Previous module changed: $Name" }
    $Module.SignedHash = $expected
    Write-Host "Reusing verified protected module: $Name"
}

function Save-ProtectedModuleRecord($Plan, $Module, [string]$SignedHash) {
    if (!$Module.InputKey) { return }
    if ($SignedHash -notmatch '^[a-f0-9]{64}$') { throw 'Invalid signed module hash.' }
    $path = Get-ModuleRecordPath $Plan $Module
    $tmp = Join-Path $Plan.Directory ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($tmp,$SignedHash)
        if ([IO.File]::Exists($path)) {
            if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked module record.' }
            [IO.File]::Replace($tmp,$path,[System.Management.Automation.Language.NullString]::Value)
        } else { [IO.File]::Move($tmp,$path) }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}
