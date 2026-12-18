$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$dashboard = Split-Path $PSScriptRoot -Parent
$repo = Split-Path (Split-Path $dashboard -Parent) -Parent
$root = Join-Path $repo ('artifacts/signing-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root -Force | Out-Null
. (Join-Path $dashboard 'signing.ps1')
$global:fakeSigned = @{}
$global:signCalls = @()
$global:signFailure = ''
$global:timestampFailure = ''
$global:invalidFile = ''
function Get-Command {
    param($Name,$CommandType,$ErrorAction)
    if ($Name -eq 'smctl.exe') { return [pscustomobject]@{Source='Fake-Sign'} }
    if ($Name -eq 'dotnet') { return [pscustomobject]@{Source='dotnet'} }
    throw "Unexpected executable $Name"
}
function Fake-Sign {
    $file = $args[[Array]::IndexOf($args, '--input') + 1]
    $global:signCalls += [IO.Path]::GetFileName($file)
    if ([IO.Path]::GetFileName($file) -eq $global:signFailure) { $global:LASTEXITCODE=1; return }
    Add-Content -LiteralPath $file -Value 'signed-by-fixture'
    $global:fakeSigned[$file] = $true
    $global:LASTEXITCODE=0
}
function Get-AuthenticodeSignature {
    param($LiteralPath)
    $name=[IO.Path]::GetFileName($LiteralPath)
    $status = if ($name -eq $global:invalidFile) { 'HashMismatch' } elseif ($global:fakeSigned.ContainsKey($LiteralPath)) { 'Valid' } else { 'NotSigned' }
    [pscustomobject]@{Status=$status;SignerCertificate=if($status -eq 'Valid'){[pscustomobject]@{Thumbprint='test'}}else{$null};TimeStamperCertificate=if($status -eq 'Valid' -and $name -ne $global:timestampFailure){[pscustomobject]@{Thumbprint='tsa'}}else{$null}}
}
function Expect-Failure([scriptblock]$Action,[string]$Message) {
    $failed=$false
    try { & $Action | Out-Null } catch { $failed=$true }
    if (-not $failed) { throw $Message }
}
# Actual signing helper: new signatures, vendor preservation, invalid signatures, timestamp and byte changes.
$file=Join-Path $root 'SiriusLens.Algorithms.dll'; 'binary' | Set-Content $file
$record=Invoke-ReleaseSigning $file test
if ($record.Status -ne 'Valid' -or $global:signCalls.Count -ne 1) { throw 'Unsigned DLL not signed.' }
$null=Invoke-ReleaseSigning $file test
if ($global:signCalls.Count -ne 1) { throw 'Valid signature was overwritten.' }
Assert-ReleaseSignatureRecords @($record)
Add-Content $file 'changed'
Expect-Failure { Assert-ReleaseSignatureRecords @($record) } 'Post-sign byte mutation was accepted.'
$global:invalidFile='SiriusLens.Algorithms.dll'
Expect-Failure { Invoke-ReleaseSigning $file test } 'Invalid signature was accepted.'
$global:invalidFile='';$global:timestampFailure='SiriusLens.Algorithms.dll'
Expect-Failure { Invoke-ReleaseSigning $file test } 'Missing timestamp was accepted.'
$global:timestampFailure=''

# Run the actual installer publisher in an isolated repository; mock only external dotnet/signing.
$installerSource=Join-Path (Split-Path $repo -Parent) 'lens-installer/scripts/publish.ps1'
$installer=Join-Path $root 'installer'
foreach($folder in @('scripts','LensInstaller','publish')) { New-Item -ItemType Directory -Path (Join-Path $installer $folder) -Force | Out-Null }
Copy-Item $installerSource (Join-Path $installer 'scripts/publish.ps1')
'{"installerVersion":"1.0.0","lens":{"scheme":"https","host":"example.com","port":443}}' | Set-Content (Join-Path $installer 'LensInstaller/SiriusApi.json')
function dotnet {
    $output=$args[[Array]::IndexOf($args,'-o')+1]
    $name=[IO.Path]::GetFileNameWithoutExtension($args[1])
    if($name -eq 'LensInstaller') {
        $payloadArg=@($args | Where-Object { $_ -like '-p:UninstallerPayloadPath=*' })[0]
        $payload=$payloadArg.Substring('-p:UninstallerPayloadPath='.Length)
        $null=Assert-ReleaseSignature -Path $payload -RequireTimestamp
        # Stand-in build embeds exactly the supplied bytes for verification below.
        $content='installer with payload: '+(Get-Content $payload -Raw)
    } else { $content='uninstaller binary' }
    $path=Join-Path $output "$name.exe"
    $content | Set-Content $path
    $global:fakeSigned.Remove($path)
    $global:LASTEXITCODE=0
}
$global:signCalls=@()
$publisher=Join-Path $installer 'scripts/publish.ps1'
& $publisher -KeyAlias test -SigningScriptPath (Join-Path $dashboard 'signing.ps1') | Out-Null
if (($global:signCalls -join ',') -ne 'LensUnInstaller.exe,LensInstaller.exe') { throw 'Installer signing order incorrect.' }
$published=Join-Path $installer 'publish/SIRIUS LENS Installer 1.0.0.exe'
if (-not (Get-Content $published -Raw).Contains('signed-by-fixture')) { throw 'Unsigned payload embedded.' }
$before=(Get-FileHash $published).Hash
foreach($failure in @('LensUnInstaller.exe','LensInstaller.exe')) {
    $global:signFailure=$failure
    Expect-Failure { & $publisher -KeyAlias test -SigningScriptPath (Join-Path $dashboard 'signing.ps1') } 'Signing failure published installer.'
    if ((Get-FileHash $published).Hash -ne $before) { throw 'Signing failure replaced current installer.' }
}
$global:signFailure=''; $global:timestampFailure='LensInstaller.exe'
Expect-Failure { & $publisher -KeyAlias test -SigningScriptPath (Join-Path $dashboard 'signing.ps1') } 'Timestamp failure published installer.'
if ((Get-FileHash $published).Hash -ne $before) { throw 'Verification failure replaced current installer.' }
Write-Output "PASS: DLL signing, valid signature preservation, invalid signature/timestamp rejection, mutation rejection, signed payload order and previous installer preservation. Fixture: $root"
