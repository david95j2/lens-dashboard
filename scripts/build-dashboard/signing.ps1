# Shared by dashboard packaging and the installer build. Never publishes on its own.
function Assert-ReleaseSignature {
    param([Parameter(Mandatory)][string]$Path, [switch]$RequireTimestamp)
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate) {
        throw "Signature verification failed: $Path ($($signature.Status)). Publication stopped."
    }
    if ($RequireTimestamp -and -not $signature.TimeStamperCertificate) {
        throw "Trusted timestamp missing: $Path. Publication stopped."
    }
    return $signature
}

function Invoke-ReleaseSigning {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$KeyAlias)
    $before = Get-AuthenticodeSignature -LiteralPath $Path
    $owned = [IO.Path]::GetFileName($Path) -match '^(SiriusLens\.|LensInstaller\.exe$|LensUnInstaller\.exe$)'
    $signedNow = $false
    if ($before.Status -eq 'NotSigned') {
        $tool = (Get-Command -Name 'smctl.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        & $tool sign --dynamic-auth --keypair-alias $KeyAlias --input $Path | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { throw "Signing failed: $Path. Publication stopped." }
        $signedNow = $true
    } elseif ($before.Status -ne 'Valid') {
        # Do not hide an invalid vendor signature by replacing it with our signature.
        throw "Existing signature invalid: $Path ($($before.Status)). Publication stopped."
    }
    $signature = Assert-ReleaseSignature -Path $Path -RequireTimestamp:($owned -or $signedNow)
    [pscustomobject]@{
        Path = $Path
        Status = 'Valid'
        SignedNow = $signedNow
        RequireTimestamp = ($owned -or $signedNow)
        CertificateThumbprint = $signature.SignerCertificate.Thumbprint
        Timestamped = [bool]$signature.TimeStamperCertificate
        Sha256 = (Get-FileHash -LiteralPath $Path).Hash
    }
}

function Assert-ReleaseSignatureRecords {
    param([Parameter(Mandatory)][object[]]$Records)
    if ($Records.Count -eq 0) { throw 'No executable signatures verified.' }
    foreach ($record in $Records) {
        $null = Assert-ReleaseSignature -Path $record.Path -RequireTimestamp:$record.RequireTimestamp
        if ((Get-FileHash -LiteralPath $record.Path).Hash -ne $record.Sha256) {
            throw "Signed file changed after verification: $($record.Path). Publication stopped."
        }
    }
}
