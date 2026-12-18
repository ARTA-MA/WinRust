param([Parameter(Mandatory=$true)][string]$Explorer)
$ErrorActionPreference='Stop'
# Fork-runner only: this observation uses the interactive desktop and sends real keyboard input.
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_OS -ne 'Windows'){throw 'Use an isolated Windows Actions runner.'}
$exe=(Resolve-Path $Explorer).Path
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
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
    if(GetForegroundWindow()!=top) throw new Exception("INCONCLUSIVE: Explorer is not foreground");
    RECT r;POINT p=new POINT();if(!GetClientRect(list,out r)||!ClientToScreen(list, ref p)||r.r<350||r.b<250)
      throw new Exception("INCONCLUSIVE: list is too small to observe");
    var counts=new int[colors.Length];
    using(var b=new Bitmap(r.r,r.b)) {
      using(var g=Graphics.FromImage(b)) g.CopyFromScreen(p.x,p.y,0,0,b.Size);
      for(int y=2;y<r.b;y+=5) for(int x=2;x<r.r;x+=5){
        Color c=b.GetPixel(x,y);
        for(int i=0;i<colors.Length;i++){int v=colors[i];
          if(Math.Abs(c.R-((v>>16)&255))<=4 && Math.Abs(c.G-((v>>8)&255))<=4 && Math.Abs(c.B-(v&255))<=4)counts[i]++;}
      }
    }return counts;
  }
}
'@
[void][ThumbScreen851]::SetProcessDPIAware()
$colors=[int[]]@(0xe1235b,0x21d186,0x783cdb,0xd39821,0x3798db,0xdf41bd,0x5da832,0x2fb8b1)
$base=Join-Path ([IO.Path]::GetTempPath()) ("winrust-851-"+[guid]::NewGuid().ToString("N"))
$folder=Join-Path $base 'Pictures'; $profile=Join-Path $base 'profile'
[void][IO.Directory]::CreateDirectory($folder); [void][IO.Directory]::CreateDirectory($profile)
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
  $ws=New-Object -ComObject WScript.Shell; [void]$ws.AppActivate($p.Id)
  Start-Sleep -Milliseconds 300
  [Windows.Automation.AutomationElement]::FromHandle($lv).SetFocus()
  if([ThumbScreen851]::GetForegroundWindow() -ne $top){throw 'INCONCLUSIVE: Explorer not focused'}
  [Windows.Forms.SendKeys]::SendWait('^+6')
  Start-Sleep -Milliseconds 400
  if([ThumbScreen851]::SendMessage($lv,0x108f,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 1 -or [ThumbScreen851]::SendMessage($lv,0x1004,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne $colors.Length){throw 'INCONCLUSIVE: not in fixture Details view'}
  [Windows.Forms.SendKeys]::SendWait('^+2')
  Start-Sleep -Milliseconds 350
  $lv=[ThumbScreen851]::List($top)
  if([ThumbScreen851]::SendMessage($lv,0x108f,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 0){throw 'INCONCLUSIVE: large icon shortcut not accepted'}
  Write-Host 'After Details -> Large icons'; $first=Sample $top $lv 15
  if([ThumbScreen851]::GetForegroundWindow() -ne $top){throw 'INCONCLUSIVE: Explorer not focused before refresh'}
  [Windows.Forms.SendKeys]::SendWait('{F5}')
  Start-Sleep -Milliseconds 350
  Write-Host 'After F5 (positive control)'; $refresh=Sample $top $lv 15
  if($refresh -ne $colors.Length){throw 'INCONCLUSIVE: F5 positive control could not display all fixture colors'}
  if($first -ne $colors.Length){throw 'REPRODUCED: colors missing after large-icon switch; F5 restores all'}
  Write-Host 'PASS: all fixture colors visible without refreshing.'
} finally {
  $env:APPDATA=$initialAppdata
  if($p -and !$p.HasExited){[void]$p.CloseMainWindow();if(!$p.WaitForExit(3000)){$p.Kill();$p.WaitForExit()}}
  if([IO.Directory]::Exists($base)){[IO.Directory]::Delete($base,$true)}
}
