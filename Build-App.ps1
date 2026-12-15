param(
    [string]$Version = '2.4.4',
    [switch]$SkipShortcut
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$build = Join-Path $root 'build'
$dist = Join-Path $root 'dist'
$packages = Join-Path $root 'packages'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $compiler)) { throw '找不到 .NET Framework C# 编译器。' }
foreach ($directory in @($build, $dist, $packages)) {
    [void](New-Item -ItemType Directory -Path $directory -Force)
}

& (Join-Path $root 'Build-Icons.ps1') -OutputDirectory $build
$icon = Join-Path $build 'FolderLock.ico'
Copy-Item -LiteralPath $icon -Destination (Join-Path $dist 'FolderLock-brand-v1.ico') -Force

$script = Join-Path $root 'FolderLock.ps1'
$engine = Join-Path $root 'VaultEngine.cs'
$playerView = Join-Path $root 'PrivatePlayerView.cs'
$legacy = Join-Path $root 'Legacy-FolderLock.ps1'
$dependencies = Join-Path $root 'Prepare-Dependencies.ps1'
$rclone = Join-Path $root 'rclone.exe'
if (-not (Test-Path -LiteralPath $rclone)) { $rclone = Join-Path $build 'tools\rclone.exe' }
if (-not (Test-Path -LiteralPath $rclone)) {
    & (Join-Path $root 'Prepare-Dependencies.ps1')
    $rclone = Join-Path $root 'rclone.exe'
}
Copy-Item -LiteralPath $rclone -Destination (Join-Path $dist 'rclone.exe') -Force
$license = Join-Path $root 'rclone-README.txt'
if (-not (Test-Path -LiteralPath $license)) { $license = Join-Path $build 'tools\rclone-v1.75.2-windows-amd64\README.txt' }
Copy-Item -LiteralPath $license -Destination (Join-Path $dist 'rclone-README.txt') -Force
$launcher = Join-Path $root 'Launcher.cs'
$executable = Join-Path $dist 'FolderLock.exe'
$arguments = @(
    '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+',
    "/out:$executable", "/win32icon:$icon",
    "/resource:$script,FolderLock.ps1", "/resource:$icon,FolderLock.ico",
    "/resource:$engine,VaultEngine.cs", "/resource:$playerView,PrivatePlayerView.cs",
    "/resource:$legacy,Legacy-FolderLock.ps1", "/resource:$dependencies,Prepare-Dependencies.ps1",
    '/reference:System.Windows.Forms.dll', $launcher
)
& $compiler @arguments
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $executable)) {
    throw '编译 FolderLock.exe 失败。'
}

$archive = Join-Path $packages ("FolderLock-$Version-Windows.zip")
if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive -Force }
Compress-Archive -LiteralPath @($executable, (Join-Path $dist 'rclone.exe'), (Join-Path $dist 'rclone-README.txt'), (Join-Path $root 'README.md'), (Join-Path $dist 'FolderLock-brand-v1.ico'), (Join-Path $root 'Export-DownloadOrigins.ps1')) -DestinationPath $archive
Write-Host "EXE: $executable"
Write-Host "ZIP: $archive"

if (-not $SkipShortcut) {
    $programs = [Environment]::GetFolderPath('Programs')
    if ([string]::IsNullOrWhiteSpace($programs)) { throw '无法定位当前用户的开始菜单。' }
    [void][System.IO.Directory]::CreateDirectory($programs)
    $shortcutPath = Join-Path $programs 'Folder Lock.lnk'
    $shell = New-Object -ComObject WScript.Shell
    try {
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $executable
        $shortcut.WorkingDirectory = $dist
        $shortcut.IconLocation = (Join-Path $dist 'FolderLock-brand-v1.ico') + ',0'
        $shortcut.Description = 'FolderLock 文件夹加密工具'
        $shortcut.Save()
        $saved = $shell.CreateShortcut($shortcutPath)
        if ($saved.TargetPath -ine $executable -or -not (Test-Path -LiteralPath $saved.TargetPath)) {
            throw '开始菜单快捷方式验证失败。'
        }
        Write-Host "快捷方式已更新: $shortcutPath"
    } finally {
        foreach ($comObject in @($saved, $shortcut, $shell)) {
            if ($null -ne $comObject) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) }
        }
    }
}
