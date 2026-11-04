$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'FolderLock.ps1') -LibraryOnly
$base=Join-Path $PSScriptRoot ('.test-image-stream-'+[guid]::NewGuid().ToString('N'))
function Assert($condition,[string]$message){if(-not $condition){throw $message}}
try {
    $root=Join-Path $base 'pictures';[void][IO.Directory]::CreateDirectory($root)
    $expected=@{}
    $index=0
    foreach($extension in @('jpg','jpeg','png','gif','bmp','webp','tif','tiff','heic','heif','avif','ico','JPG','txt','pdf','docx','zip','exe','ps1','custom','')) {
        $name='sample-'+($index++)
        if($extension){$name+='.'+$extension}
        $file=Join-Path $root $name
        $bytes=New-Object byte[] 12345;[Random]::new(71).NextBytes($bytes)
        [IO.File]::WriteAllBytes($file,$bytes)
        $zone="[ZoneTransfer]`r`nZoneId=3`r`nHostUrl=https://example.invalid/$name`r`n"
        Set-Content -LiteralPath $file -Stream Zone.Identifier -Value $zone -NoNewline -Encoding UTF8
        $expected[$name]=@{Hash=(Get-FileHash -LiteralPath $file).Hash;Data=[Convert]::ToBase64String([byte[]](Get-Content -LiteralPath $file -Stream Zone.Identifier -Encoding Byte -ReadCount 0))}
    }
    $engine=New-Object FolderLock.VaultEngine((Join-Path $PSScriptRoot 'build\tools\rclone.exe'))
    $password='image-stream-test-password'
    $engine.Convert($root,$password,(New-Object FolderLock.Work))
    Assert ([FolderLock.VaultEngine]::Read($root).State -eq 'ready') 'Downloaded pictures were not encrypted'
    foreach($name in $expected.Keys){Assert (-not(Test-Path -LiteralPath (Join-Path $root $name))) 'Converted plaintext remains'}
    $info=[FolderLock.VaultEngine]::Read($root)
    $crypt=New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $crypt['RCLONE_CONFIG_TEST_TYPE']='crypt'
    $crypt['RCLONE_CONFIG_TEST_REMOTE']=Join-Path $root '.folderlock\data'
    $crypt['RCLONE_CONFIG_TEST_PASSWORD']=$engine.Command(@('obscure','-'),$null,$password)
    $crypt['RCLONE_CONFIG_TEST_PASSWORD2']=$engine.Command(@('obscure','-'),$null,$info.Salt)
    $crypt['RCLONE_CONFIG_TEST_FILENAME_ENCODING']=$info.FilenameEncoding
    $export=Join-Path $base 'export'
    [void]$engine.Command(@('copy','test:',$export),$crypt,$null)
    foreach($name in $expected.Keys){Assert ((Get-FileHash -LiteralPath (Join-Path $export $name)).Hash -eq $expected[$name].Hash) "Image bytes changed: $name"}
    $origins=Join-Path $base 'origins'
    $engine.ExportDownloadOrigins($root,$password,$origins)
    $records=@(Get-ChildItem -LiteralPath $origins -File)
    Assert ($records.Count -eq $expected.Count) 'Origin records missing'
    $seen=@{}
    foreach($saved in $records){
        $record=Get-Content -LiteralPath $saved.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert ($expected.ContainsKey($record.Path) -and -not $seen.ContainsKey($record.Path)) 'Unexpected or duplicate origin path'
        Assert ($record.Data -ceq $expected[$record.Path].Data) 'Origin stream bytes changed'
        Assert ($record.SHA256 -eq $expected[$record.Path].Hash) 'Origin hash differs'
        $seen[$record.Path]=$true
    }
    'PASS: pictures, documents, archives, executables and unknown file types roundtrip with byte-exact origin archives'
} finally {
    $full=[IO.Path]::GetFullPath($base)
    if(-not $full.StartsWith(($PSScriptRoot.TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($full) -notlike '.test-image-stream-*'){throw 'Unsafe cleanup'}
    if(Test-Path -LiteralPath $full){Remove-Item -LiteralPath $full -Recurse -Force}
}
