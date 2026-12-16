# Exercise the production TN7 quote, risk, partial-close and serialization code.
# No terminal, account access, market orders or data files are needed.
param([string]$FixturePath)
$ErrorActionPreference='Stop'
$journal=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\TradeJournal_MT5.mqh'))
if(!$journal.Contains('tjEnabled=InpJournalExport && MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_OPTIMIZATION);') -or
   !$journal.Contains('input TJMode InpJournalMode=TJ_BACKTEST;') -or
   !$journal.Contains('tjMode=InpJournalMode==TJ_REPLAY?"replay":"backtest";') -or
   !$journal.Contains('string folder="TradingNote\\Trades\\"+tjMode;') -or
   $journal -match 'InpJournalLive|ACCOUNT_LOGIN|ACCOUNT_TRADE_MODE|DEAL_MAGIC|OrderSend|PositionModify|PositionClose') {
   throw 'TN7 must remain tester-only with manual classification and isolated directories'
}
function Get-JournalSection([string]$first,[string]$until) {
    $a=$journal.IndexOf($first)
    $b=$journal.IndexOf($until,$a+1)
    if($a -lt 0 -or $b -le $a){throw "Missing journal section $first"}
    return $journal.Substring($a,$b-$a)
}
$types=Get-JournalSection 'struct TJFill' 'TJTrade tjTrades'
$types=$types.Replace('struct ','class ').Replace('TJWindow second,five,thirty;','TJWindow second=new TJWindow(),five=new TJWindow(),thirty=new TJWindow();')
$types=[regex]::Replace($types,'(?m)^   ([A-Za-z]+ )','   public $1')
$body=(Get-JournalSection 'string TJ_Header(' 'string TJ_Time(') +
      (Get-JournalSection 'string TJ_Num(' 'void TJ_Through(') +
      (Get-JournalSection 'string TJ_Row(' 'void TJ_Flush(') +
      (Get-JournalSection 'void TJ_Accrue(' 'void TJ_Start(') +
      (Get-JournalSection 'void TJ_Process(' 'void TJ_ReadDeal(')
$body=[regex]::Replace($body,'(?m)^(string|void|bool|double) TJ_', 'static $1 TJ_')
$body=[regex]::Replace($body,'"\s*\r?\n\s*"','" + "')
$body=[regex]::Replace($body,'\(string\)([\w.]+)','$1.ToString()')
$body=$body.Replace('MqlTick &quotes[]','MqlTick[] quotes').Replace(' &t,',' t,').Replace(' &d',' d').Replace(' &w',' w')
$body=$body.Replace('ArrayResize(tjTrades,','Array.Resize(ref tjTrades,').Replace('TJFill closing=d','TJFill closing=d.Clone()').Replace('TJFill next=d','TJFill next=d.Clone()')
$types=$types.Replace('public ulong ticket','public TJFill Clone(){return (TJFill)MemberwiseClone();} public ulong ticket')
$shim=@'
using System;
using System.Collections.Generic;
using System.Globalization;
public static class TradeJournalProbe {
    const double EMPTY_VALUE=double.MaxValue;
    const int DEAL_ENTRY_IN=0, DEAL_ENTRY_OUT=1, DEAL_ENTRY_INOUT=2, ACCOUNT_CURRENCY=7;
    const string _Symbol="US30.cash", InpReplayPeer="US100.cash", tjRun="tn7-fixture", tjMode="replay";
    static bool replayActive=true;
    static TJTrade[] tjTrades=new TJTrade[0];
    static string tjPending="";
    class MqlTick {
        public long time_msc; public double bid,ask;
        public MqlTick(long time,double b,double a){time_msc=time;bid=b;ask=a;}
    }
    static string DoubleToString(double x,int digits){return x.ToString("F"+digits,CultureInfo.InvariantCulture);}
    static string TJ_Time(long msc){return new DateTime(2026,12,10,16,30,0).AddMilliseconds(msc-100000).ToString("yyyy.MM.dd HH:mm:ss.fff",CultureInfo.InvariantCulture);}
    static double MathAbs(double x){return Math.Abs(x);}
    static bool MathIsValidNumber(double x){return !double.IsNaN(x) && !double.IsInfinity(x);}
    static int ArraySize(TJTrade[] a){return a.Length;}
    static string AccountInfoString(int property){return "USD";}
    static double TN_MoneyForDistance(string symbol,double lots,double distance){return lots*distance;}
    static void TJ_Flush(){}
    static void TJ_Through(TJTrade t,long until){TJ_Quotes(t,post,post.Length,until);}
    static MqlTick[] pre={
        new MqlTick(70010,94,95),new MqlTick(95200,99,100),new MqlTick(99300,100,101),
        new MqlTick(99800,98,99),new MqlTick(100000,99,100),new MqlTick(100001,240,242)
    };
    static MqlTick[] post={
        new MqlTick(99999,220,221),new MqlTick(100400,95,96),new MqlTick(101200,115,116),
        new MqlTick(102000,110,111),new MqlTick(104000,105,106),new MqlTick(104001,22,23)
    };
    static void TJ_Start(TJFill d){
        TJTrade t=new TJTrade{first=d,unit=1,pathThrough=d.msc,exits="",day="HIGH",profile=d.symbol==_Symbol?"US30":"NAS100",dayPct=93,local="LOW",localPct=9};
        TJ_Add(t,d);
        TJ_PreEntry(t,pre,pre.Length);
        Array.Resize(ref tjTrades,tjTrades.Length+1);
        tjTrades[tjTrades.Length-1]=t;
    }
'@
$checks=@'
    static Dictionary<string,string> Parse(string row){
        string[] header=TJ_Header().Split('\t'), values=row.TrimEnd('\r','\n').Split('\t');
        if(header.Length!=values.Length || header.Length!=60) throw new Exception("TN7 column mismatch "+header.Length+"/"+values.Length);
        var result=new Dictionary<string,string>();
        for(int i=0;i<header.Length;i++) result.Add(header[i],values[i]);
        return result;
    }
    static void Check(Dictionary<string,string> row,string key,double expected){
        double value=double.Parse(row[key],CultureInfo.InvariantCulture);
        if(Math.Abs(value-expected)>1e-7) throw new Exception(key+" expected "+expected+", got "+value);
    }
    public static string Exercise(){
        var buy=new TJFill{ticket=101,position=111,msc=100000,symbol=_Symbol,reason="EXPERT",side=1,kind=DEAL_ENTRY_IN,price=100,lots=2,sl=90,tp=130,commission=-1};
        var peer=buy.Clone();
        peer.symbol=InpReplayPeer; peer.position=222; peer.ticket=201; peer.reason="CLIENT"; peer.side=-1;
        peer.sl=110; peer.tp=80; peer.price=99;
        var unrelated=buy.Clone(); unrelated.symbol="EURUSD"; unrelated.position=333;
        TJ_Process(unrelated); TJ_Process(buy); TJ_Process(peer); TJ_Process(peer);
        if(tjTrades.Length!=2) throw new Exception("Tester symbol filtering failed");
        var trim=buy.Clone();
        trim.ticket=102; trim.msc=102000; trim.kind=DEAL_ENTRY_OUT; trim.side=-1;
        trim.lots=.5; trim.price=110; trim.profit=5; trim.commission=-.25; trim.reason="CLIENT";
        TJ_Process(trim); TJ_Process(trim);
        if(tjPending!="" || tjTrades[0].volume!=1.5) throw new Exception("Partial fill was duplicated or prematurely exported");
        var close=trim.Clone();
        close.ticket=103; close.msc=104000; close.lots=1.5; close.price=105; close.profit=7.5;
        close.commission=-.75; close.swap=-.3; close.fee=-.2; close.sl=105; close.reason="SL";
        TJ_Process(close); TJ_Process(close);
        var row=Parse(tjPending);
        Check(row,"entry_speed_pts_s",5); Check(row,"entry_tick_direction",1); Check(row,"entry_spread_points",1);
        Check(row,"pre_1s_ticks",3); Check(row,"pre_1s_peak_pts_s",5); Check(row,"pre_1s_path_points",3); Check(row,"pre_1s_move_points",-1);
        Check(row,"pre_5s_ticks",4); Check(row,"pre_5s_path_points",4); Check(row,"pre_5s_move_points",0);
        Check(row,"pre_30s_ticks",5); Check(row,"pre_30s_path_points",9); Check(row,"pre_30s_move_points",5);
        Check(row,"mfe_points",15); Check(row,"mae_points",5); Check(row,"mfe_r",1.5); Check(row,"mae_r",.5);
        Check(row,"mae_seconds",.4); Check(row,"mfe_seconds",1.2); Check(row,"holding_seconds",4);
        Check(row,"initial_risk_money",20); Check(row,"planned_rr",3); Check(row,"exit_price",106.25);
        Check(row,"take_profit",130); Check(row,"tp_points",30); Check(row,"stop_loss",90); Check(row,"final_stop_loss",105);
        Check(row,"net_profit",10); Check(row,"net_r",.5);
        if(row["exit_reason"]!="SL" || row["capture_quality"]!="TICKS" || row["exits"].Split(';').Length!=2) throw new Exception("Missing exit details: "+row["exit_reason"]+" "+row["capture_quality"]+" "+row["exits"]);
        string result=TJ_Header()+"\r\n"+tjPending; tjPending="";
        var cover=peer.Clone();
        cover.ticket=202; cover.kind=DEAL_ENTRY_OUT; cover.side=1; cover.price=106; cover.msc=104000;
        cover.profit=-14; cover.reason="EXPERT";
        TJ_Process(cover);
        row=Parse(tjPending);
        Check(row,"mae_points",17); Check(row,"mfe_points",3);
        if(row["symbol"]!=InpReplayPeer || row["direction"]!="SELL") throw new Exception("Wrong peer");
        result+=tjPending; tjPending="";
        pre=new MqlTick[0]; post=new MqlTick[0]; buy.sl=buy.tp=0;
        TJ_Process(buy); close.lots=2; TJ_Process(close);
        row=Parse(tjPending);
        if(row["capture_quality"]!="PARTIAL" || row["net_r"]!="" || row["pre_1s_ticks"]!="" || row["entry_speed_pts_s"]!="" || row["mae_r"]!="") throw new Exception("Missing data fabricated");
        return result;
    }
}
'@
Add-Type -TypeDefinition ($shim+[Environment]::NewLine+$types+[Environment]::NewLine+$body+[Environment]::NewLine+$checks) -Language CSharp
$content=[TradeJournalProbe]::Exercise()
if($FixturePath){[IO.File]::WriteAllText($FixturePath,$content,[System.Text.UTF8Encoding]::new($false))}
# Context files carry the run id and a filename-safe symbol; the app maps them back by symbol key.
$fileSymbol=[regex]::Match($journal,'(?s)string TJFileSymbol\(string symbol\).*?\n  \}').Value
if(!$fileSymbol -or !$journal.Contains('"TradingNote\\Trades\\context\\TN-"+kind+"-"+tjRun+"-"+TJFileSymbol(symbol)+".tsv"') -or
   !$journal.Contains('if(!tjEnabled) return "";')){throw 'Missing TN7 context path'}
Add-Type -Language CSharp -TypeDefinition (@'
public static class ContextProbe {
 static int StringLen(string s){return s.Length;}
 static ushort StringGetCharacter(string s,int i){return s[i];}
 static string ShortToString(ushort c){return ((char)c).ToString();}
'@+$fileSymbol.Replace('string TJFileSymbol','public static string TJFileSymbol')+'}')
foreach($case in @(@('US30.cash','US30_cash'),@('a/b:c','a_b_c'),@('NAS100','NAS100'),@('X-1_y','X-1_y'))){
 if([ContextProbe]::TJFileSymbol($case[0]) -ne $case[1]){throw "TJFileSymbol $($case[0])"}
}
'PASS: TN7 per-symbol quote windows, partial exits, broker charges, MAE/MFE, TSV rows and context paths.'
