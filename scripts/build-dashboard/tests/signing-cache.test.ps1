$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$dashboard = Split-Path $PSScriptRoot -Parent
$repo = Split-Path (Split-Path $dashboard -Parent) -Parent
$root = Join-Path $repo ('artifacts/signing-cache-test-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path "$root/old","$root/cache","$root/work"
. (Join-Path $dashboard 'signing.ps1')
$pin='A' * 40
$script:calls=0
$script:timestamp=$true
# Test data is an inert byte buffer. No external signing service or private keys.
function New-Fixture([string]$Path, [byte]$Id) {
    $bytes=[byte[]]::new(512)
    $bytes[0]=77; $bytes[1]=90; $bytes[60]=64; $bytes[64]=80; $bytes[65]=69
    $bytes[88]=11; $bytes[89]=2; $bytes[400]=$Id
    [IO.File]::WriteAllBytes($Path,$bytes)
}
function Add-FixtureSignature([string]$Path) {
    $bytes=[IO.File]::ReadAllBytes($Path)
    $bytes[152]=1; $bytes[233]=2; $bytes[236]=8
    [IO.File]::WriteAllBytes($Path,($bytes + [byte[]]::new(8)))
}
function Get-Command {
    param($Name,$CommandType,$ErrorAction)
    if ($Name -ne 'smctl.exe') { throw 'Unexpected executable lookup' }
    [pscustomobject]@{Source='Invoke-FixtureSignature'}
}
function Invoke-FixtureSignature {
    $script:calls++
    Add-FixtureSignature $args[[Array]::IndexOf($args,'--input')+1]
    $global:LASTEXITCODE=0
}
function Get-AuthenticodeSignature {
    param($LiteralPath)
    [pscustomobject]@{
        Status=if ((Get-Item -LiteralPath $LiteralPath).Length -eq 520) {'Valid'} else {'NotSigned'}
        SignerCertificate=[pscustomobject]@{Thumbprint=$pin}
        TimeStamperCertificate=if ($script:timestamp) {'test'} else {$null}
    }
}
function Assert-Blocked([scriptblock]$Run, [string]$Message) {
    try { & $Run | Out-Null } catch { if ($_.Exception.Message.Contains($Message)) {return}; throw }
    throw "Expected rejection: $Message"
}
function New-FixturePlan { New-SigningPlan "$root/cache" 'fixture' $pin "$root/old" }
$one="$root/work/one.dll"
$two="$root/work/two.dll"
New-Fixture $one 2
New-Fixture $two 2
$plan=New-FixturePlan
Add-SigningInput $plan $one 'one.dll'
Add-SigningInput $plan $two 'two.dll'
if ($plan.Counts.new -ne 1 -or $plan.Counts.duplicate -ne 1) {throw 'Wrong first estimate'}
$records=@(Invoke-PlannedSigning $plan $one 'fixture'; Invoke-PlannedSigning $plan $two 'fixture')
Assert-ReleaseSignatureRecords $records
if ($script:calls -ne 1 -or $records[0].Sha256 -ne $records[1].Sha256) {throw 'Duplicate was signed twice'}
$entry=$plan.Items[$one].Cache
New-Fixture $one 2
$plan=New-FixturePlan
Add-SigningInput $plan $one 'one.dll'
if ($plan.Counts.cache -ne 1 -or $plan.Counts.new -ne 0) {throw 'Wrong warm estimate'}
$hit=Invoke-PlannedSigning $plan $one 'fixture'
if ($hit.SignedNow -or $hit.Sha256 -ne $records[0].Sha256) {throw 'Cache was not reused'}
New-Fixture $one 3
$plan=New-FixturePlan
Add-SigningInput $plan $one 'one.dll'
if ($plan.Counts.new -ne 1) {throw 'Changed input was reused'}
New-Fixture $one 4
Assert-Blocked { Invoke-PlannedSigning $plan $one 'fixture' } 'Signing input changed'
New-Fixture $one 2
$script:timestamp=$false
Assert-Blocked { Add-SigningInput (New-FixturePlan) $one 'one.dll' } 'Invalid signed cache entry'
$script:timestamp=$true
$changed=New-SigningPlan "$root/cache" fixture ('B'*40) "$root/old"
Add-SigningInput $changed $one 'one.dll'
if ($changed.Counts.new -ne 1) {throw 'Certificate rotation reused stale bytes'}
New-Fixture $entry 3
Add-FixtureSignature $entry
Assert-Blocked { Add-SigningInput (New-FixturePlan) $one 'one.dll' } 'Invalid signed cache entry'

# A matching recipe can reuse a complete signed module even when the new build has different bytes.
. (Join-Path $dashboard 'protected-modules.ps1')
$module=@{ InputKey='c'*64; SignedHash=$null }
$prior="$root/old/mod.dll"
$target="$root/work/mod.dll"
New-Fixture $prior 9
Add-FixtureSignature $prior
New-Fixture $target 1
$plan=New-FixturePlan
$before=(Get-FileHash $prior).Hash
Save-ProtectedModuleRecord $plan $module $before
Save-ProtectedModuleRecord $plan $module $before
Restore-ProtectedModule $plan $module 'mod.dll' "$root/work"
Add-SigningInput $plan $target 'mod.dll' -Module $module
$hit=Invoke-PlannedSigning $plan $target fixture
if ($hit.SignedNow -or $hit.SigningAction -ne 'previous' -or $hit.Sha256 -ne $before) {throw 'Signed module not reused'}
New-Fixture $target 2
Assert-Blocked { Add-SigningInput (New-FixturePlan) $target 'mod.dll' -Module $module } 'Protected module changed'
$module.SignedHash=$null
$script:timestamp=$false
Assert-Blocked { Restore-ProtectedModule $plan $module 'mod.dll' "$root/work" } 'Trusted timestamp missing'
$script:timestamp=$true
$plan.Thumbprint='B'*40
Assert-Blocked { Restore-ProtectedModule $plan $module 'mod.dll' "$root/work" } 'Unexpected module signer'
$plan=New-FixturePlan
New-Fixture $prior 3
Add-FixtureSignature $prior
Restore-ProtectedModule $plan $module 'mod.dll' "$root/work"
if ($module.SignedHash) {throw 'Wrong previous file accepted'}
$module.InputKey='d'*64
Restore-ProtectedModule $plan $module 'mod.dll' "$root/work"
Add-SigningInput $plan $target 'mod.dll' -Module $module
if ($plan.Counts.new -ne 1 -or $script:calls -ne 1) {throw 'Changed inputs did not force new signing'}
Write-Output 'PASS: protected module reuse, recipe changes, signer, timestamp and replacement checks.'

# Both installer calls run through the shared entry point, not a separate signing path.
$InstallerSigningSession=@{Plan=New-FixturePlan; InstallerName='SIRIUS LENS Installer 1.0.2.exe'}
foreach ($name in 'LensUnInstaller.exe','LensInstaller.exe') {
    $target="$root/work/$name"
    $old=if ($name -eq 'LensInstaller.exe') {$InstallerSigningSession.InstallerName} else {$name}
    New-Fixture $target $name.Length
    Copy-Item -LiteralPath $target -Destination "$root/old/$old"
    Add-FixtureSignature "$root/old/$old"
    $result=Invoke-ReleaseSigning $target fixture
    if ($result.SignedNow -or $result.SigningAction -ne 'previous') {throw 'Previous installer was not reused'}
}
if ($script:calls -ne 1) {throw 'Unexpected signer usage'}
Write-Output "PASS: cache reuse, deduplication, changed bytes, tamper checks, timestamp, rollover and installer reuse. Fixture: $root"
