<#
.SYNOPSIS
    Masquage/affichage de la fenetre console — helper partage (Bootstrap + App).
    Evite la duplication du P/Invoke ConsoleHider/ConsoleHelper.
#>

if (-not ('MT.ConsoleWindow' -as [type])) {
    Add-Type -Namespace 'MT' -Name 'ConsoleWindow' -MemberDefinition @'
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")]   public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'@ -ErrorAction SilentlyContinue
}

# Le journal n'est pas forcement charge quand Bootstrap masque la console : on teste avant.
function Write-ConsoleDebug {
    param($ErrorRecord)
    if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) {
        Write-ActivityLog "Console : action ignoree ($ErrorRecord)" -Level DEBUG
    }
}

function Hide-Console {
    try { [MT.ConsoleWindow]::ShowWindow([MT.ConsoleWindow]::GetConsoleWindow(), 0) | Out-Null } catch { Write-ConsoleDebug $_ }
}

function Show-Console {
    try { [MT.ConsoleWindow]::ShowWindow([MT.ConsoleWindow]::GetConsoleWindow(), 5) | Out-Null } catch { Write-ConsoleDebug $_ }
}
