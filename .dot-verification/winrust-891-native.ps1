param(
    [Parameter(Mandatory)][string]$Baseline,
    [Parameter(Mandatory)][string]$Patched,
    [Parameter(Mandatory)][string]$Artifacts
)
$ErrorActionPreference = 'Stop'
$Baseline = (Resolve-Path $Baseline).Path
$Patched = (Resolve-Path $Patched).Path
$Artifacts = (New-Item -ItemType Directory -Force $Artifacts).FullName
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class PhotoTest {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, uint flags);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int max);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, UIntPtr w, IntPtr l, uint flags, uint ms, out UIntPtr result);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, uint attribute, out Rect v, uint size);
    [DllImport("dwmapi.dll")] public static extern int DwmFlush();
}
'@
[void][PhotoTest]::SetProcessDPIAware()
$fixture = Join-Path $Artifacts 'app-data'
$styleDir = (New-Item -ItemType Directory -Force (Join-Path $fixture 'WinRust')).FullName
$style = Join-Path $styleDir 'style.txt'
$picture = Join-Path $fixture 'sample.bmp'
$img = [Drawing.Bitmap]::new(73, 41)
try {
    $brush = [Drawing.Graphics]::FromImage($img)
    try { $brush.Clear([Drawing.Color]::Fuchsia) } finally { $brush.Dispose() }
    $img.Save($picture, [Drawing.Imaging.ImageFormat]::Bmp)
} finally { $img.Dispose() }

function Set-TestStyle([string]$name) {
    Set-Content -Path $style -Value $name -Encoding ascii
}
function Open-Viewer([string]$exe) {
    $p = Start-Process -FilePath $exe -ArgumentList ('"{0}"' -f $picture) -PassThru
    try {
        $limit = [DateTime]::UtcNow.AddSeconds(15)
        do {
            Start-Sleep -Milliseconds 100
            $p.Refresh()
            if ($p.HasExited) { throw "Photo Viewer exited ($($p.ExitCode))" }
            $h = $p.MainWindowHandle
            if ($h -eq [IntPtr]::Zero) { continue }
            $title = [Text.StringBuilder]::new(500)
            [void][PhotoTest]::GetWindowText($h, $title, 500)
            if ($title.ToString() -match 'sample\.bmp.*73x41') {
                if (-not [PhotoTest]::SetWindowPos($h, [IntPtr](-1), 40, 40, 640, 450, 64)) { throw 'SetWindowPos failed' }
                [void][PhotoTest]::SetCursorPos(1, 1)
                return $p
            }
        } while ([DateTime]::UtcNow -lt $limit)
        throw 'App did not open and decode the fixture'
    } catch { if (-not $p.HasExited) { Stop-Process -Id $p.Id }; throw }
}

function Write-Frame([IntPtr]$h, [string]$name, [int]$expected = -1) {
    Start-Sleep -Milliseconds 650
    [void][PhotoTest]::DwmFlush()
    $window = New-Object PhotoTest+Rect
    $buttons = New-Object PhotoTest+Rect
    if (-not [PhotoTest]::GetWindowRect($h, [ref]$window)) { throw 'GetWindowRect failed' }
    $hr = [PhotoTest]::DwmGetWindowAttribute($h, 5, [ref]$buttons, 16) # DWMWA_CAPTION_BUTTON_BOUNDS
    if ($hr -ne 0 -or $buttons.Right -le $buttons.Left -or $buttons.Bottom -le $buttons.Top) { throw "Caption buttons are not measurable (HRESULT $hr)" }
    $file = Join-Path $Artifacts "$name.png"
    $bitmap = [Drawing.Bitmap]::new(($window.Right - $window.Left), ($window.Bottom - $window.Top))
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $dc = $graphics.GetHdc()
            try { $ok = [PhotoTest]::PrintWindow($h, $dc, 2) } finally { $graphics.ReleaseHdc($dc) }
            if (-not $ok) { throw 'PrintWindow failed' }
        } finally { $graphics.Dispose() }
        $bitmap.Save($file, [Drawing.Imaging.ImageFormat]::Png)
        $y = [int](($buttons.Top + $buttons.Bottom) / 2)
        $samples = @(180..290 | ForEach-Object { $bitmap.GetPixel($_, $y).ToArgb() } | Group-Object -NoElement | Sort-Object Count -Descending)
        $colour = [Drawing.Color]::FromArgb([int]$samples[0].Name)
        $top = "RGB($($colour.R),$($colour.G),$($colour.B))"
        if ($expected -ge 0 -and ($colour.R -ne $expected -or $colour.G -ne $expected -or $colour.B -ne $expected -or $samples[0].Count -lt 55)) {
            throw "$name caption expected RGB($expected,$expected,$expected) but saw $top"
        }
        if ($expected -ge 0) {
            $span = ($buttons.Right - $buttons.Left) / 3.0
            $glyphCounts = foreach ($button in 0..2) {
                $midX = [int]($buttons.Left + ($button + 0.5) * $span)
                $hits = 0
                foreach ($px in ($midX - 11)..($midX + 11)) {
                    foreach ($py in ($y - 10)..($y + 10)) {
                        $ink = $bitmap.GetPixel($px, $py)
                        if ([Math]::Abs(([int]$ink.R + $ink.G + $ink.B) / 3.0 - $expected) -ge 100) { $hits++ }
                    }
                }
                if ($hits -lt 8) { throw "$name caption control $button has only $hits high-contrast pixels" }
                $hits
            }
            Write-Host "$name ${top}; high-contrast pixels in caption controls: $glyphCounts"
        } else { Write-Host "$name ${top}" }
        return $colour.ToArgb()
    } finally { $bitmap.Dispose() }
}

function Change-ViewerStyle([IntPtr]$h, [string]$name) {
    Set-TestStyle $name
    $message = [PhotoTest]::RegisterWindowMessage('WinRustStyleChanged')
    $result = [UIntPtr]::Zero
    if ([PhotoTest]::SendMessageTimeout($h, $message, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 2000, [ref]$result) -eq [IntPtr]::Zero) { throw 'Live WinRust style message timed out' }
}

$oldProgramData = $env:ProgramData
$oldStyle = $env:WINRUST_STYLE
try {
    $env:ProgramData = $fixture
    Remove-Item Env:WINRUST_STYLE -ErrorAction SilentlyContinue
    Set-TestStyle 'win11-dark'
    $p = Open-Viewer $Baseline
    try { $beforeDark = Write-Frame $p.MainWindowHandle '891-before-dark' } finally { Stop-Process -Id $p.Id }
    Set-TestStyle 'win11-light'
    $p = Open-Viewer $Baseline
    try { $beforeLight = Write-Frame $p.MainWindowHandle '891-before-light' } finally { Stop-Process -Id $p.Id }
    if ($beforeDark -ne $beforeLight) { throw 'Expected to reproduce theme-insensitive native caption on current main' }
    Set-TestStyle 'win11-dark'
    $p = Open-Viewer $Patched
    try {
        $h = $p.MainWindowHandle
        [void](Write-Frame $h '891-after-dark' 32)
        Change-ViewerStyle $h 'win11-light'
        [void](Write-Frame $h '891-after-light-live' 243)
        Change-ViewerStyle $h 'win11-dark'
        [void](Write-Frame $h '891-after-dark-live' 32)
    } finally { Stop-Process -Id $p.Id }
    Set-TestStyle 'win11-light'
    $p = Open-Viewer $Patched
    try { [void](Write-Frame $p.MainWindowHandle '891-after-light-reopen' 243) } finally { Stop-Process -Id $p.Id }
    'PASS: baseline stayed the same; fixed WinRust Photo Viewer followed both themes on launch and live; the native caption controls remained visible.'
} finally {
    $env:ProgramData = $oldProgramData
    $env:WINRUST_STYLE = $oldStyle
}
