$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$root = Join-Path $repo ('artifacts/dashboard-package-test-' + [Guid]::NewGuid().ToString('N'))
$fakeLens = Join-Path $root 'lens'
$fakeInstaller = Join-Path $root 'installer'
foreach ($folder in @("$fakeLens/scripts", "$fakeLens/src/SiriusLens.App", "$fakeInstaller/scripts", "$fakeInstaller/artifacts/publish/fixture", "$fakeLens/artifacts/protection/fixture/unsigned-candidate")) {
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
}
foreach ($name in @('LensInstaller', 'LensUnInstaller')) {
    New-Item -ItemType Directory -Path "$fakeInstaller/$name" -Force | Out-Null
    '<Project><PropertyGroup><Version>1.0.2</Version><FileVersion>1.0.2.0</FileVersion></PropertyGroup></Project>' |
        Set-Content -LiteralPath "$fakeInstaller/$name/$name.csproj"
}
'{"installerVersion":"1.0.2"}' | Set-Content -LiteralPath "$fakeInstaller/LensInstaller/SiriusApi.json"
& git -C $fakeInstaller init -q
& git -C $fakeInstaller -c user.name=Test -c user.email=test@example.invalid -c commit.gpgsign=false commit --allow-empty -qm fixture
if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the installer test repository.' }
$fixtureCommit = & git -C $fakeInstaller rev-parse HEAD
$global:dashboardUninstallerProductVersion = "1.0.2+$fixtureCommit"
$global:dashboardUninstallerFileVersion = '1.0.2.0'
function Get-ItemPropertyValue {
    param($LiteralPath, $Name)
    if ($Name -ne 'VersionInfo') { throw "Unexpected test metadata request: $Name" }
    if ([IO.Path]::GetFileName($LiteralPath) -eq 'LensUnInstaller.exe') {
        return [pscustomobject]@{ FileVersion=$global:dashboardUninstallerFileVersion; ProductVersion=$global:dashboardUninstallerProductVersion }
    }
    [pscustomobject]@{ FileVersion='1.0.2.0'; ProductVersion="1.0.2+$fixtureCommit" }
}
# Test doubles replace external publish/signing boundaries; the real packaging script runs below.
@'
param($KeyAlias, $SigningScriptPath)
$repository = Split-Path $PSScriptRoot -Parent
Copy-Item -LiteralPath "$repository/artifacts/publish/fixture/LensInstaller.exe" -Destination "$repository/publish/SIRIUS LENS Installer 1.0.2.exe" -Force
Write-Host "Clean output for this run: $repository/artifacts/publish/fixture"
'@ | Set-Content -LiteralPath "$fakeInstaller/scripts/publish.ps1"
@'
$repository = Split-Path $PSScriptRoot -Parent
Write-Output "Unsigned validation candidate (NOT release-ready): $repository/artifacts/protection/fixture/unsigned-candidate"
'@ | Set-Content -LiteralPath "$fakeLens/scripts/publish-protected.ps1"
$lensProjectPath = "$fakeLens/src/SiriusLens.App/SiriusLens.App.csproj"
$lensProject = '<Project><PropertyGroup><Version>1.0.3</Version></PropertyGroup><PropertyGroup Condition="true"><RunCommand>SIRIUS LENS.exe</RunCommand></PropertyGroup></Project>'
$lensProject | Set-Content -LiteralPath $lensProjectPath
foreach ($name in @('LensInstaller.exe','LensUnInstaller.exe')) { 'fixture' | Set-Content -LiteralPath "$fakeInstaller/artifacts/publish/fixture/$name" }
'unsigned fixture' | Set-Content -LiteralPath "$fakeLens/artifacts/protection/fixture/unsigned-candidate/SIRIUS LENS.exe"
'{"Signed":false,"Kind":"unsigned-validation-candidate","ReleaseReady":false,"RealUiValidated":false,"Remaining":["real UI and saved-project validation","signing certificate and signed artifact verification"],"Files":[]}' | Set-Content -LiteralPath "$fakeLens/artifacts/protection/fixture/unsigned-candidate/protection-manifest.json"
foreach ($name in @('SiriusLens.Algorithms.dll','SiriusLens.Algorithms.Native.dll','Vendor.dll')) { 'fixture dll' | Set-Content -LiteralPath "$fakeLens/artifacts/protection/fixture/unsigned-candidate/$name" }
$global:dashboardBadFile = ''
$global:dashboardMissingTimestamp = ''
$global:dashboardTestSignatureStatus = 'Valid'
function smctl { throw 'Bare smctl must not be invoked.' }
function Test-SigningTool { $global:LASTEXITCODE = 0 }
function Get-Command {
    param($Name, $CommandType, $ErrorAction)
    if ($Name -ne 'smctl.exe' -or $CommandType -ne 'Application') { throw 'Signing must resolve the real executable.' }
    [pscustomobject]@{Source='Test-SigningTool'}
}
function Get-AuthenticodeSignature {
    param($LiteralPath)
    $name=[IO.Path]::GetFileName($LiteralPath)
    [pscustomobject]@{
        Status=if($name -eq $global:dashboardBadFile){'HashMismatch'}else{$global:dashboardTestSignatureStatus}
        SignerCertificate=[pscustomobject]@{Thumbprint='fixture'}
        TimeStamperCertificate=if($name -eq $global:dashboardMissingTimestamp){$null}else{[pscustomobject]@{Thumbprint='timestamp'}}
    }
}
$publish = Join-Path (Split-Path $PSScriptRoot -Parent) 'publish.ps1'
$missingOutput = Join-Path $fakeLens 'artifacts/dashboard/missing-uninstaller'
$missingFailed = $false
try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $missingOutput -KeyAlias test }
catch { $missingFailed = $_.Exception.Message -like '*Missing or empty LensUnInstaller.exe*' }
if (-not $missingFailed -or (Test-Path "$missingOutput/SIRIUS LENS 1.0.3.zip")) { throw 'Missing uninstaller was not rejected.' }
New-Item -ItemType Directory -Path "$fakeInstaller/publish" -Force | Out-Null
foreach ($name in @('LensInstaller.exe', 'LensUnInstaller.exe')) {
    Copy-Item -LiteralPath "$fakeInstaller/artifacts/publish/fixture/$name" -Destination "$fakeInstaller/publish/$name"
}
function Assert-ZipBlocked {
    param([string]$Case, [string]$Message)
    $blockedOutput = Join-Path $fakeLens "artifacts/dashboard/$Case"
    $failed = $false
    $attemptOutput = @()
    try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $blockedOutput -KeyAlias test |
            ForEach-Object { $attemptOutput += $_ } }
    catch { $failed = $_.Exception.Message -like "*$Message*" }
    if (-not $failed -or $attemptOutput -contains 'STAGE: protected-build' -or
        (Test-Path -LiteralPath "$blockedOutput/SIRIUS LENS 1.0.3.zip")) {
        throw "Expected ZIP generation to be blocked before starting the protected build: $Case"
    }
}
foreach ($case in 'missing', 'invalid', 'duplicate') {
    $replacement = switch ($case) {
        'missing'   { '' }
        'invalid'   { '<Version>1.0</Version>' }
        'duplicate' { '<Version>1.0.3</Version><Version>1.0.4</Version>' }
    }
    $lensProject.Replace('<Version>1.0.3</Version>', $replacement) | Set-Content -LiteralPath $lensProjectPath
    Assert-ZipBlocked "lens-version-$case" 'Invalid product version'
}
$lensProject | Set-Content -LiteralPath $lensProjectPath
$uninstallerProjectPath = "$fakeInstaller/LensUnInstaller/LensUnInstaller.csproj"
$matchingProject = Get-Content -LiteralPath $uninstallerProjectPath -Raw
$matchingProject.Replace('1.0.2', '1.0.1') | Set-Content -LiteralPath $uninstallerProjectPath
Assert-ZipBlocked 'source-version-mismatch' 'LensUnInstaller source version does not match'
$matchingProject | Set-Content -LiteralPath $uninstallerProjectPath
$global:dashboardUninstallerFileVersion = '1.0.1.0'
Assert-ZipBlocked 'binary-version-mismatch' 'LensUnInstaller.exe is from an earlier or mismatched installer build'
$global:dashboardUninstallerFileVersion = '1.0.2.0'
$global:dashboardUninstallerProductVersion = '1.0.2+' + ('0' * 40)
Assert-ZipBlocked 'binary-commit-mismatch' 'LensUnInstaller.exe is from an earlier or mismatched installer build'
$global:dashboardUninstallerProductVersion = "1.0.2+$fixtureCommit"
$candidatePath = Join-Path $fakeLens 'artifacts/protection/fixture/unsigned-candidate'
$legacyPath = Join-Path $candidatePath 'SiriusLens.App.exe'
$currentPath = Join-Path $candidatePath 'SIRIUS LENS.exe'
Move-Item -LiteralPath $currentPath -Destination $legacyPath
foreach ($case in 'legacy-only', 'mixed-launchers') {
    if ($case -eq 'mixed-launchers') { Copy-Item -LiteralPath $legacyPath -Destination $currentPath }
    $invalidOutput = Join-Path $fakeLens "artifacts/dashboard/$case"
    $rejected = $false
    try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $invalidOutput -KeyAlias test }
    catch { $rejected = $_.Exception.Message -like '*Expected SIRIUS LENS.exe without a legacy launcher*' }
    if (-not $rejected -or (Test-Path -LiteralPath "$invalidOutput/SIRIUS LENS 1.0.3.zip")) { throw "Invalid launcher accepted: $case" }
}
Remove-Item -LiteralPath $legacyPath
$output = Join-Path $fakeLens 'artifacts/dashboard/success'
& $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $output -KeyAlias test
$zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $output 'SIRIUS LENS 1.0.3.zip'))
try {
    $names = @($zip.Entries.FullName | ForEach-Object { $_.Replace('\','/') })
    if ($names -cnotcontains 'SiriusLens/SIRIUS LENS.exe' -or $names -contains 'SiriusLens/SiriusLens.App.exe' -or $names -notcontains 'SiriusLens/LensUnInstaller.exe') { throw 'ZIP is missing the app or uninstaller.' }
    $entry = $zip.Entries | Where-Object { $_.FullName.Replace('\','/') -eq 'SiriusLens/LensUnInstaller.exe' }
    $reader = [IO.StreamReader]::new($entry.Open())
    try { if ($reader.ReadToEnd() -ne (Get-Content -LiteralPath "$fakeInstaller/publish/LensUnInstaller.exe" -Raw)) { throw 'ZIP uninstaller content mismatch.' } }
    finally { $reader.Dispose() }
} finally { $zip.Dispose() }
$manifest = Get-Content -LiteralPath "$output/SiriusLens/protection-manifest.json" -Raw | ConvertFrom-Json
if (-not $manifest.Signed -or $manifest.ReleaseReady -or $manifest.RealUiValidated) { throw 'Incorrect validation claims.' }
if ($manifest.Files.Count -ne 5 -or $manifest.Files.Path -notcontains 'LensUnInstaller.exe') { throw 'Candidate file hashes not updated.' }
if ($manifest.SignatureVerification.Count -ne 5 -or $manifest.SignatureVerification.Path -cnotcontains 'SIRIUS LENS.exe' -or $manifest.SignatureVerification.Path -notcontains 'SiriusLens.Algorithms.Native.dll') { throw 'DLL signature coverage missing.' }
$original = Get-Content -LiteralPath "$fakeLens/artifacts/protection/fixture/unsigned-candidate/protection-manifest.json" -Raw | ConvertFrom-Json
if ($original.Signed) { throw 'Original candidate was modified.' }
$global:dashboardTestSignatureStatus='NotSigned'
$badOutput = Join-Path $fakeLens 'artifacts/dashboard/failure'
$failed=$false
try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $badOutput -KeyAlias test } catch { $failed=$true }
if (-not $failed -or (Test-Path -LiteralPath "$badOutput/SIRIUS LENS 1.0.3.zip")) { throw 'Invalid signature was packaged.' }
if (Test-Path -LiteralPath "$badOutput/SiriusLens") { throw 'Failed signing left duplicated binaries.' }
$global:dashboardTestSignatureStatus='Valid'
foreach ($failure in @('SIRIUS LENS.exe','SiriusLens.Algorithms.dll','SiriusLens.Algorithms.Native.dll','Vendor.dll')) {
    $global:dashboardBadFile=$failure
    $failureOutput=Join-Path $fakeLens ('artifacts/dashboard/failure-'+$failure)
    $failed=$false
    try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $failureOutput -KeyAlias test } catch { $failed=$true }
    if (-not $failed -or (Test-Path "$failureOutput/SIRIUS LENS 1.0.3.zip")) { throw 'Invalid DLL was packaged.' }
}
$global:dashboardBadFile=''; $global:dashboardMissingTimestamp='SiriusLens.Algorithms.dll'
$timestampOutput=Join-Path $fakeLens 'artifacts/dashboard/failure-timestamp'
$failed=$false
try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $timestampOutput -KeyAlias test } catch { $failed=$true }
if (-not $failed -or (Test-Path "$timestampOutput/SIRIUS LENS 1.0.3.zip")) { throw 'Missing timestamp was packaged.' }
$global:dashboardMissingTimestamp=''
New-Item -ItemType Directory -Path "$fakeInstaller/publish" -Force | Out-Null
foreach ($name in @('LensInstaller.exe','LensUnInstaller.exe')) {
    Copy-Item -LiteralPath "$fakeInstaller/artifacts/publish/fixture/$name" -Destination "$fakeInstaller/publish/$name"
}
$installerOutput = Join-Path $fakeLens 'artifacts/dashboard/installer'
$installerResult = & $publish -Product installer -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $installerOutput -KeyAlias test
if (Test-Path -LiteralPath "$fakeInstaller/artifacts/publish/fixture") { throw 'Installer staging was archived.' }
if (Test-Path -LiteralPath "$installerOutput/Installer") { throw 'Installer was copied into job history.' }
if ((Get-Content -LiteralPath "$fakeInstaller/publish/SIRIUS LENS Installer 1.0.2.exe" -Raw).Trim() -ne 'fixture') {
    throw 'Versioned installer does not match the published candidate.'
}
if (-not ($installerResult -match '^RESULT: ')) { throw 'Latest installer result was not returned.' }
Write-Output 'PASS: ZIP root, source and binary version checks, stale build rejection, signature failure, manifest, latest-only installer and staging cleanup.'
