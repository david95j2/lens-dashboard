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
$candidatePath = Join-Path $fakeLens 'artifacts/protection/fixture/unsigned-candidate'
$required = @('SIRIUS LENS.exe','SiriusLens.App.dll','SiriusLens.Infrastructure.dll','SiriusLens.Algorithms.dll','SiriusLens.Algorithms.Native.dll')
$required += 'Sirius.Detector.dll'
$runtime = @('Sirius.Detector.Native.dll','opencv_calib3d4110.dll','opencv_core4110.dll',
             'opencv_features2d4110.dll','opencv_flann4110.dll','opencv_ximgproc4110.dll')
$ampere = @($runtime | ForEach-Object { "ai-detector/AmperePlus/$_" })
$turing = @($runtime | ForEach-Object { "ai-detector/Turing/$_" })
$unique = $required + $ampere
$required = $unique + $turing
$excluded = @('SiriusLens.Core.dll','Vendor.dll','Extra.exe','Plugin.pyd','Tool.ps1','sub/SiriusLens.App.dll',
              'sub/Sirius.Detector.dll','opencv_core4110.dll','ai-detector/Turing/opencv_video4110.dll',
              'ai-detector/AmperePlus/opencv_imgproc4110.dll','ai-detector/AmperePlus/engine.trt')
foreach ($name in ($required + $excluded)) {
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$candidatePath/$name"))
    "fixture $name" | Set-Content -LiteralPath "$candidatePath/$name"
}
foreach ($dll in $runtime) {
    Copy-Item -LiteralPath "$candidatePath/ai-detector/AmperePlus/$dll" -Destination "$candidatePath/ai-detector/Turing/$dll" -Force
}
$global:dashboardSignCalls = @()
$global:dashboardSimulateSigning = $false
$global:dashboardBadFile = ''
$global:dashboardMissingTimestamp = ''
$global:dashboardTestSignatureStatus = 'Valid'
function smctl { throw 'Bare smctl must not be invoked.' }
function Test-SigningTool {
    $file = $args[[Array]::IndexOf($args, '--input') + 1]
    $global:dashboardSignCalls += $file
    if ($global:dashboardSimulateSigning) { Add-Content -LiteralPath $file -Value 'fixture-signed' }
    $global:LASTEXITCODE = 0
}
function Get-Command {
    param($Name, $CommandType, $ErrorAction)
    if ($Name -ne 'smctl.exe' -or $CommandType -ne 'Application') { throw 'Signing must resolve the real executable.' }
    [pscustomobject]@{Source='Test-SigningTool'}
}
function Get-AuthenticodeSignature {
    param($LiteralPath)
    # The fixture replaces signature results, but the underlying command must still be available.
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        $null = Microsoft.PowerShell.Core\Get-Command Get-AuthenticodeSignature -ListImported -CommandType Cmdlet -ErrorAction Stop
    }
    $name=[IO.Path]::GetFileName($LiteralPath)
    $status=$global:dashboardTestSignatureStatus
    if ($global:dashboardSimulateSigning -and $name -ne 'LensUnInstaller.exe') {
        $status=if ((Get-Content -LiteralPath $LiteralPath -Raw) -match 'fixture-signed') { 'Valid' } else { 'NotSigned' }
    }
    [pscustomobject]@{
        Status=if($global:dashboardBadFile -and $LiteralPath.Replace('\','/').EndsWith("/SiriusLens/$global:dashboardBadFile")){'HashMismatch'}else{$status}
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
if ($manifest.Files.Count -ne ($required.Count + $excluded.Count + 1) -or $manifest.Files.Path -notcontains 'LensUnInstaller.exe') { throw 'Candidate file hashes not updated.' }
if ((Compare-Object $required $manifest.SignatureVerification.Path) -or $global:dashboardSignCalls.Count) { throw 'Unexpected LENS signature coverage.' }

# Exercise the real ZIP path with no signing executable or credentials.
$global:dashboardSimulateSigning=$true
$estimateDir=Join-Path $fakeLens 'artifacts/dashboard/estimate-only'
& $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $estimateDir -KeyAlias test -EstimateOnly
$estimateReport=Get-Content -LiteralPath "$estimateDir/estimate.json" -Raw | ConvertFrom-Json
if ($estimateReport.Counts.new -ne 12 -or $estimateReport.Counts.duplicate -ne 6 -or
    $global:dashboardSignCalls.Count -or (Test-Path "$estimateDir/SiriusLens") -or
    (Test-Path "$estimateDir/package.json") -or (Test-Path "$estimateDir/*.zip")) {
    throw 'EstimateOnly must stop before signing, packaging or publishing.'
}
Write-Host 'PASS: EstimateOnly produced an estimate without signing or publishing.'
foreach ($relative in 'SiriusLens.App.dll','Sirius.Detector.dll',$ampere[0],$turing[2]) {
    $inputPath="$candidatePath/$relative"
    $savedBytes=[IO.File]::ReadAllBytes($inputPath)
    foreach ($case in 'missing','empty') {
        if ($case -eq 'missing') { Remove-Item -LiteralPath $inputPath } else { [IO.File]::WriteAllBytes($inputPath, [byte[]]@()) }
        $blockedOutput=Join-Path $fakeLens ("artifacts/dashboard/input-$case-" + [Array]::IndexOf($required,$relative))
        $rejected=$false
        try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $blockedOutput -KeyAlias test }
        catch {
            if ($_.Exception.Message -notlike "*Missing or empty required LENS signing input: $relative*") { throw }
            $rejected=$true
        }
        if (!$rejected -or $global:dashboardSignCalls.Count -or (Test-Path "$blockedOutput/SIRIUS LENS 1.0.3.zip")) { throw "Invalid signing input accepted: $case $relative" }
    }
    [IO.File]::WriteAllBytes($inputPath, $savedBytes)
}
foreach ($case in 'sharedGpu','differentGpu','duplicate') {
    $global:dashboardSignCalls=@()
    $dest=Join-Path $fakeLens "artifacts/dashboard/sign-$case"
    $expected=$unique
    $estimate='SIGNING_PLAN: 12 0 0 0 6 0'
    if ($case -eq 'differentGpu') {
        'different native build' | Set-Content -LiteralPath "$candidatePath/$($turing[0])"
        $expected=$unique + $turing[0]
        $estimate='SIGNING_PLAN: 13 0 0 0 5 0'
    } elseif ($case -eq 'duplicate') {
        Copy-Item -LiteralPath "$candidatePath/$($ampere[0])" -Destination "$candidatePath/$($turing[0])" -Force
        Copy-Item -LiteralPath "$candidatePath/SiriusLens.Algorithms.dll" -Destination "$candidatePath/SiriusLens.Algorithms.Native.dll" -Force
        $expected=@($unique | Where-Object { $_ -ne 'SiriusLens.Algorithms.Native.dll' })
        $estimate='SIGNING_PLAN: 11 0 0 0 7 0'
    }
    $lines=@(& $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $dest -KeyAlias test 6>&1 | ForEach-Object { "$_" })
    $paths=@($expected | ForEach-Object { [IO.Path]::GetFullPath("$dest/SiriusLens/$_") })
    if ($lines -notcontains $estimate -or (Compare-Object $paths $global:dashboardSignCalls)) { throw "Wrong signing plan or calls: $case" }
    $records=(Get-Content -LiteralPath "$dest/SiriusLens/protection-manifest.json" -Raw | ConvertFrom-Json).SignatureVerification
    if (Compare-Object $required $records.Path) { throw "Incomplete signature manifest: $case" }
    for ($i=0; $i -lt $runtime.Count; $i++) {
        $a=$records | Where-Object Path -eq $ampere[$i]
        $t=$records | Where-Object Path -eq $turing[$i]
        $shared=($case -ne 'differentGpu' -or $i -ne 0)
        if (($t.SigningAction -eq 'duplicate') -ne $shared -or ($a.Sha256 -eq $t.Sha256) -ne $shared) {
            throw "Incorrect GPU reuse for $($runtime[$i]): $case"
        }
    }
    Write-Host "PASS: $case $estimate"
    $archive=[IO.Compression.ZipFile]::OpenRead("$dest/SIRIUS LENS 1.0.3.zip")
    try {
        foreach ($relative in $excluded) {
            $entry=$archive.Entries | Where-Object { $_.FullName.Replace('\','/') -ceq "SiriusLens/$relative" }
            if (!$entry) { throw "Excluded input missing from ZIP: $relative" }
            $buffer=[IO.MemoryStream]::new()
            $stream=$entry.Open()
            try {
                $stream.CopyTo($buffer)
                $originalBytes=[IO.File]::ReadAllBytes("$candidatePath/$relative")
                if (![Linq.Enumerable]::SequenceEqual($originalBytes, $buffer.ToArray())) {
                    throw "Excluded input changed in ZIP: $relative"
                }
            } finally { $stream.Dispose(); $buffer.Dispose() }
        }
    } finally { $archive.Dispose() }
}
$global:dashboardSimulateSigning=$false
$original = Get-Content -LiteralPath "$fakeLens/artifacts/protection/fixture/unsigned-candidate/protection-manifest.json" -Raw | ConvertFrom-Json
if ($original.Signed) { throw 'Original candidate was modified.' }
$global:dashboardTestSignatureStatus='NotSigned'
$badOutput = Join-Path $fakeLens 'artifacts/dashboard/failure'
$failed=$false
try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $badOutput -KeyAlias test } catch { $failed=$true }
if (-not $failed -or (Test-Path -LiteralPath "$badOutput/SIRIUS LENS 1.0.3.zip")) { throw 'Invalid signature was packaged.' }
if (Test-Path -LiteralPath "$badOutput/SiriusLens") { throw 'Failed signing left duplicated binaries.' }
$global:dashboardTestSignatureStatus='Valid'
$invalidInputs=$required + @('SiriusLens.Core.dll','Vendor.dll')
foreach ($failure in $invalidInputs) {
    $global:dashboardBadFile=$failure
    $failureOutput=Join-Path $fakeLens ('artifacts/dashboard/failure-'+[Array]::IndexOf($invalidInputs,$failure))
    $failed=$false
    try { & $publish -Product lens -LensRoot $fakeLens -InstallerRoot $fakeInstaller -OutputRoot $failureOutput -KeyAlias test } catch {
        if ($_.Exception.Message -notlike 'Existing signature invalid:*') { throw }
        $failed=$true
    }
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
