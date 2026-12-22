[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('lens','installer')][string]$Product,
    [Parameter(Mandatory)][string]$LensRoot,
    [Parameter(Mandatory)][string]$InstallerRoot,
    [Parameter(Mandatory)][string]$OutputRoot,
    [Parameter(Mandatory)][string]$KeyAlias,
    [string]$WorkRoot,
    [switch]$EstimateOnly
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# The dashboard reads redirected output as UTF-8, including Windows PowerShell errors.
if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }
# A launcher can put PowerShell 7 modules first in PSModulePath. Load the
# matching Windows PowerShell modules before any automatic module discovery.
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    foreach ($module in 'Microsoft.PowerShell.Management', 'Microsoft.PowerShell.Utility', 'Microsoft.PowerShell.Security') {
        Import-Module "$PSHOME\Modules\$module\$module.psd1" -Scope Local -ErrorAction Stop
    }
}
$signingScript = Join-Path $PSScriptRoot 'signing.ps1'
. $signingScript
$OutputRoot = [IO.Path]::GetFullPath($OutputRoot)
if (-not $WorkRoot) { $WorkRoot = $LensRoot }
$allowed = [IO.Path]::GetFullPath((Join-Path $WorkRoot 'artifacts/dashboard')) + [IO.Path]::DirectorySeparatorChar
if (-not $OutputRoot.StartsWith($allowed, [StringComparison]::OrdinalIgnoreCase)) { throw 'Output must be under artifacts/dashboard.' }
New-Item -ItemType Directory -Path $OutputRoot -Force | Out-Null
function Get-InstallerSource {
    $config = Get-Content -LiteralPath (Join-Path $InstallerRoot 'LensInstaller/SiriusApi.json') -Raw | ConvertFrom-Json
    $installerVersion = [string]$config.installerVersion
    if ($installerVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid installerVersion in SiriusApi.json.' }
    foreach ($project in @('LensInstaller', 'LensUnInstaller')) {
        $xml = [xml](Get-Content -LiteralPath (Join-Path $InstallerRoot "$project/$project.csproj") -Raw)
        $version = $xml.SelectSingleNode('/Project/PropertyGroup/Version')
        $fileVersion = $xml.SelectSingleNode('/Project/PropertyGroup/FileVersion')
        $assemblyVersion = $xml.SelectSingleNode('/Project/PropertyGroup/AssemblyVersion')
        if (-not $version -or $version.InnerText -ne $installerVersion -or
            -not $fileVersion -or $fileVersion.InnerText -ne "$installerVersion.0" -or
            ($assemblyVersion -and $assemblyVersion.InnerText -ne "$installerVersion.0")) {
            throw "$project source version does not match installerVersion $installerVersion. Set the same version in both projects before building."
        }
    }
    $commit = & git -C $InstallerRoot rev-parse --verify HEAD
    if ($LASTEXITCODE -ne 0 -or $commit -notmatch '^[a-f0-9]{40}$') {
        throw 'Could not verify the installer source commit.'
    }
    [pscustomobject]@{ Version = $installerVersion; Commit = $commit }
}

function Assert-InstallerExecutableVersion {
    param($Source, [string]$File)
    $name = [IO.Path]::GetFileName($File)
    if (-not (Test-Path -LiteralPath $File -PathType Leaf) -or (Get-Item -LiteralPath $File).Length -eq 0) {
        throw "Missing or empty $name. Build LENS Installer first, then retry the LENS build."
    }
    $metadata = Get-ItemPropertyValue -LiteralPath $File -Name VersionInfo
    if ($metadata.FileVersion -ne "$($Source.Version).0" -or
        $metadata.ProductVersion -ne "$($Source.Version)+$($Source.Commit)") {
        throw "$name is from an earlier or mismatched installer build. Expected version $($Source.Version) at commit $($Source.Commit). Rebuild LENS Installer first."
    }
}

function Get-PublishedInstallerPath {
    param($Source, [string]$Directory, [switch]$AllowLegacyName)
    $published = Join-Path $Directory "SIRIUS LENS Installer $($Source.Version).exe"
    if ($AllowLegacyName -and -not (Test-Path -LiteralPath $published)) {
        $published = Join-Path $Directory 'LensInstaller.exe'
    }
    return $published
}

$installerSource = Get-InstallerSource
function Publish-Installer {
    Write-Output 'STAGE: installer'
    $script:installerCandidate = $null
    & (Join-Path $InstallerRoot 'scripts/publish.ps1') -KeyAlias $KeyAlias -SigningScriptPath $signingScript 6>&1 | ForEach-Object {
        $line = "$_"
        Write-Output $line
        if ($line -match '^Clean output for this run: (.+)$') { $script:installerCandidate = $Matches[1].Trim() }
    }
    if (-not $script:installerCandidate) { throw 'Installer did not report a completed output.' }
    $base = [IO.Path]::GetFullPath((Join-Path $InstallerRoot 'artifacts/publish')) + [IO.Path]::DirectorySeparatorChar
    if (-not [IO.Path]::GetFullPath($script:installerCandidate).StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid installer output.' }
    foreach ($name in @('LensInstaller.exe','LensUnInstaller.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $script:installerCandidate $name) -PathType Leaf)) { throw "Missing $name" }
    }
}
function New-ProductSigningPlan([string]$PreviousRoot) {
    # Trust the selected production certificate, not a certificate named by a cache entry.
    $pin = ''
    $settingsPath = Join-Path $PSScriptRoot 'settings.json'
    if (Test-Path -LiteralPath $settingsPath) {
        $settings = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($settings.PSObject.Properties['signingCertificateThumbprint'] -and $settings.signingKeyAlias -ceq $KeyAlias) {
            $pin = [string]$settings.signingCertificateThumbprint
        }
    }
    if (!$pin) { Write-Warning 'No pinned signing certificate. Persistent signature reuse disabled.' }
    New-SigningPlan -CacheRoot (Join-Path $WorkRoot 'artifacts/signing-cache') -KeyAlias $KeyAlias -Thumbprint $pin -PreviousRoot $PreviousRoot
}

if ($Product -eq 'installer') {
    if ($EstimateOnly) { throw 'EstimateOnly is supported only for LENS.' }
    $InstallerSigningSession = @{
        Plan = New-ProductSigningPlan (Join-Path $InstallerRoot 'publish')
        InstallerName = "SIRIUS LENS Installer $($installerSource.Version).exe"
    }
    Write-SigningEstimate $InstallerSigningSession.Plan -Pending 2
    Publish-Installer
    $destination = [IO.Path]::GetFullPath((Join-Path $InstallerRoot 'publish'))
    $publishedInstaller = Get-PublishedInstallerPath -Source $installerSource -Directory $destination
    $publishedFiles = @{
        'LensInstaller.exe' = $publishedInstaller
        'LensUnInstaller.exe' = Join-Path $destination 'LensUnInstaller.exe'
    }
    foreach ($name in $publishedFiles.Keys) {
        $published = $publishedFiles[$name]
        Assert-InstallerExecutableVersion -Source $installerSource -File $published
        if ((Get-FileHash -LiteralPath $published).Hash -ne (Get-FileHash -LiteralPath (Join-Path $script:installerCandidate $name)).Hash) {
            throw "Published installer does not match the validated candidate: $name"
        }
    }
    $candidatePath = [IO.Path]::GetFullPath($script:installerCandidate)
    $candidateParent = [IO.Path]::GetFullPath((Join-Path $InstallerRoot 'artifacts/publish'))
    if ((Split-Path $candidatePath -Parent) -ne $candidateParent -or
        ((Get-Item -LiteralPath $candidatePath).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Refusing to clean an unexpected installer staging directory.'
    }
    Remove-Item -LiteralPath $candidatePath -Recurse -Force
    Write-Output "RESULT: $destination"
    exit 0
}
function Get-LensProductVersion {
    $project = Join-Path $LensRoot 'src/SiriusLens.App/SiriusLens.App.csproj'
    [xml]$xml = Get-Content -LiteralPath $project -Raw -Encoding UTF8
    $versions = $xml.SelectNodes('/Project/PropertyGroup/Version')
    if ($versions.Count -ne 1 -or $versions[0].InnerText -notmatch '^\d+\.\d+\.\d+$') {
        throw 'Invalid product version. Expected exactly one major.minor.patch Version in SiriusLens.App.csproj.'
    }
    return $versions[0].InnerText
}

# Validate before the protected build and signing, even when other property groups have no Version.
$version = Get-LensProductVersion
$installerPublish = Join-Path $InstallerRoot 'publish'
$uninstallerSource = Join-Path $installerPublish 'LensUnInstaller.exe'
Assert-InstallerExecutableVersion -Source $installerSource -File $uninstallerSource
$publishedInstaller = Get-PublishedInstallerPath -Source $installerSource -Directory $installerPublish -AllowLegacyName
Assert-InstallerExecutableVersion -Source $installerSource -File $publishedInstaller
$uninstallerHash = (Get-FileHash -LiteralPath $uninstallerSource).Hash
$null = Assert-ReleaseSignature -Path $uninstallerSource -RequireTimestamp
Write-Output 'STAGE: protected-build'
$candidate = $null
. (Join-Path $PSScriptRoot 'protected-modules.ps1')
$plan = New-ProductSigningPlan (Join-Path $LensRoot 'publish/SiriusLens')
$plan.EstimateOnly = $EstimateOnly.IsPresent
$modules = @{}
$protectedBuild = Join-Path $LensRoot 'scripts/publish-protected.ps1'
$options = @{}
if ($plan.Directory -and (Get-Command $protectedBuild).Parameters.ContainsKey('PrepareProtectedModules')) {
    $moduleSnapshot = Get-ModuleSnapshot $LensRoot
    $options.PrepareProtectedModules = {
        param($StagePath,$ToolDirectory)
        Select-ProtectedModules $plan $modules $LensRoot $StagePath $ToolDirectory
    }
}
& $protectedBuild @options | ForEach-Object {
    Write-Output $_
    if ("$_" -match '^Unsigned validation candidate \(NOT release-ready\): (.+)$') { $script:candidate = $Matches[1].Trim() }
}
if (-not $candidate) { throw 'Protected build did not report a completed candidate.' }
$candidate = [IO.Path]::GetFullPath($candidate)
$storageHelper = Join-Path $LensRoot 'scripts/BuildArtifactStorage.ps1'
if (Test-Path -LiteralPath $storageHelper) {
    . $storageHelper
    $protectionRoot = [IO.Path]::GetFullPath((Join-Path (Get-BuildStorageRoot $LensRoot) 'protection')) + [IO.Path]::DirectorySeparatorChar
} else {
    $protectionRoot = [IO.Path]::GetFullPath((Join-Path $LensRoot 'artifacts/protection')) + [IO.Path]::DirectorySeparatorChar
}
if (-not $candidate.StartsWith($protectionRoot, [StringComparison]::OrdinalIgnoreCase) -or
    (Split-Path $candidate -Leaf) -ne 'unsigned-candidate') { throw 'Invalid protected candidate path.' }
$release = Join-Path $OutputRoot 'SiriusLens'
if (Test-Path -LiteralPath $release) { throw 'Release folder already exists; refusing overwrite.' }
$releaseCreated = $false
$packageCompleted = $false
$zipStarted = $false
try {
New-Item -ItemType Directory -Path $release | Out-Null
$releaseCreated = $true
Get-ChildItem -LiteralPath $candidate -Force | Copy-Item -Destination $release -Recurse
$uninstaller = Join-Path $release 'LensUnInstaller.exe'
Copy-Item -LiteralPath $uninstallerSource -Destination $uninstaller -Force
Assert-InstallerExecutableVersion -Source $installerSource -File $uninstaller
if ((Get-FileHash -LiteralPath $uninstaller).Hash -ne $uninstallerHash) {
    throw 'Bundled LensUnInstaller.exe does not match the published installer.'
}
$exe = Join-Path $release 'SIRIUS LENS.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf) -or
    (Test-Path -LiteralPath (Join-Path $release 'SiriusLens.App.exe'))) {
    throw 'Expected SIRIUS LENS.exe without a legacy launcher. Rebuild LENS before signing.'
}
Write-Output 'STAGE: signing-plan'
# Keep both runtime paths in the plan. The cache deduplicates identical unsigned bytes.
$requiredPaths = @('SIRIUS LENS.exe', 'SiriusLens.App.dll', 'SiriusLens.Infrastructure.dll',
                   'SiriusLens.Algorithms.dll', 'SiriusLens.Algorithms.Native.dll', 'Sirius.Detector.dll')
$runtimeDlls = @('Sirius.Detector.Native.dll', 'opencv_calib3d4110.dll', 'opencv_core4110.dll',
                 'opencv_features2d4110.dll', 'opencv_flann4110.dll', 'opencv_ximgproc4110.dll')
foreach ($gpu in 'AmperePlus', 'Turing') {
    foreach ($dll in $runtimeDlls) { $requiredPaths += "ai-detector/$gpu/$dll" }
}
$inputs = @(foreach ($name in $requiredPaths) {
    $path = Join-Path $release $name
    if (!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -eq 0) {
        throw "Missing or empty required LENS signing input: $name"
    }
    Get-Item -LiteralPath $path
})
# Preserve non-targets byte-for-byte, while still rejecting broken signatures before signing.
$preserved = @(foreach ($file in Get-ChildItem -LiteralPath $release -Recurse -File) {
    if ($file.FullName -in $inputs.FullName -or $file.Extension -notin @('.exe', '.dll', '.pyd', '.ps1')) { continue }
    $status = (Get-AuthenticodeSignature -LiteralPath $file.FullName).Status
    if ($status -notin @('Valid', 'NotSigned')) {
        throw "Existing signature invalid: $($file.FullName) ($status). Publication stopped."
    }
    $hash = if ($file.FullName -eq $uninstaller) { $uninstallerHash } else { (Get-FileHash -LiteralPath $file.FullName).Hash }
    [pscustomobject]@{ Path=$file.FullName; Sha256=$hash }
})
foreach ($file in $inputs) {
    $relative = $file.FullName.Substring($release.Length + 1)
    Add-SigningInput $plan $file.FullName $relative -Module $modules[$relative]
}
if ($options.Count -and ($modules.Count -ne 3 -or $moduleSnapshot -ne (Get-ModuleSnapshot $LensRoot))) {
    throw 'Protected module inputs changed during build. Rebuild before signing.'
}
Write-SigningEstimate $plan
if ($EstimateOnly) {
    $actions = foreach ($file in $inputs) {
        [ordered]@{ Path=$file.FullName.Substring($release.Length + 1); Action=$plan.Items[$file.FullName].Action }
    }
    [ordered]@{ Counts=$plan.Counts; Actions=$actions; Modules=$modules; Candidate=$candidate } |
        ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutputRoot 'estimate.json') -Encoding utf8
    return
}
Write-Output 'STAGE: signing'
$signatures = @(foreach ($file in $inputs) {
    Invoke-PlannedSigning $plan $file.FullName $KeyAlias
})
Assert-ReleaseSignatureRecords -Records $signatures
$signature = Assert-ReleaseSignature -Path $exe -RequireTimestamp
# Signing changes binary bytes. Refresh the copied manifest, retaining its UI-validation limitations.
$manifestPath = Join-Path $release 'protection-manifest.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$manifest.Signed = $true
$manifest | Add-Member -NotePropertyName SignatureVerification -NotePropertyValue @($signatures | ForEach-Object {
    [ordered]@{ Path=$_.Path.Substring($release.Length + 1).Replace('\','/'); Status=$_.Status; SigningAction=$_.SigningAction; CertificateThumbprint=$_.CertificateThumbprint; Timestamped=$_.Timestamped; Sha256=$_.Sha256 }
}) -Force
$manifest.Kind = 'signed-validation-candidate'
$manifest.Remaining = @($manifest.Remaining | Where-Object { $_ -ne 'signing certificate and signed artifact verification' })
$manifest.Files = @(Get-ChildItem -LiteralPath $release -File -Recurse | Where-Object FullName -NE $manifestPath | ForEach-Object {
    [ordered]@{ Path = $_.FullName.Substring($release.Length + 1).Replace('\','/'); Sha256 = (Get-FileHash -LiteralPath $_.FullName).Hash }
})
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding utf8
$currentInstallerSource = Get-InstallerSource
if ($currentInstallerSource.Version -ne $installerSource.Version -or $currentInstallerSource.Commit -ne $installerSource.Commit) {
    throw 'Installer source changed during the LENS build. Rebuild LENS Installer first.'
}
Write-Output 'STAGE: zip'
if ((Get-LensProductVersion) -ne $version) {
    throw 'LENS version changed during the build. Rebuild LENS before packaging.'
}
$zip = Join-Path $OutputRoot "SIRIUS LENS $version.zip"
if (Test-Path -LiteralPath $zip) { throw 'ZIP already exists; refusing overwrite.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipStarted = $true
[IO.Compression.ZipFile]::CreateFromDirectory($release, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
$archive = [IO.Compression.ZipFile]::OpenRead($zip)
try {
    $entries = @($archive.Entries.FullName | ForEach-Object { $_.Replace('\','/') })
    if (-not ($entries -ccontains 'SiriusLens/SIRIUS LENS.exe') -or
        ($entries -contains 'SiriusLens/SiriusLens.App.exe') -or
        -not ($entries -contains 'SiriusLens/LensUnInstaller.exe') -or
        @($entries | Where-Object { -not $_.StartsWith('SiriusLens/') }).Count -gt 0) { throw 'Invalid ZIP root layout.' }
    $entryByName = @{}
    foreach ($zipEntry in $archive.Entries) {
        $normalized = $zipEntry.FullName.Replace('\','/')
        if ($entryByName.ContainsKey($normalized)) { throw "Duplicate ZIP entry: $normalized" }
        $entryByName[$normalized] = $zipEntry
    }
    foreach ($record in ($signatures + $preserved)) {
        $relative = $record.Path.Substring($release.Length + 1).Replace('\','/')
        $entry = $entryByName["SiriusLens/$relative"]
        if (-not $entry) { throw "Binary missing from ZIP: $relative" }
        $stream = $entry.Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
        finally { $stream.Dispose(); $sha.Dispose() }
        if ($hash -ne $record.Sha256) { throw "ZIP binary differs from verified file: $relative" }
    }
} finally { $archive.Dispose() }
[ordered]@{ Product='LENS'; Version=$version; SourceCandidate=$candidate; SignedExe=$exe;
    CertificateThumbprint=$signature.SignerCertificate.Thumbprint; Signatures=$manifest.SignatureVerification; Zip=$zip; Sha256=(Get-FileHash -LiteralPath $zip).Hash;
    RealUiValidated=$false; CreatedAt=(Get-Date).ToUniversalTime().ToString('o')
} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $OutputRoot 'package.json') -Encoding utf8
foreach ($name in $modules.Keys) {
    $item = $plan.Items[(Join-Path $release $name)]
    if ($item.Action -eq 'new') { Save-ProtectedModuleRecord $plan $modules[$name] $item.SignedHash }
}
$packageCompleted = $true
Write-Output "RESULT: $zip"
} finally {
    if (Test-Path -LiteralPath $storageHelper) {
        try { Remove-ProtectedBuildIntermediates $LensRoot (Get-BuildStorageRoot $LensRoot) (Split-Path $candidate -Parent) -RemoveCandidate }
        catch { Write-Warning "Build cleanup skipped: $_" }
    }
    if (-not $packageCompleted -and $releaseCreated) {
        $fullRelease = [IO.Path]::GetFullPath($release)
        if ((Split-Path $fullRelease -Parent) -eq [IO.Path]::GetFullPath($OutputRoot) -and (Split-Path $fullRelease -Leaf) -eq 'SiriusLens') {
            $links = @(Get-Item -LiteralPath $fullRelease -Force; Get-ChildItem -LiteralPath $fullRelease -Recurse -Force) | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }
            if (-not $links) { Remove-Item -LiteralPath $fullRelease -Recurse -Force }
        }
        if ($zipStarted -and (Test-Path -LiteralPath $zip) -and (Split-Path ([IO.Path]::GetFullPath($zip)) -Parent) -eq [IO.Path]::GetFullPath($OutputRoot)) { Remove-Item -LiteralPath $zip -Force }
    }
}
