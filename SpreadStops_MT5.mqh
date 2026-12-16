// Planner lines are drawn on the Bid chart. A BUY's SL / TP trigger on Bid, a SELL's on Ask.
// With spread-aware stops the planned levels mean "the Bid chart must reach this line":
//  - BUY:  SL / TP are the chart levels themselves (FILL_DISTANCE measures from Bid, not from the Ask fill).
//  - SELL: SL / TP are the chart levels plus the current spread, so Ask triggers when Bid reaches the line.
// rr > 0 builds the TP from the chart distance; a custom TP uses the planned chart price.
// stopOffset is what the post-fill re-anchor adds to the planned distance (the spread at send).
bool SpreadOrderLevels(bool buy,bool follow,double bid,double ask,double planEntry,double planStop,
                       bool customTP,double planTP,double rr,double tick,int digits,
                       double &sl,double &tp,double &stopOffset)
  {
   sl=0; tp=0; stopOffset=0;
   if(!MathIsValidNumber(bid) || !MathIsValidNumber(ask) || !MathIsValidNumber(planEntry) || !MathIsValidNumber(planStop) ||
      bid<=0 || ask<bid || planEntry<=0 || planStop<=0 || tick<=0) return false;
   double distance=buy ? planEntry-planStop : planStop-planEntry;
   if(distance<=0) return false;
   double spread=ask-bid;
   double chartStop=follow ? (buy ? bid-distance : bid+distance) : planStop;
   double chartRisk=buy ? bid-chartStop : chartStop-bid;
   if(chartRisk<=0) return false; // price is already beyond the planned stop
   double chartTarget=0;
   if(customTP) chartTarget=planTP;
   else if(rr>0) chartTarget=bid+(buy ? 1 : -1)*chartRisk*rr;
   double add=buy ? 0 : spread;
   // Round the stop away from price so the chart room is never smaller than planned.
   double rawStop=(chartStop+add)/tick;
   sl=NormalizeDouble((buy ? MathFloor(rawStop+1e-8) : MathCeil(rawStop-1e-8))*tick,digits);
   if(chartTarget>0)
      tp=NormalizeDouble(MathRound((chartTarget+add)/tick)*tick,digits);
   if(sl<=0 || (buy ? sl>=bid : sl<=ask)) { sl=0; tp=0; return false; }
   if(tp>0 && (buy ? tp<=bid : tp>=ask)) tp=0;
   stopOffset=follow ? spread : 0;
   return true;
  }

// Planner preview uses the same distance the order will use, so the shown lots match the sent lots.
void SpreadPreviewLevels(bool buy,double entry,double stop,double spread,double &riskEntry,double &riskStop)
  {
   double s=MathIsValidNumber(spread) && spread>0 ? spread : 0;
   riskEntry=buy ? entry+s : entry;
   riskStop=buy ? stop : stop+s;
  }

// Backtest mode only. Distance = the P box (entry to stop) when P is open and drawn for this side,
// otherwise the fallback (InpManSL). The stop is then placed like live FILL_DISTANCE:
// BUY at Bid - D (= Ask fill - D - spread), SELL at Bid + D + spread; stopOffset carries the spread so
// the post-fill re-anchor keeps fill -/+ (D + spread). Distance 0 means no stop, as before.
bool BacktestStopLevels(bool buy,double bid,double ask,double planEntry,double planStop,double fallback,
                        double tick,int digits,double &distance,double &sl,double &stopOffset)
  {
   sl=0; stopOffset=0;
   bool hasPlan=MathIsValidNumber(planEntry) && MathIsValidNumber(planStop) && planEntry>0 && planStop>0 &&
                (buy ? planEntry>planStop : planStop>planEntry);
   distance=hasPlan ? MathAbs(planEntry-planStop) : (MathIsValidNumber(fallback) && fallback>0 ? fallback : 0);
   if(distance<=0) { distance=0; return true; }
   double tp=0;
   return SpreadOrderLevels(buy,true,bid,ask,bid,buy ? bid-distance : bid+distance,false,0,0,tick,digits,sl,tp,stopOffset);
  }
