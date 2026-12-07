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
