# A cache entry is never trusted by filename or by an adjacent manifest alone.
# Compare the actual unsigned PE to the signed one, allowing only Authenticode
# checksum/security-directory updates, zero alignment padding and the certificate.
function Test-SignedPeCopy {
    param([string]$Original, [string]$Signed, [string]$OriginalHash)
    $size = (Get-Item -LiteralPath $Original).Length
    $signedSize = (Get-Item -LiteralPath $Signed).Length
    if ($size -lt 160 -or $signedSize -le $size -or $signedSize -gt $size + 1MB) { return $false }
    $inputFile = [IO.BinaryReader]::new([IO.File]::OpenRead($Original))
    try {
        if ($inputFile.ReadUInt16() -ne 0x5A4D) { return $false }
        $inputFile.BaseStream.Position = 60
        $pe = $inputFile.ReadUInt32()
        if ($pe -lt 64 -or $pe + 176 -gt $size) { return $false }
        $inputFile.BaseStream.Position = $pe
        if ($inputFile.ReadUInt32() -ne 0x4550) { return $false }
        $optional = $pe + 24
        $inputFile.BaseStream.Position = $optional
        $directory = switch ($inputFile.ReadUInt16()) {
            267 { $optional + 128 }
            523 { $optional + 144 }
            default { return $false }
        }
        if (!$directory) { return $false }
        $inputFile.BaseStream.Position = $directory
        if ($inputFile.ReadUInt64() -ne 0) { return $false }
        $inputFile.BaseStream.Position = $optional + 64
        $checksum = $inputFile.ReadBytes(4)
    } finally { $inputFile.Dispose() }

    $bytes = [IO.File]::ReadAllBytes($Signed)
    $offset = [BitConverter]::ToUInt32($bytes,$directory)
    $length = [BitConverter]::ToUInt32($bytes,$directory+4)
    if ($offset -ne [Math]::Ceiling($size / 8) * 8 -or $length -lt 8 -or $offset + $length -ne $signedSize) { return $false }
    for ($i=$size; $i -lt $offset; $i++) { if ($bytes[$i] -ne 0) { return $false } }
    [Array]::Copy($checksum,0,$bytes,$optional+64,4)
    [Array]::Clear($bytes,$directory,8)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($bytes,0,$size)).Replace('-','') -eq $OriginalHash }
    finally { $sha.Dispose() }
}

function New-SigningPlan {
    param([string]$CacheRoot, [string]$KeyAlias, [string]$Thumbprint, [string]$PreviousRoot)
    $directory = $null
    if ($Thumbprint) {
        if ($Thumbprint -notmatch '^[0-9a-f]{40}$') { throw 'Invalid signingCertificateThumbprint.' }
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $id = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($KeyAlias))).Replace('-','') }
        finally { $sha.Dispose() }
        $directory = Join-Path $CacheRoot "$($id.Substring(0,16))-$Thumbprint"
        foreach ($folder in $CacheRoot,$directory) {
            if (![IO.Directory]::Exists($folder)) { $null = [IO.Directory]::CreateDirectory($folder) }
            if ((Get-Item -LiteralPath $folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked signing cache directory.' }
        }
    }
    return @{
        Directory=$directory; Thumbprint=$Thumbprint; PreviousRoot=$PreviousRoot
        Items=@{}; Unique=@{}; Counts=[ordered]@{new=0; cache=0; previous=0; duplicate=0; existing=0}
    }
}

function Save-SigningCacheEntry {
    param([string]$Destination, [string]$Source, [string]$SignedHash)
    $tmp = Join-Path (Split-Path -Parent $Destination) ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::Copy($Source,$tmp)
        if ((Get-FileHash -LiteralPath $tmp).Hash -ne $SignedHash) { throw "Signed bytes changed: $Source" }
        [IO.File]::Move($tmp,$Destination)
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}

function Add-SigningInput {
    param($Plan, [string]$Path, [string]$RelativePath, [hashtable]$Module)
    $hash = (Get-FileHash -LiteralPath $Path).Hash
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    $key = "$hash$ext"
    $item = @{ Raw=$hash; Action='new'; Source=$null; SignedHash=$null; Cache=$null }
    if ($Module) {
        # Never fall back to the raw PE cache on a changed or unproven module recipe.
        if ($Module.SignedHash) {
            if ($hash -ne $Module.SignedHash -or $sig.Status -ne 'Valid' -or !$sig.TimeStamperCertificate -or
                $sig.SignerCertificate.Thumbprint -ne $Plan.Thumbprint) { throw "Protected module changed: $Path" }
            $item.SignedHash=$hash
            $item.Action='previous'
        } elseif ($sig.Status -ne 'NotSigned') { throw "Unexpected signed module: $Path" }
    } elseif ($sig.Status -eq 'Valid') {
        $item.Action='existing'
    } elseif ($sig.Status -ne 'NotSigned') {
        throw "Existing signature invalid: $Path ($($sig.Status)). Publication stopped."
    } elseif ($Plan.Unique.ContainsKey($key)) {
        $item.Action='duplicate'
        $item.Source=$Plan.Unique[$key]
    } else {
        $Plan.Unique[$key]=$Path
        if ($Plan.Directory -and $ext -in '.dll','.exe','.pyd') {
            $item.Cache=Join-Path $Plan.Directory $key
            $cached=Test-Path -LiteralPath $item.Cache
            $candidate = if ($cached) { $item.Cache } else { Join-Path $Plan.PreviousRoot $RelativePath }
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                if ((Get-Item -LiteralPath $candidate -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw "Refusing linked signature source: $candidate"
                }
                $signedHash=(Get-FileHash -LiteralPath $candidate).Hash
                $prior=Get-AuthenticodeSignature -LiteralPath $candidate
                if ($prior.Status -eq 'Valid' -and $prior.TimeStamperCertificate -and
                    $prior.SignerCertificate.Thumbprint -eq $Plan.Thumbprint -and
                    (Test-SignedPeCopy $Path $candidate $hash)) {
                    if (!$cached -and !$Plan['EstimateOnly']) { Save-SigningCacheEntry $item.Cache $candidate $signedHash }
                    $item.Action=if ($cached) { 'cache' } else { 'previous' }
                    $item.Source=if ($Plan['EstimateOnly']) { $candidate } else { $item.Cache }
                    $item.SignedHash=$signedHash
                } elseif ($cached) {
                    throw "Invalid signed cache entry: $candidate. No automatic re-signing."
                }
            }
        }
    }
    $Plan.Items[$Path]=$item
    $Plan.Counts[$item.Action]++
}

function Write-SigningEstimate {
    param($Plan, [int]$Pending=0)
    $stats = $Plan.Counts
    Write-Host "SIGNING_PLAN: $($stats.new) $Pending $($stats.cache) $($stats.previous) $($stats.duplicate) $($stats.existing)"
}

function Invoke-PlannedSigning {
    param($Plan, [string]$Path, [string]$KeyAlias)
    $item=$Plan.Items[$Path]
    if (!$item -or (Get-FileHash -LiteralPath $Path).Hash -ne $item.Raw) { throw "Signing input changed: $Path" }
    if ($item.Source) {
        if ($item.Action -eq 'duplicate') { $item.SignedHash=$Plan.Items[$item.Source].SignedHash }
        if (!$item.SignedHash) { throw "Original not signed yet: $Path" }
        [IO.File]::Copy($item.Source,$Path,$true)
        if ((Get-FileHash -LiteralPath $Path).Hash -ne $item.SignedHash) { throw "Signed copy changed: $Path" }
    }
    $record=Invoke-DirectReleaseSigning -Path $Path -KeyAlias $KeyAlias -VerifyOnly:($item.Action -ne 'new') -RequireTimestamp:($item.Action -ne 'existing')
    if ($item.Action -ne 'existing' -and $Plan.Thumbprint -and $record.CertificateThumbprint -ne $Plan.Thumbprint) {
        throw "Unexpected signing certificate for $Path. Check signingCertificateThumbprint."
    }
    if ($item.SignedHash -and $item.SignedHash -ne $record.Sha256) { throw "Signature source changed: $Path" }
    $item.SignedHash=$record.Sha256
    if ($record.SignedNow -and $item.Cache) {
        Save-SigningCacheEntry $item.Cache $Path $record.Sha256
    }
    $record | Add-Member -NotePropertyName SigningAction -NotePropertyValue $item.Action
    return $record
}
