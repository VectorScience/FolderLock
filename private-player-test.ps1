param([string]$VideoSample)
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
    if ($VideoSample) { Copy-Item -LiteralPath $VideoSample -Destination (Join-Path $root 'Clip.mp4') }
    else { [IO.File]::WriteAllText((Join-Path $root 'Clip.mp4'), 'root sample') }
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
    $appearance = $window.Controls['PlayerAppearance']
    if (-not [System.Windows.Forms.SystemInformation]::HighContrast) {
        $appearance.SelectedIndex = 1
        if ($list.BackColor -ne [Drawing.Color]::White -or $search.ForeColor.GetBrightness() -gt 0.4) { throw 'Light mode did not apply readable list and input colors.' }
        $appearance.SelectedIndex = 2
        if ($list.BackColor.GetBrightness() -gt 0.3 -or $search.ForeColor.GetBrightness() -lt 0.7) { throw 'Dark mode did not apply readable list and input colors.' }
    }
    $list.Items[1].Selected = $true
    $changeView = $window.Controls['ChangeMediaView']
    $changeView.PerformClick()
    if ($list.View -ne 'LargeIcon' -or $list.SelectedItems[0].Tag.Name -cne 'Clip.mp4') { throw 'The preview view lost the selected video.' }
    if ($VideoSample) {
        $images = $list.GetType().GetField('images', 'Instance,NonPublic').GetValue($list)
        $screenPath = $drive + '\Clip.mp4'
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while (-not $images.ContainsKey($screenPath) -and [DateTime]::UtcNow -lt $deadline) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 25
        }
        if (-not $images.ContainsKey($screenPath) -or -not $images[$screenPath]) { throw 'The preview view did not decode the video sample.' }
        if ($images[$screenPath].Width -gt 160 -or $images[$screenPath].Height -gt 100) { throw 'The video preview exceeds the thumbnail size.' }
    }
    $normalSize = $window.Size
    $window.Size = $window.MinimumSize
    $list.BeginUpdate()
    try {
        foreach ($number in 1..18) {
            $folder = [System.Windows.Forms.ListViewItem]::new("Preview layout $number", 0)
            $folder.Tag = $directory
            [void]$list.Items.Add($folder)
        }
    } finally { $list.EndUpdate() }
    [System.Windows.Forms.Application]::DoEvents()
    $first = $list.Items[0].GetBounds('Icon')
    $second = $list.Items[1].GetBounds('Icon')
    $third = $list.Items[2].GetBounds('Icon')
    if ($first.Y -ne $second.Y -or $second.X -le $first.X -or $third.Y -le $first.Y -or $third.X -ne $first.X) {
        throw "Expected exactly two previews per row at minimum window size with a scrollbar. Got $first, $second, $third."
    }
    while ($list.Items.Count -gt 2) { $list.Items.RemoveAt($list.Items.Count - 1) }
    $window.Size = $normalSize
    $changeView.PerformClick()
    if ($list.View -ne 'Details' -or $list.SelectedItems[0].Tag.Name -cne 'Clip.mp4') { throw 'Returning to the list lost the selected video.' }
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
    Write-Host 'Private player appearance, preview view, search, sorting and encrypted notes passed.'
} finally {
    if ($script:privatePlayer -and -not $script:privatePlayer.IsDisposed) { $script:privatePlayer.Close() }
    if ($form) { $form.Dispose() }
    if ($mount -and -not $mount.Closed) { $mount.Lock((New-Object FolderLock.Work), 30) }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root, $true) }
}
