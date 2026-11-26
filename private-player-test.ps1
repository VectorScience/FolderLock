$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'FolderLock.ps1') -LibraryOnly
[System.Windows.Forms.Application]::SetUnhandledExceptionMode('ThrowException')
$root = Join-Path $PSScriptRoot ('.test-player-' + [guid]::NewGuid().ToString('N').Substring(0,8))
$password = 'private-player-test-password'
$engine = New-Object FolderLock.VaultEngine($RclonePath)
$drive = 90..68 | ForEach-Object { ([char]$_).ToString() + ':' } | Where-Object { -not [IO.Directory]::Exists($_ + '\') } | Select-Object -First 1
if (-not $drive) { throw 'No free drive letter for the private player test.' }
$mount = $null
$form = $null
try {
    [void][IO.Directory]::CreateDirectory((Join-Path $root 'nested'))
    [IO.File]::WriteAllText((Join-Path $root 'Clip.mp4'), 'root sample')
    [IO.File]::WriteAllText((Join-Path $root 'nested\Clip.mp4'), 'nested sample')
    [IO.File]::WriteAllText((Join-Path $root 'nested\ignore.txt'), 'not a video')
    [IO.File]::SetLastWriteTimeUtc((Join-Path $root 'Clip.mp4'), [DateTime]::new(2024, 1, 1))
    [IO.File]::SetLastWriteTimeUtc((Join-Path $root 'nested\Clip.mp4'), [DateTime]::new(2025, 1, 1))
    $engine.Convert($root, $password, (New-Object FolderLock.Work))
    $mount = $engine.Open($root, $password, $drive)
    $directory = [IO.DirectoryInfo]::new($drive + '\')
    $notes = $mount.ReadMediaNotes()
    if ($notes.Count) { throw 'A legacy vault without a notes file must load an empty collection.' }

    $tokens = $errors = $null
    $source = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'FolderLock.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw $errors[0].Message }
    $player = $source.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-PrivatePlayer' }, $true)
    $secret = 'private note 5319' + [Environment]::NewLine + ([char]0x5907) + ([char]0x6CE8)
    $showEditor = 'try { if ($dialog.ShowDialog($window)'
    $submitEditor = @'
$dialog.Add_Shown({
            $editor.Text = 'private note 5319' + [Environment]::NewLine + ([char]0x5907) + ([char]0x6CE8)
            try { $save.PerformClick() } finally { if ($dialog.Visible) { $dialog.Close() } }
        }.GetNewClosure())
        try { if ($dialog.ShowDialog($window)
'@
    if (-not $player.Extent.Text.Contains($showEditor)) { throw 'The test hook for the note dialog no longer matches.' }
    $playerSource = $player.Extent.Text.Replace($showEditor, $submitEditor)
    $playerSource = [regex]::Replace($playerSource, '(?m)^\s*\[void\]\[System.Windows.Forms.MessageBox\]::Show\(\$dialog,.*$', '                    throw')
    . ([scriptblock]::Create($playerSource))
    $form = New-Object System.Windows.Forms.Form
    $form.Show()
    Show-PrivatePlayer $mount
    [System.Windows.Forms.Application]::DoEvents()
    $window = $script:privatePlayer
    $list = $window.Controls | Where-Object { $_ -is [System.Windows.Forms.ListView] }
    $search = $window.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] -and -not $_.ReadOnly }
    $sort = $window.Controls | Where-Object { $_ -is [System.Windows.Forms.ComboBox] } | Select-Object -First 1
    if ($list.Items.Count -ne 2 -or $list.Items[0].Tag -isnot [IO.DirectoryInfo]) { throw 'Root did not show folders before videos.' }
    $search.Text = 'cLiP.MP4'
    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    while ($list.Items.Count -ne 2 -and [DateTime]::UtcNow -lt $deadline) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 25
    }
    if ($list.Items.Count -ne 2 -or $list.Items[0].Tag.FullName -cne ($drive + '\nested\Clip.mp4')) { throw 'Filename search or newest-first ordering failed.' }
    $sort.SelectedIndex = 1
    if ($list.Items[0].Tag.FullName -cne ($drive + '\Clip.mp4')) { throw 'Oldest-first ordering failed.' }

    $list.Items[0].Selected = $false
    $list.Items[1].Selected = $true
    $editorButton = $window.Controls['EditMediaNote']
    if (-not $editorButton -or -not $editorButton.Enabled) { throw 'Note editor is unavailable for a selected video.' }
    $editorButton.PerformClick()
    $notes = $mount.ReadMediaNotes()
    if ($notes['nested\Clip.mp4'] -cne $secret) { throw 'The editor did not save the multiline note.' }
    $search.Text = 'PRIVATE NOTE 5319'
    if ($list.Items.Count -ne 1 -or $list.Items[0].Tag.FullName -cne ($drive + '\nested\Clip.mp4')) { throw 'Newly saved note was not searchable in the player.' }
    $search.Clear()
    if ($list.Items.Count -ne 2 -or $list.Items[0].Tag -isnot [IO.DirectoryInfo]) { throw 'Clearing search did not restore the folder browser.' }
    $notes['Clip.mp4'] = 'separate note for the same filename'
    $mount.WriteMediaNotes($notes)
    $encryptedMetadata = Join-Path ([FolderLock.VaultEngine]::StoragePath($root)) 'keycheck'
    foreach ($file in [IO.Directory]::GetFiles($encryptedMetadata, '*', 'AllDirectories')) {
        if ([Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($file)).Contains('private note 5319')) { throw 'Found a plaintext note in vault metadata.' }
    }
    $window.Close()
    $mount.Lock((New-Object FolderLock.Work), 30)
    $mount = $engine.Open($root, $password, $drive)
    $notes = $mount.ReadMediaNotes()
    if ($notes.Count -ne 2 -or $notes['nested\Clip.mp4'] -cne $secret) { throw 'Encrypted notes did not survive a lock and reopen.' }
    $index = [FolderLock.PrivateMediaLibrary]::ScanAsync($directory, [Threading.CancellationToken]::None).GetAwaiter().GetResult()
    $matches = [FolderLock.PrivateMediaLibrary]::Filter($index, $directory, $notes, 'PRIVATE NOTE 5319', $true)
    if ($matches.Length -ne 1 -or $matches[0].FullName -cne ($drive + '\nested\Clip.mp4')) { throw 'Note-only search did not find the nested video.' }
    [void]$notes.Remove('nested\Clip.mp4')
    $mount.WriteMediaNotes($notes)
    if ($mount.ReadMediaNotes().ContainsKey('nested\Clip.mp4')) { throw 'Clearing a note did not persist.' }
    Write-Host 'Private player search, sorting and encrypted notes passed.'
} finally {
    if ($script:privatePlayer -and -not $script:privatePlayer.IsDisposed) { $script:privatePlayer.Close() }
    if ($form) { $form.Dispose() }
    if ($mount -and -not $mount.Closed) { $mount.Lock((New-Object FolderLock.Work), 30) }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root, $true) }
}
