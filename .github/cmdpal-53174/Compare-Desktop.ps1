$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,WindowsBase,UIAutomationTypes,UIAutomationClient
. .\.github\skills\powertoys-verification\scripts\pt-desktop.ps1
. .\.github\skills\powertoys-verification\scripts\pt-sendinput-chord.ps1
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Mouse53174 {
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
  public static void Click() {mouse_event(2,0,0,0,UIntPtr.Zero);System.Threading.Thread.Sleep(75);mouse_event(4,0,0,0,UIntPtr.Zero);}
}
"@
$pkg=[PSCustomObject]@{PackageFamilyName=(Get-Content cloud-pfn.txt -First 1);PackageFullName='Microsoft.CommandPalette.Dev'}
if(!$pkg){throw 'Developer package missing'}
$folder=Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalState"
New-Item -ItemType Directory -Force $folder | Out-Null
$settings=Join-Path $folder 'settings.json'
if(Test-Path $settings){throw 'Unexpected existing settings on new runner'}
'{"EnableDock":true,"DockSettings":{"AutoHide":false}}' | Set-Content $settings -Encoding ASCII
$session=(Get-Process -Id $PID).SessionId
Write-Output "DESKTOP session=$session package=$($pkg.PackageFullName) login-elevated=$(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
function Test-Display([long]$handle){
 $h=[IntPtr]$handle
 return ([PtDesktop]::IsWindow($h) -and [PtDesktop]::IsWindowVisible($h) -and ![PtDesktop]::IsCloaked($h))
}
function Get-Front { [PtDesktop]::GetForegroundWindow().ToInt64() }
function Invoke-Shortcut {Send-PtChord -Mods 0x5B,0xA4 -Key 0x20 | Out-Null}
function Get-VisibleApp { Get-PtNativeWindow -ProcessId $appId -Visible | Where-Object { (Test-Display $_.Hwnd) -and $_.Rect.Right-$_.Rect.Left -gt 70 -and $_.Rect.Bottom-$_.Rect.Top -gt 15 } }
function Show-Status($tag){
 $fg=Get-Front
 $summary=@(foreach ($w in Get-VisibleApp){"$($w.Hwnd):$($w.ClassName)[$($w.Rect.Left),$($w.Rect.Top),$($w.Rect.Right),$($w.Rect.Bottom)]"})
 $f=[Windows.Automation.AutomationElement]::FocusedElement
 $focus=if($f -and $f.Current.ProcessId -eq $appId){$f.Current.AutomationId}else{'external'}
 Write-Output "$tag foreground=$fg focus=$focus visible=$($summary -join ';')"
}
function Get-ByProperty([long]$hw,[string]$what,[string]$val){
 $el=[Windows.Automation.AutomationElement]::FromHandle([IntPtr]$hw)
 $prop=if($what -eq 'name'){[Windows.Automation.AutomationElement]::NameProperty}else{[Windows.Automation.AutomationElement]::AutomationIdProperty}
 $cond=[Windows.Automation.PropertyCondition]::new($prop,$val)
 $el.FindFirst([Windows.Automation.TreeScope]::Descendants,$cond)
}
function Get-Search([long]$hw){Get-ByProperty $hw id 'MainSearchBox'}
function Confirm-App { if(!(Get-Process -Id $appId -ErrorAction SilentlyContinue)){throw 'CmdPal stopped unexpectedly'} }
function Confirm-Typing {
 if((Get-Front) -ne $main -or !(Test-Display $main)){throw 'Not typing into an inactive window'}
 Send-PtChord -Key 0x5A | Out-Null
 Start-Sleep -Milliseconds 500
 $box=Get-Search $main
 $value=$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
 if($value -notmatch 'z$'){throw 'MainSearchBox did not receive z'}
 Send-PtChord -Mods 0x11 -Key 0x41 | Out-Null
 Send-PtChord -Key 0x08 | Out-Null
 Start-Sleep -Milliseconds 350
}
Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$($pkg.PackageFamilyName)!App"
for($i=0;$i -lt 45;$i++){
 $app=Get-Process -Name Microsoft.CmdPal.UI -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session | Select-Object -First 1
 if($app){break}
 Start-Sleep 1
}
if(!$app){throw 'No running CmdPal after package activation'}
$appId=$app.Id
Start-Sleep 10
Confirm-App
Show-Status 'START'
$dockWin=Get-VisibleApp | Where-Object {$_.Rect.Right-$_.Rect.Left -gt 600 -and $_.Rect.Bottom-$_.Rect.Top -lt 130} | Select-Object -First 1
if(!$dockWin){throw 'No top Dock on the primary monitor'}
$dock=$dockWin.Hwnd
function Find-Main {
 foreach($win in Get-VisibleApp){
   if($win.Hwnd -ne $dock -and $win.ClassName -like 'WinUI*' -and $win.Rect.Right-$win.Rect.Left -gt 380 -and (Get-Search $win.Hwnd)){return $win.Hwnd}
 }
}
$main=Find-Main
if(!$main){ Invoke-Shortcut; Start-Sleep 3; $main=Find-Main }
Show-Status 'CALIBRATION'
if(!$main -or (Get-Front) -ne $main){throw 'Could not identify a foreground main search window'}
Write-Output "CALIBRATED main=$main dock=$dock"
Confirm-Typing
Invoke-Shortcut
Start-Sleep 1
if(Test-Display $main){throw 'Shortcut control did not hide the main window'}
Invoke-Shortcut
Start-Sleep 2
if(!(Test-Display $main) -or (Get-Front) -ne $main){throw 'Shortcut control did not open the main window'}
Invoke-Shortcut
Start-Sleep 1
if(Test-Display $main){throw 'Control did not return to hidden'}
Write-Output 'CONTROL passed: shortcut opens and closes the palette; real typing reaches MainSearchBox'
$homeButton=Get-ByProperty $dock name 'Home'
if($homeButton){
 $bounds=$homeButton.Current.BoundingRectangle
 Write-Output "HOME button=$bounds"
}
if($homeButton -and !$bounds.IsEmpty -and $bounds.Width -gt 0){
 $x=[int]($bounds.X+$bounds.Width/2)
 $y=[int]($bounds.Y+$bounds.Height/2)
}else{
 $x=$dockWin.Rect.Left+23
 $y=[int](($dockWin.Rect.Top+$dockWin.Rect.Bottom)/2)
}
$ok=0
$bothHidden=0
foreach($attempt in 1..3){
 Confirm-App
 if(Test-Display $main){throw 'Expected hidden main window at the start of each run'}
 [PtDesktop]::SetCursorPos($x,$y) | Out-Null
 Start-Sleep -Milliseconds 300
 [Mouse53174]::Click()
 Start-Sleep -Milliseconds 1600
 Show-Status "DOCK-$attempt"
 $popup=@(Get-VisibleApp | Where-Object { $_.Hwnd -ne $dock -and $_.Hwnd -ne $main -and $_.Rect.Bottom-$_.Rect.Top -gt 100 -and $_.Rect.Right-$_.Rect.Left -gt 200 })
 $focus=[Windows.Automation.AutomationElement]::FocusedElement
 $dockSearch=$focus -and $focus.Current.ProcessId -eq $appId -and $focus.Current.AutomationId -eq 'MainSearchBox'
 if(!$dockSearch -and !($popup.Count -and ($popup | Where-Object { Get-Search $_.Hwnd }))){throw 'No evidence of an active Dock search box'}
 if(!$popup.Count -and !(Test-Display $main)){throw 'No verifiable popup HWND'}
 $popHandles=@($popup | ForEach-Object {$_.Hwnd})
 Write-Output "POPUP $attempt handles=$popHandles searchFocused=$dockSearch sharedMain=$(Test-Display $main)"
 Invoke-Shortcut
 $watch=[Diagnostics.Stopwatch]::StartNew()
 $prev=''
 do {
  $current="mainVisible=$(Test-Display $main) foreground=$(Get-Front)"
  if($current -ne $prev){Write-Output "SAMPLE $attempt elapsed=$($watch.ElapsedMilliseconds)ms $current"; $prev=$current}
  Start-Sleep -Milliseconds 40
 } while ($watch.ElapsedMilliseconds -lt 2400)
 Show-Status "AFTER-$attempt"
 Confirm-App
 if(@($popHandles | Where-Object { Test-Display $_ }).Count){throw 'Dock flyout remained visible'}
 if(!(Test-Display $main)){
  $bothHidden++
  Write-Output "RESULT $attempt BOTH_HIDDEN"
 }elseif((Get-Front) -eq $main){
  Confirm-Typing
  Invoke-Shortcut
  Start-Sleep 1
  if(Test-Display $main){throw 'Repeat shortcut did not hide the main window'}
  $ok++
  Write-Output "RESULT $attempt MAIN_FOCUSED typing=pass toggle=pass"
 }else{throw 'Main palette was visible without foreground focus'}
 Start-Sleep 1
}
Write-Output "SUMMARY mainFocused=$ok bothHidden=$bothHidden"
if($ok -ne 3){throw 'The main palette did not stay open on all attempts'}
