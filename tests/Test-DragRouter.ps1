# Event-level regression of the production mouse router, without any broker calls.
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\DragRouter_MT5.mqh'))
$fn=[regex]::Match($source,'(?s)int DragRoute\(.*?(?=\r?\nbool DragMouseEvent)').Value.Trim().Replace('int DragRoute(', 'public static int DragRoute(')
Add-Type -TypeDefinition ('public static class DragRouterProbe { public static int g_dragOwner=0; public static bool g_dragButtonHeld=false; '+$fn+' }')
function Check($down,$candidate,$preview,$live,$expected,$label) {
 $actual=[DragRouterProbe]::DragRoute($down,$candidate,$preview,$live)
 if($actual -ne $expected){throw "$label : recipient $actual, expected $expected"}
}
for($i=0;$i -lt 1000;$i++) {
 [DragRouterProbe]::g_dragOwner=0; [DragRouterProbe]::g_dragButtonHeld=$false
 Check $false 1 $false $false 0 'Hover does not drag'
 Check $true 1 $false $false 1 'First press owns preview'
 Check $true 2 $true $false 1 'Preview crossing live line keeps ownership'
 Check $true 1 $true $false 1 'Preview crossing other direction keeps ownership'
 Check $false 2 $true $false 1 'Release goes to original preview owner'
 Check $false 2 $false $false 0 'Release cannot modify live position'
 Check $true 2 $false $false 2 'Second press owns live'
 Check $true 1 $false $true 2 'Live crossing preview keeps ownership'
 Check $false 1 $false $true 2 'Live release delivered once'
 Check $false 1 $false $false 0 'Duplicate release has no recipient'
 Check $true 0 $false $false 0 'Press on background'
 Check $true 1 $false $false 0 'Entering preview while held does not start drag'
 Check $false 1 $false $false 0 'Background gesture release does not modify'
 Check $true 1 $false $false 1 'New press starts preview'
 Check $true 2 $false $false 0 'Keyboard canceled preview cannot become live while held'
 Check $false 2 $false $false 0 'Canceled gesture release has no commit'
}
Write-Output 'PASS: 16000 physical mouse transitions; exclusive ownership, first press, crossing, release, cancellation, and no mid-press handoff.'
