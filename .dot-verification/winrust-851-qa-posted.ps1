param([Parameter(Mandatory=$true)][string]$Explorer,[switch]$Grouped)
$ErrorActionPreference='Stop'
# Fork-runner only: exercise the real app without global foreground or SendKeys dependencies.
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_OS -ne 'Windows'){throw 'Use an isolated Windows Actions runner.'}
$exe=(Resolve-Path $Explorer).Path
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
public static class ThumbScreen851 {
  delegate bool EnumProc(IntPtr h, IntPtr p);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,EnumProc f,IntPtr p);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder name,int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h,uint m,UIntPtr w,IntPtr l);
  [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
  public static bool Zoom(IntPtr list,int delta) {
    return PostMessage(list,0x020a,new UIntPtr(unchecked((uint)(delta<<16))|8U),IntPtr.Zero);
  }
  public static bool Refresh(IntPtr list) {
    return PostMessage(list,0x0100,new UIntPtr(0x74U),new IntPtr(1));
  }
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int n);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h,out RECT r);
  [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h,ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  struct RECT {public int l,t,r,b;} struct POINT {public int x,y;}
  public static IntPtr List(IntPtr top) {
    IntPtr result=IntPtr.Zero;
    if(top==IntPtr.Zero) return result;
    EnumChildWindows(top, delegate(IntPtr h,IntPtr p){ var c=new StringBuilder(128);GetClassName(h,c,c.Capacity);
      if(IsWindowVisible(h) && c.ToString()=="SysListView32") {result=h;return false;}return true;},IntPtr.Zero);
    return result;
  }
  public static int[] Visible(IntPtr top,IntPtr list,int[] colors) {
    RECT r; POINT p=new POINT();
    if(!GetClientRect(list,out r)||!ClientToScreen(list,ref p)||r.r<350||r.b<250)
      throw new Exception("INCONCLUSIVE: list is too small to observe: "+r.r+"x"+r.b);
    using(var b=new Bitmap(r.r,r.b)) {
      bool printed;
      using(var g=Graphics.FromImage(b)) {
        var dc=g.GetHdc();
        try { printed=PrintWindow(list,dc,2); } finally { g.ReleaseHdc(dc); }
      }
      var printCounts=printed ? Count(b,colors) : new int[colors.Length];
      if(GetForegroundWindow()!=top) return printCounts;
      try { using(var g=Graphics.FromImage(b)) g.CopyFromScreen(p.x,p.y,0,0,b.Size); }
      catch(System.ComponentModel.Win32Exception) { return printCounts; }
      var screenCounts=Count(b,colors);
      return Sum(screenCounts)>Sum(printCounts) ? screenCounts : printCounts;
    }
  }
  static int Sum(int[] counts) { int result=0; foreach(int count in counts) result+=Math.Min(count,35); return result; }
  static int[] Count(Bitmap b,int[] colors) {
    var counts=new int[colors.Length];
    for(int y=2;y<b.Height;y+=5) for(int x=2;x<b.Width;x+=5){
      Color c=b.GetPixel(x,y);
      for(int i=0;i<colors.Length;i++){int v=colors[i];
        if(Math.Abs(c.R-((v>>16)&255))<=4 && Math.Abs(c.G-((v>>8)&255))<=4 && Math.Abs(c.B-(v&255))<=4)counts[i]++;}
    }return counts;
  }
}
'@
[void][ThumbScreen851]::SetProcessDPIAware()
$colors=[int[]]@(0xe1235b,0x21d186,0x783cdb,0xd39821,0x3798db,0xdf41bd)
$base=Join-Path ([IO.Path]::GetTempPath()) ("winrust-851-"+[guid]::NewGuid().ToString("N"))
$folder=Join-Path $base 'Pictures'; $profile=Join-Path $base 'profile'
[void][IO.Directory]::CreateDirectory($folder); [void][IO.Directory]::CreateDirectory($profile)
if($Grouped) {
  $config=Join-Path $profile 'rust-explorer'
  [void][IO.Directory]::CreateDirectory($config)
  [IO.File]::WriteAllText((Join-Path $config 'group-by-date'),'1')
}
$sizeFile=Join-Path $profile 'WinRust\folder-thumb-size.txt'
function Wait-View($top,$mode) {
  $deadline=[DateTime]::UtcNow.AddSeconds(6)
  do {
    $list=[ThumbScreen851]::List($top)
    if($list -ne [IntPtr]::Zero -and [ThumbScreen851]::SendMessage($list,0x108f,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -eq $mode -and [ThumbScreen851]::SendMessage($list,0x1004,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -eq ($colors.Length+[int]($Grouped -and $mode -eq 1))) { return $list }
    Start-Sleep -Milliseconds 100
  } while([DateTime]::UtcNow -lt $deadline)
  throw "INCONCLUSIVE: active list did not reach view mode $mode with expected fixture count"
}
$initialAppdata=$env:APPDATA; $p=$null
function Sample($top,$lv,$seconds){
  $deadline=[DateTime]::UtcNow.AddSeconds($seconds);$found=0
  do {
    $counts=[ThumbScreen851]::Visible($top,$lv,$colors)
    $found=@($counts|Where-Object {$_ -ge 35}).Count
    if($found -eq $colors.Length){break}
    Start-Sleep -Milliseconds 400
  } while([DateTime]::UtcNow -lt $deadline)
  Write-Host "Visible fixtures: $found/$($colors.Length); per-color sample counts: $($counts -join ',')"
  return $found
}
try {
  for($i=0;$i -lt $colors.Length;$i++){
    $b=New-Object Drawing.Bitmap 128,128
    $g=[Drawing.Graphics]::FromImage($b)
    try{
      $v=$colors[$i]; $g.Clear([Drawing.Color]::FromArgb((($v -shr 16) -band 255),(($v -shr 8) -band 255),($v -band 255)))
      $b.Save((Join-Path $folder ("tile-{0:d2}.png" -f $i)),[Drawing.Imaging.ImageFormat]::Png)
    }finally{$g.Dispose();$b.Dispose()}
  }
  $env:APPDATA=$profile
  $p=Start-Process $exe -ArgumentList @('--new-window',("`"$folder`"")) -PassThru
  $env:APPDATA=$initialAppdata
  $stop=[DateTime]::UtcNow.AddSeconds(15)
  do {Start-Sleep -Milliseconds 200; $p.Refresh(); $top=$p.MainWindowHandle;$lv=[ThumbScreen851]::List($top)} while(($top -eq [IntPtr]::Zero -or $lv -eq [IntPtr]::Zero) -and [DateTime]::UtcNow -lt $stop)
  if($top -eq [IntPtr]::Zero -or $lv -eq [IntPtr]::Zero){throw 'INCONCLUSIVE: Explorer or visible list not found'}
  [void][ThumbScreen851]::ShowWindow($top,3)
  [void][ThumbScreen851]::SetForegroundWindow($top) # Optional for the screenshot path.
  $lv=Wait-View $top 1
  if(-not [ThumbScreen851]::Zoom($lv,480)){throw 'INCONCLUSIVE: could not deliver Ctrl+wheel to Explorer'}
  $lv=Wait-View $top 0
  if(!(Test-Path -LiteralPath $sizeFile) -or (Get-Content -Raw -LiteralPath $sizeFile).Trim() -ne '96') {
    throw 'INCONCLUSIVE: Ctrl+wheel did not reach Large icons (96)'
  }
  Write-Host 'After Details -> Large icons (+4 Ctrl+wheel notches)'
  $first=Sample $top $lv 10
  if(-not [ThumbScreen851]::Refresh($lv)){throw 'INCONCLUSIVE: could not deliver F5 to Explorer'}
  Start-Sleep -Milliseconds 350
  Write-Host 'After F5 (positive control)'; $refresh=Sample $top $lv 15
  if($refresh -ne $colors.Length){throw 'INCONCLUSIVE: F5 positive control could not display all fixture colors'}
  if($first -ne $colors.Length){throw 'REPRODUCED: colors missing after large-icon switch; F5 restores all'}
  if(-not [ThumbScreen851]::Zoom($lv,480) -or -not [ThumbScreen851]::Zoom($lv,-480)){throw 'INCONCLUSIVE: could not deliver rapid icon-size change'}
  Start-Sleep -Milliseconds 400
  $lv=Wait-View $top 0
  if((Get-Content -Raw -LiteralPath $sizeFile).Trim() -ne '96'){throw 'INCONCLUSIVE: could not return to 96 after rapid resize'}
  $rapid=Sample $top $lv 10
  if($rapid -ne $colors.Length){throw 'Large icon thumbnails missing after a rapid resize'}
  Write-Host "PASS: all fixture colors visible without refreshing and after rapid resize (grouped=$Grouped)."
} finally {
  $env:APPDATA=$initialAppdata
  if($p -and !$p.HasExited){[void]$p.CloseMainWindow();if(!$p.WaitForExit(3000)){$p.Kill();$p.WaitForExit()}}
  if([IO.Directory]::Exists($base)){[IO.Directory]::Delete($base,$true)}
}
