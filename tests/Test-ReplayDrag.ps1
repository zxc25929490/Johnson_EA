# Replay price edits run against the production move routine, with no terminal or orders.
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$plan=[IO.File]::ReadAllText((Join-Path $root 'ReplayPlan_MT5.mqh'))
$view=[IO.File]::ReadAllText((Join-Path $root 'ReplayView_MT5.mqh'))
function Get-PlannerFunction([string]$signature) {
    $definition=[regex]::Match($plan,'(?ms)^   '+$signature+'\([^\)]*\)\s*\{.*?^     \}').Value
    if(!$definition){throw "Missing production replay method $signature"}
    return 'static '+$definition.Trim()
}
$price=Get-PlannerFunction 'double Price'
$target=Get-PlannerFunction 'double Target'
$move=(Get-PlannerFunction 'bool Move').Replace('const ReplayLevels &origin','ReplayLevels origin')
$shim=@'
using System;
public static class ReplayDragProbe {
    struct ReplayLevels { public double entry,sl,tp; public bool customTP; }
    static ReplayLevels[] levels=new ReplayLevels[2];
    static bool InpPTP=false;
    static double tick,InpTP3_R=3,InpManRR=3;
    static int digits;
    static bool MathIsValidNumber(double x){return !double.IsInfinity(x) && !double.IsNaN(x);}
    static double MathRound(double x){return Math.Round(x,MidpointRounding.AwayFromZero);}
    static double NormalizeDouble(double x,int digits){return Math.Round(x,digits,MidpointRounding.AwayFromZero);}
    static double MathAbs(double x){return Math.Abs(x);}
'@
$checks=@'
    static ReplayLevels Initial(int d,bool custom) {
        int dir=d==0?1:-1;
        return new ReplayLevels {
            entry=1000, sl=1000-dir*8*tick, tp=1000+dir*(custom?18:24)*tick,
            customTP=custom
        };
    }
    static void Check(ReplayLevels actual,ReplayLevels expected,string label) {
        if(Math.Abs(actual.entry-expected.entry)>1e-8 || Math.Abs(actual.sl-expected.sl)>1e-8 ||
           Math.Abs(actual.tp-expected.tp)>1e-8 || actual.customTP!=expected.customTP)
            throw new Exception(label+" expected "+expected.entry+"/"+expected.sl+"/"+expected.tp+
                " got "+actual.entry+"/"+actual.sl+"/"+actual.tp);
    }
    public static int Exercise() {
        int checks=0;
        foreach(double size in new[]{0.01,0.1,0.25}) {
            tick=size;
            digits=size==0.1?1:2;
            for(int d=0;d<2;d++) foreach(bool custom in new[]{false,true}) {
                int sign=d==0?1:-1;
                ReplayLevels anchor=Initial(d,custom),other=Initial(1-d,!custom);
                levels[1-d]=other;
                for(int part=0;part<4;part++) {
                    string label="tick="+size+" side="+d+" custom="+custom+" part="+part;
                    levels[d]=anchor;
                    // Each event carries total displacement from mouse-down, not from the last frame.
                    double[] offsets={0.2,1.6,3.1,3.1,-1.8};
                    int[] expectedTicks={0,2,3,3,-2};
                    for(int i=0;i<offsets.Length;i++) {
                        double delta=sign*offsets[i]*tick;
                        double rounded=sign*expectedTicks[i]*tick;
                        ReplayLevels expected=anchor;
                        if(part==0 || part==3) expected.entry+=rounded;
                        if(part==1 || part==3) expected.sl+=rounded;
                        if(part==2 && rounded!=0) expected.customTP=true;
                        if(part==2 || part==3) expected.tp+=rounded;
                        else if(!custom) expected.tp=expected.entry+3*(expected.entry-expected.sl);
                        if(!Move(anchor,d,part,delta)) throw new Exception("Valid drag rejected "+label);
                        Check(levels[d],expected,label);
                        Check(levels[1-d],other,"Opposite side "+label);
                        checks++;
                    }
                    ReplayLevels last=levels[d];
                    double invalid=part==0?-10*sign*tick:part==1?10*sign*tick:part==2?-30*sign*tick:-2000;
                    if(Move(anchor,d,part,invalid)) throw new Exception("Invalid drag accepted "+label);
                    Check(levels[d],last,"Rejected move "+label);
                    Check(levels[1-d],other,"Rejected move opposite side "+label);
                    if(Move(anchor,d,part,double.NaN)) throw new Exception("NaN drag accepted "+label);
                    Check(levels[d],last,"Non-finite delta "+label);
                    if(part==0 && custom && Move(anchor,d,part,20*sign*tick))
                        throw new Exception("Entry crossed custom TP "+label);
                    Check(levels[d],last,"Crossed custom TP "+label);
                    checks++;
                }
            }
        }
        return checks;
    }
}
'@
Add-Type -TypeDefinition (@($shim,$price,$target,$move,$checks) -join [Environment]::NewLine)
$count=[ReplayDragProbe]::Exercise()
Write-Output "PASS: $count replay drags, both directions, three tick sizes, fixed and 3R targets, stable origin and invalid moves."

# Ensure both panes use the same three controls, with no order or edit buttons below.
$tools=[regex]::Match($plan,'(?ms)^void ReplayTools\(.*?^  \}').Value
if(!$tools){throw 'ReplayTools missing'}
$buttons=[regex]::Matches($tools,'ReplayButton\([^;]*?"([^"]+)"[^;]*\);')
$labels=@($buttons | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
if([regex]::Matches($tools,'\bReplayButton\s*\(').Count -ne 3 -or $labels.Count -ne 3 -or (Compare-Object @('+','-','TV') $labels -CaseSensitive)){
    throw "Expected only TV, - and + on the dual replay toolbar. Found $labels"
}
if(($plan.Replace($tools,'')+$view) -match '\bReplayButton\s*\(|\bOBJ_BUTTON\b'){
    throw 'Unexpected replay buttons outside the toolbar'
}
Write-Output 'PASS: dual replay toolbar contains only TV and zoom controls.'
# Refit only once a new candle, a zoom, a resize or escaping prices require it.
$frame=(Get-PlannerFunction 'void KeepScale').Replace('double &high,double &scale','ref double high,ref double scale').Replace('datetime bar','long bar')
$frameShim=@'
public static class ReplayDragFrame {
    static double previousHigh,previousScale;
    static int previousHeight,previousStep;
    static long holdUntil=0,previousBar;
    static bool keepFrame;
    static long GetTickCount64(){return 100;}
    public static void Exercise(){
        double high=300,scale=2;
        KeepScale(ref high, ref scale,295,105,400,12,42);
        keepFrame=true;
        high=275; scale=2.1;
        KeepScale(ref high, ref scale,270,105,400,12,42);
        if(high!=300 || scale!=2)throw new System.Exception("TP snapped to edge");
        high=275; scale=2.1;
        KeepScale(ref high, ref scale,270,105,400,12,43);
        if(high!=275 || scale!=2.1)throw new System.Exception("Stale drag scale after new candle");
        keepFrame=true;
        high=310; scale=1.8;
        KeepScale(ref high, ref scale,305,100,400,12,43);
        if(high!=310 || scale!=1.8)throw new System.Exception("Price clipped after drag");
        keepFrame=true;
        high=290; scale=2.0;
        KeepScale(ref high, ref scale,285,105,400,16,43);
        if(high!=290 || scale!=2)throw new System.Exception("Zoom ignored after drag");
    }
'@
Add-Type -TypeDefinition (@($frameShim,$frame,'}') -join [Environment]::NewLine)
[ReplayDragFrame]::Exercise()
'PASS: dragged edge stays put until a new bar, escaped price or zoom requires refit.'
