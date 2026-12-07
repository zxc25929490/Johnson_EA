// Optional calibration of the EA's actual speed samples, separate from TradingNote.
input group "Speed Calibration 速度校準（僅即時行情）"
input bool InpSpeedCalibration=false; // 記錄每秒最高 Tick pts/s；預設關閉
input bool InpSpeedCalibrationTicks=false; // 同時保留逐筆報價與 Tick pts/s；預設關閉

int g_calFile=INVALID_HANDLE;
long g_calSecond=0;
int g_calUpdates=0;
double g_calMax=0;
bool g_calReady=false,g_calFailed=false;
int g_calTickFile=INVALID_HANDLE;
long g_calTickSecond=0,g_calTickSequence=0;
bool g_calTickFailed=false;

string SpeedCalFilename(string prefix,long second)
  {
   string symbol=_Symbol;
   StringReplace(symbol,"/","_"); StringReplace(symbol,"\\","_"); StringReplace(symbol,":","_");
   return prefix+symbol+"_"+(string)ChartID()+"_"+(string)second+"_"+(string)GetTickCount64()+".csv";
  }

void SpeedCalClose()
  {
   // The current second is incomplete. Only finished windows are written.
   if(g_calFile!=INVALID_HANDLE) FileClose(g_calFile);
   g_calFile=INVALID_HANDLE; g_calSecond=0; g_calUpdates=0; g_calMax=0;
   g_calReady=false; g_calFailed=false;
   if(g_calTickFile!=INVALID_HANDLE) FileClose(g_calTickFile);
   g_calTickFile=INVALID_HANDLE; g_calTickSecond=0; g_calTickSequence=0; g_calTickFailed=false;
  }

long SpeedCalUtcSecond()
  { return InpSpeedCalibration && !MQLInfoInteger(MQL_TESTER) ? (long)TimeGMT() : 0; }

void SpeedCalRecord(double speed,long second)
  {
   if(second<=0 || g_calFailed || !MathIsValidNumber(speed) || speed<0) return;
   if(g_calFile==INVALID_HANDLE)
     {
      string filename=SpeedCalFilename("SpeedCalibration_",second);
      g_calFile=FileOpen(filename,FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_SHARE_READ,'|');
      if(g_calFile==INVALID_HANDLE)
        { g_calFailed=true; Print("[Mamba calibration] cannot open file: ",GetLastError()); return; }
      FileWrite(g_calFile,"record","source","reference","symbol","mode","utc_second","point_size","updates","max_pts_s","server");
      Print("[Mamba calibration] recording MQL5\\Files\\",filename);
     }
   if(g_calSecond!=second)
     {
      if(g_calReady && g_calUpdates>0 && second>g_calSecond)
        {
         string reference=g_isNas ? "CAPITALCOM:NAS100" : "CAPITALCOM:US30";
         double point=InpSpeedPoint>0 ? InpSpeedPoint : 1.0;
         FileWrite(g_calFile,"SCAL","MT5",reference,_Symbol,"LIVE",g_calSecond,DoubleToString(point,8),g_calUpdates,DoubleToString(g_calMax,8),AccountInfoString(ACCOUNT_SERVER));
         FileFlush(g_calFile);
        }
      // Discard the initial partial second and recover safely after clock changes.
      g_calReady=g_calSecond>0 && second>g_calSecond;
      g_calSecond=second; g_calUpdates=0; g_calMax=0;
     }
   g_calMax=MathMax(g_calMax,speed); g_calUpdates++;
  }

void SpeedCalTick(const MqlTick &tick,double previousBid,long previousMsc,double speed,bool calculated,long second)
  {
   if(second<=0 || !InpSpeedCalibrationTicks || g_calTickFailed) return;
   if(g_calTickFile==INVALID_HANDLE)
     {
      string filename=SpeedCalFilename("SpeedCalibration_Ticks_",second);
      g_calTickFile=FileOpen(filename,FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_SHARE_READ,'|');
      if(g_calTickFile==INVALID_HANDLE)
        { g_calTickFailed=true; Print("[Mamba calibration] cannot open tick file: ",GetLastError()); return; }
      FileWrite(g_calTickFile,"record","source","reference","symbol","mode","utc_second","point_size","sequence","quote_msc",
                "bid","ask","last","previous_speed_bid","bid_delta","elapsed_ms","tick_pts_s","sample_state","server");
      Print("[Mamba calibration] recording MQL5\\Files\\",filename);
     }
   if(g_calTickSecond>0 && second!=g_calTickSecond) FileFlush(g_calTickFile);
   g_calTickSecond=second;
   string reference=g_isNas ? "CAPITALCOM:NAS100" : "CAPITALCOM:US30";
   double point=InpSpeedPoint>0 ? InpSpeedPoint : 1.0;
   FileWrite(g_calTickFile,"SCALTICK","MT5",reference,_Symbol,"LIVE",second,DoubleToString(point,8),++g_calTickSequence,tick.time_msc,
             DoubleToString(tick.bid,8),DoubleToString(tick.ask,8),DoubleToString(tick.last,8),
             previousMsc>0 ? DoubleToString(previousBid,8) : "",
             previousMsc>0 ? DoubleToString(tick.bid-previousBid,8) : "",
             previousMsc>0 ? (string)(tick.time_msc-previousMsc) : "",
             calculated ? DoubleToString(speed,8) : "",
             calculated ? "speed" : (previousMsc>0 ? "same_ms" : "first"),AccountInfoString(ACCOUNT_SERVER));
  }
