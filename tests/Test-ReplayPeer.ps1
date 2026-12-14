param([switch]$Write)
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$dest=Join-Path $root 'ReplayPeer_MT5.mqh'
# MetaEditor processes an include path once per translation unit.
$template=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ReplayPeer.template'))
$expected=[regex]::Replace($template,'#include "([^"]+)"',{param($m) [IO.File]::ReadAllText((Join-Path $root $m.Groups[1].Value))})
if($Write){[IO.File]::WriteAllText($dest,$expected,[Text.UTF8Encoding]::new($true))}
if([IO.File]::ReadAllText($dest).Replace("`r","").Trim() -cne $expected.Replace("`r","").Trim()){throw 'Rebuild peer before compiling with tests/Test-ReplayPeer.ps1 -Write'}
'PASS: replay peer uses current zone, day, local and bar calculations.'
