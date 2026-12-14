$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$plan=[IO.File]::ReadAllText((Join-Path $root 'ReplayPlan_MT5.mqh'))
$view=[IO.File]::ReadAllText((Join-Path $root 'ReplayView_MT5.mqh'))
if(!$view.Contains('ax.step=ReplayBarStep(ax.r-ax.x,replayZoom);')){throw 'Pane must use the shared zoom step'}
$step=[regex]::Match($plan,'(?s)int ReplayBarStep\(.*?(?=\r?\nvoid ReplayZoom)').Value
$action=[regex]::Match($plan,'(?s)void Action\(int op\).*?(?=\r?\n   void Range)').Value
if(!$step -or !$action){throw 'Missing zoom or planner production logic'}
$step=$step.Replace('int ReplayBarStep','public static int ReplayBarStep').Replace('base','baseStep')
$move=[regex]::Match($plan,'(?s)bool Move\(const ReplayLevels.*?(?=\r?\n   void Action)').Value
$move=$move.Replace('bool Move(const ReplayLevels &origin','static bool Move(ReplayLevels origin')
$action=$action.Replace('void Action','public static void Action')
$shim=@'
using System;
public static class ReplayZoomProbe {
    public static bool shown=false,fit=false;
    public static int direction=0,field=1;
    static bool nas=false;
    static double tick=0.1,InpNudge=0;
    struct ReplayLevels { public double entry, sl, tp; public bool customTP; }
    static ReplayLevels[] levels=new ReplayLevels[2];
    static void Seed(int d) {
        if(levels[d].entry>0) return;
        levels[d].entry=1000;
        levels[d].sl=d==0?950:1050;
        levels[d].tp=d==0?1150:850;
    }
    static double Price(double p){return p;}
    static double Target(int d,double e,double s){return e+3*(e-s);}
    static bool MathIsValidNumber(double n){return !double.IsNaN(n) && !double.IsInfinity(n);}
    static double MathRound(double x){return Math.Round(x,MidpointRounding.AwayFromZero);}
    static double MathMax(double x,double y){return Math.Max(x,y);}
    static double MathMin(double x,double y){return Math.Min(x,y);}
    static double MathPow(double x,double y){return Math.Pow(x,y);}
    public static void CheckSteps(){
        for(int width=800;width<=7680;width++) {
            int span=width/2-66, prev=0;
            for(int z=-4;z<=4;z++){
                int step=ReplayBarStep(span,z);
                if(step<=prev || step<3 || span/step-8<4)
                    throw new Exception("Invalid candle spacing at width "+width+" zoom "+z);
                prev=step;
            }
        }
    }
'@
Add-Type -TypeDefinition ($shim+[Environment]::NewLine+$step+[Environment]::NewLine+$move+[Environment]::NewLine+$action+'}')
[ReplayZoomProbe]::CheckSteps()
[ReplayZoomProbe]::Action(0)
if(![ReplayZoomProbe]::shown -or ![ReplayZoomProbe]::fit){throw 'P should open with both plans in view'}
[ReplayZoomProbe]::Action(1)
foreach ($op in 2,3,4,5,6,7,2) {
    [ReplayZoomProbe]::Action($op)
    if(![ReplayZoomProbe]::shown -or [ReplayZoomProbe]::fit){throw "Price scale reset on action $op"}
}
[ReplayZoomProbe]::Action(1)
if(![ReplayZoomProbe]::fit){throw 'Fit did not restore the plan range'}
'PASS: distinct zoom steps for widths 800-7680 and persistent Price mode on planner edits.'
