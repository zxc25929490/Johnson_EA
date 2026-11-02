// Scale the ordinary HIGH order size, never rounding a reduced order upward.
double DayOrderPercent()
  {
   if(InpBacktestMode) return 100.0;
   if(g_dayState=="LOW") return InpLowLotsPct;
   if(g_dayState=="MID") return InpMidLotsPct;
   return 100.0; // HIGH and the existing PENDING/N/A behavior.
  }
bool DayScaleLots(double baseLots,bool whole,double &lots,string &why)
  {
   double pct=DayOrderPercent();
   if(pct==100.0) { lots=baseLots; return true; }
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   double unit=whole ? IntegerLotUnit(step) : step;
   double minVol=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   if(!MathIsValidNumber(baseLots) || baseLots<=0 || unit<=0 || minVol<=0)
     { lots=0; why="無法計算日狀態手數"; return false; }
   lots=NormalizeDouble(MathFloor(baseLots*(pct/100.0)/unit+1e-9)*unit,8);
   if(lots<minVol || lots<=0)
     { lots=0; why="日狀態比例後不足最小手數"; return false; }
   return true;
  }

int g_lowConfirmDay=0,g_lowConfirmSide=-1;
ulong g_lowConfirmAt=0;
void DayConfirmReset()
  { g_lowConfirmDay=0; g_lowConfirmSide=-1; g_lowConfirmAt=0; }
// A second discrete press confirms one LOW order, then the confirmation is consumed.
bool DayConfirmPress(bool buy,int day,ulong now)
  {
   if(InpBacktestMode || g_dayState!="LOW") { DayConfirmReset(); return true; }
   int side=buy ? 0 : 1;
   if(g_lowConfirmSide==side && g_lowConfirmDay==day && now-g_lowConfirmAt<=10000)
     { DayConfirmReset(); return true; }
   g_lowConfirmSide=side; g_lowConfirmDay=day; g_lowConfirmAt=now;
   return false;
  }
