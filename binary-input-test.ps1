$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'FolderLock.ps1') -LibraryOnly
$root = Join-Path $PSScriptRoot ('.test-binary-' + [guid]::NewGuid().ToString('N'))
$previous = [Console]::InputEncoding
try {
    # Reproduce a UTF-8 console whose encoding emits a BOM on .NET Framework.
    [Console]::InputEncoding = [Text.UTF8Encoding]::new($true)
    [void][IO.Directory]::CreateDirectory($root)
    $vault = Join-Path $root 'source'
    [void][IO.Directory]::CreateDirectory($vault)
    $expected = @{}
    foreach ($size in @(0, 27, 65537)) {
        $bytes = New-Object byte[] $size
        for ($i = 0; $i -lt $size; $i++) { $bytes[$i] = $i % 256 }
        $name = "binary-$size.bin"
        $path = Join-Path $vault $name
        [IO.File]::WriteAllBytes($path, $bytes)
        $expected[$name] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
    $engine = New-Object FolderLock.VaultEngine($RclonePath)
    $password = 'temporary-binary-test-password'
    $engine.Convert($vault, $password, (New-Object FolderLock.Work))
    if ([Console]::InputEncoding.GetPreamble().Length -ne 3) { throw 'Console encoding was not restored' }
    $info = [FolderLock.VaultEngine]::Read($vault)
    if ($info.State -ne 'ready') { throw 'Conversion incomplete' }
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $map['RCLONE_CONFIG_CHECK_TYPE'] = 'crypt'
    $map['RCLONE_CONFIG_CHECK_REMOTE'] = Join-Path $vault '.folderlock\data'
    $map['RCLONE_CONFIG_CHECK_FILENAME_ENCODING'] = $info.FilenameEncoding
    $map['RCLONE_CONFIG_CHECK_PASSWORD'] = $engine.Command(@('obscure','-'), $null, $password)
    $map['RCLONE_CONFIG_CHECK_PASSWORD2'] = $engine.Command(@('obscure','-'), $null, $info.Salt)
    $export = Join-Path $root 'export'
    [void]$engine.Command(@('copy','check:', $export), $map, $null)
    foreach ($name in $expected.Keys) {
        if (Test-Path -LiteralPath (Join-Path $vault $name)) { throw 'Source survived completed conversion' }
        if ((Get-FileHash -LiteralPath (Join-Path $export $name) -Algorithm SHA256).Hash -ne $expected[$name]) {
            throw "Binary content changed: $name"
        }
    }
    # Legacy interrupted vault: old stdin prefixed both password and salt with BOM.
    $legacy = Join-Path $root 'legacy'
    $store = Join-Path $legacy '.folderlock'
    [void][IO.Directory]::CreateDirectory($store)
    $legacyInfo = @{ Version=2; Id=[guid]::NewGuid().ToString('N'); Salt='legacy-test-salt'; State='converting'; FilenameEncoding='base32768' }
    [IO.File]::WriteAllText((Join-Path $store 'vault.json'), ($legacyInfo | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    $legacyMap = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $legacyMap['RCLONE_CONFIG_OLD_TYPE']='crypt'
    $legacyMap['RCLONE_CONFIG_OLD_REMOTE']=Join-Path $store 'keycheck'
    $legacyMap['RCLONE_CONFIG_OLD_PASSWORD']=$engine.Command(@('obscure','-'),$null,([char]0xFEFF + $password))
    $legacyMap['RCLONE_CONFIG_OLD_PASSWORD2']=$engine.Command(@('obscure','-'),$null,([char]0xFEFF + $legacyInfo.Salt))
    [void]$engine.Command(@('rcat','old:check'),$legacyMap,([char]0xFEFF + 'FolderLock:' + $legacyInfo.Id))
    $source=Join-Path $legacy 'keep.bin'
    [IO.File]::WriteAllBytes($source, [byte[]]@(0,255,1,128))
    $before=(Get-FileHash -LiteralPath $source).Hash
    $rejected=$false
    try { $engine.Convert($legacy,'wrong-password',(New-Object FolderLock.Work)) } catch { $rejected=$true }
    if (-not $rejected -or (Get-FileHash -LiteralPath $source).Hash -ne $before) { throw 'Legacy wrong-password protection failed' }
    $engine.Convert($legacy,$password,(New-Object FolderLock.Work))
    $engine.Authenticate($legacy,$password)
    $saved=Get-Content -LiteralPath (Join-Path $store 'vault.json') -Raw | ConvertFrom-Json
    if ($saved.InputFormat -ne 'utf8-bom' -or $saved.State -ne 'ready' -or (Test-Path -LiteralPath $source)) { throw 'Legacy resume failed' }
    $legacyMap['RCLONE_CONFIG_OLD_REMOTE']=Join-Path $store 'data'
    $legacyMap['RCLONE_CONFIG_OLD_FILENAME_ENCODING']='base32768'
    $legacyExport=Join-Path $root 'legacy-export'
    [void]$engine.Command(@('copy','old:', $legacyExport),$legacyMap,$null)
    if ((Get-FileHash -LiteralPath (Join-Path $legacyExport 'keep.bin')).Hash -ne $before) { throw 'Legacy content changed' }
    'PASS: binary roundtrip, encoding restored, legacy BOM vault resume and wrong-password protection'
} finally {
    [Console]::InputEncoding = $previous
    if ($root.StartsWith($PSScriptRoot + '\.test-binary-')) { Remove-Item -LiteralPath $root -Recurse -Force }
}
