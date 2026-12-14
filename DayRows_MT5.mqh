void DayDraw()
  {
   bool nas = DayIsNas();
   string st = g_dayState;
   string v1 = st + (st == "LOW" ? " [SHADOW]" : "") + (g_dayPct == EMPTY_VALUE ? "" : " " + DoubleToString(g_dayPct, 0) + (g_dayFromTbl ? " T" : ""));
   color bg1 = st == "HIGH" ? C'255,152,0' : (st == "MID" ? C'93,123,154' : (st == "LOW" ? C'59,66,82' : C'58,58,58'));
   color fg1 = st == "HIGH" ? clrBlack : clrWhite;
   bool risk = st == "LOW";
   string v2 = risk ? "HIGH STOP-RISK" : ((st == "HIGH" || st == "MID") ? "NORMAL" : "N/A");
   string note = "Historical / Seen Data - Not Validated Forward Filter.";
   string tip = nas
                ? note + " NAS100 is a SHADOW / UNVALIDATED port of the US30 rule: the thresholds are the US30 frozen ones, there is no forward validation yet, and T = python research table; forward days use the research seeds plus this broker's M1 data."
                : note + " Observed stop rate of OBTR trades: Low Day ~57%, Mid ~40%, High ~36%. T = python research table.";
   bool fwd = SrvToET(TimeCurrent()) >= D'2026.10.08 00:00';
   string hv = (fwd ? "FORWARD" : "SEEN DATA") + " | " + (nas ? "NAS100 UNVALIDATED" : "US30");
   DayCell("dk0", 10, 50, 90, "OBTR", C'19,23,34', clrWhite, "");
   DayCell("dv0", 100, 50, 200, hv, C'19,23,34', fwd ? C'105,240,174' : C'255,213,79', "");
   DayCell("dk1", 10, 76, 90, "DAY", C'30,34,45', C'178,181,190', "");
   DayCell("dv1", 100, 76, 200, v1, bg1, fg1, tip);
   DayCell("dk2", 10, 102, 90, "DAY RISK", C'30,34,45', C'178,181,190', "");
   DayCell("dv2", 100, 102, 200, v2, risk ? C'198,40,40' : C'58,58,58', clrWhite, tip);
  }