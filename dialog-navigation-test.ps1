$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'FolderLock.ps1') -LibraryOnly
Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System.Reflection;
using System.Windows.Forms;
public static class PasswordNavigationTest {
    public static KeyEventArgs Enter(Control control) {
        var key = new KeyEventArgs(Keys.Enter);
        typeof(Control).GetMethod("OnKeyDown", BindingFlags.Instance | BindingFlags.NonPublic).Invoke(control, new object[] { key });
        return key;
    }
    public static bool Submit(Form form) {
        return (bool)typeof(Form).GetMethod("ProcessDialogKey", BindingFlags.Instance | BindingFlags.NonPublic).Invoke(form, new object[] { Keys.Enter });
    }
}
'@
$script:failure=$null
$script:checks=0
$timer=New-Object System.Windows.Forms.Timer
$timer.Interval=100
$timer.Add_Tick({
    $dialog=[System.Windows.Forms.Application]::OpenForms | Where-Object {$_.Text -eq 'Password navigation test'} | Select-Object -First 1
    if(-not $dialog){return}
    $timer.Stop()
    try {
        $fields=@($dialog.Controls | Where-Object {$_ -is [System.Windows.Forms.TextBox]} | Sort-Object Top)
        $fields[0].Text='password123'
        [void]$fields[0].Focus()
        if($null -ne $dialog.AcceptButton){throw 'First Enter would submit the dialog'}
        $key=[PasswordNavigationTest]::Enter($fields[0])
        if(-not $fields[1].Focused -or -not $key.SuppressKeyPress -or -not $key.Handled){throw 'Enter did not move to confirmation'}
        if($null -eq $dialog.AcceptButton){throw 'Confirmation Enter cannot submit'}
        [void]$fields[0].Focus()
        if($null -ne $dialog.AcceptButton){throw 'Returning to first field enables premature submit'}
        [void][PasswordNavigationTest]::Enter($fields[0])
        $fields[1].Text='password123'
        $script:checks++
        if(-not [PasswordNavigationTest]::Submit($dialog)){throw 'Confirmation Enter was not processed'}
    } catch {
        $script:failure=$_
        $dialog.DialogResult='Cancel';$dialog.Close()
    }
})
$timer.Start()
try {
    $result=Read-Password 'Password navigation test' $true
    if($script:failure){throw $script:failure}
    if($script:checks -ne 1 -or $result -cne 'password123'){throw 'Confirmation Enter did not return the password'}
    'PASS: first Enter focuses confirmation; confirmation Enter submits; refocusing first field resets behavior'
} finally {$timer.Stop();$timer.Dispose()}
