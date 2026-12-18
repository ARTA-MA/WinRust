param([Parameter(Mandatory=$true)][string]$Explorer, [string]$CaptureDir=(Join-Path $env:RUNNER_TEMP 'thumb-captures'), [switch]$Grouped, [switch]$Observe)
$ErrorActionPreference = 'Stop'
$exe = (Resolve-Path $Explorer).Path
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ThumbUI {
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
  public delegate bool Each(IntPtr h, IntPtr param);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, Each each, IntPtr par);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint msg, UIntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  public static string ClassName(IntPtr h) { var s = new StringBuilder(128); GetClassName(h,s,s.Capacity); return s.ToString(); }
  public static IntPtr ActiveList(IntPtr h) {
    IntPtr result = IntPtr.Zero;
    EnumChildWindows(h, delegate(IntPtr child, IntPtr unused) {
      if (IsWindowVisible(child) && ClassName(child) == "SysListView32") { result=child; return false; }
      return true;
    },IntPtr.Zero);
    return result;
  }
  public static void Tap(byte key, bool ctrlShift) {
    if (ctrlShift) { keybd_event(0x11,0,0,UIntPtr.Zero); keybd_event(0x10,0,0,UIntPtr.Zero); }
    keybd_event(key,0,0,UIntPtr.Zero); keybd_event(key,0,2,UIntPtr.Zero);
    if (ctrlShift) { keybd_event(0x10,0,2,UIntPtr.Zero); keybd_event(0x11,0,2,UIntPtr.Zero); }
  }
}
'@
$fixtureRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('winrust-thumbs-' + [Guid]::NewGuid().ToString('N'))
$fixture = Join-Path $fixtureRoot 'Pictures'
$appdata = Join-Path $fixtureRoot 'AppData'
New-Item -ItemType Directory -Force $fixture, $appdata, $CaptureDir | Out-Null
if ($Grouped) {
  New-Item -ItemType Directory (Join-Path $appdata 'rust-explorer') | Out-Null
  New-Item -Type File (Join-Path $appdata 'rust-explorer\group-by-date') | Out-Null
}
$rgb = @('FE0606','0CFE11','0B0BFE','FE11F7','11FEFE','FEEF12','FA7909','08AC66')
for ($i=0; $i -lt $rgb.Length; $i++) {
  $bitmap = [System.Drawing.Bitmap]::new(192,192)
  $g = [System.Drawing.Graphics]::FromImage($bitmap)
  $g.Clear([System.Drawing.ColorTranslator]::FromHtml('#'+$rgb[$i])); $g.Dispose()
  $bitmap.Save((Join-Path $fixture ("fixture-{0:00}.png" -f $i)), [System.Drawing.Imaging.ImageFormat]::Png)
  $bitmap.Dispose()
}
$proc = $null
$oldAppData = $env:APPDATA
function Measure-Thumbs($hwnd,$save) {
  $list = [ThumbUI]::ActiveList($hwnd)
  if ($list -eq [IntPtr]::Zero) { throw 'Explorer list control is not visible' }
  $r = New-Object ThumbUI+Rect
  [void][ThumbUI]::GetWindowRect($list,[ref]$r)
  $bm = [System.Drawing.Bitmap]::new(($r.Right-$r.Left),($r.Bottom-$r.Top))
  try {
    $g = [System.Drawing.Graphics]::FromImage($bm)
    try { $g.CopyFromScreen($r.Left,$r.Top,0,0,$bm.Size) } finally { $g.Dispose() }
    if ($save) { $bm.Save($save,[System.Drawing.Imaging.ImageFormat]::Png) }
    $found = @{}
    for ($y=0; $y -lt $bm.Height; $y+=4) {
      for ($x=0; $x -lt $bm.Width; $x+=4) {
        $pixel = $bm.GetPixel($x,$y)
        $n = '{0:X2}{1:X2}{2:X2}' -f $pixel.R,$pixel.G,$pixel.B
        if ($n -in $rgb) { $found[$n] = 1 }
      }
    }
    return $found.Count
  } finally { $bm.Dispose() }
}
function Wait-View($hwnd,$mode) {
  $deadline = (Get-Date).AddSeconds(6)
  do {
    $list = [ThumbUI]::ActiveList($hwnd)
    if ($list -ne [IntPtr]::Zero -and [ThumbUI]::SendMessage($list,0x108F,[UIntPtr]::Zero,[IntPtr]::Zero).ToInt64() -eq $mode) { return }
    Start-Sleep -Milliseconds 80
  } while ((Get-Date) -lt $deadline)
  throw "Explorer never entered view mode $mode"
}
try {
  $env:APPDATA = $appdata
  $proc = Start-Process -FilePath $exe -ArgumentList ('--new-window "'+$fixture+'"') -PassThru
  $deadline = (Get-Date).AddSeconds(12)
  do { $proc.Refresh(); $hwnd=$proc.MainWindowHandle; Start-Sleep -Milliseconds 100 } while ($hwnd -eq 0 -and (Get-Date) -lt $deadline)
  if ($hwnd -eq 0) { throw "Explorer window did not appear (PID $($proc.Id))" }
  [void][ThumbUI]::SetForegroundWindow($hwnd)
  if ([ThumbUI]::GetForegroundWindow() -ne $hwnd) { throw 'Could not foreground the actual Explorer window' }
  Wait-View $hwnd 1 # LV_VIEW_DETAILS
  # Click empty space well away from the test rows to give the real list keyboard focus.
  $list = [ThumbUI]::ActiveList($hwnd)
  $r = New-Object ThumbUI+Rect
  [void][ThumbUI]::GetWindowRect($list,[ref]$r)
  [void][ThumbUI]::SetCursorPos(($r.Right-90),($r.Bottom-30))
  [ThumbUI]::mouse_event(2,0,0,0,[UIntPtr]::Zero)
  [ThumbUI]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  $misses = 0
  for ($i=0; $i -lt 6; $i++) {
    [ThumbUI]::Tap(0x32,$true) # Ctrl+Shift+2 (Large icons)
    Wait-View $hwnd 0
    Start-Sleep -Milliseconds 2400
    $got = Measure-Thumbs $hwnd (Join-Path $CaptureDir ('large-'+$i+'.png'))
    if ($got -ne $rgb.Length) {
      [ThumbUI]::Tap(0x74,$false) # F5
      Start-Sleep -Milliseconds 1600
      $after = Measure-Thumbs $hwnd (Join-Path $CaptureDir ('f5-'+$i+'.png'))
      if ($after -ne $rgb.Length) { throw "Fixture invalid: attempt $i had only $got/$($rgb.Length) colors before F5 and $after after" }
      $misses++
    }
    Write-Host "Attempt ${i}: $got/$($rgb.Length) thumbnails before refresh"
    [ThumbUI]::Tap(0x36,$true) # Ctrl+Shift+6 (Details)
    Wait-View $hwnd 1
  }
  Write-Host "Visual result: $misses attempts needed refresh, grouped=$Grouped"
  if ($misses -gt 0 -and !$Observe) { throw 'One or more large-icon switches required F5' }
} finally {
  $env:APPDATA = $oldAppData
  if ($proc -and !$proc.HasExited) { $proc.CloseMainWindow() | Out-Null; if (!$proc.WaitForExit(3000)) { Stop-Process -Id $proc.Id } }
  Remove-Item -Recurse -Force $fixtureRoot
}
