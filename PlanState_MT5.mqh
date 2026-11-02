// Chart-local planner snapshot, consumed after a timeframe/parameter/recompile re-init.
#define PLAN_STATE_FIELDS 13
void PlanStatePack(double &values[])
  {
   for(int side=0;side<2;side++)
     {
      int base=side*5;
      values[base]=g_planEntries[side]; values[base+1]=g_planStops[side];
      values[base+2]=g_planTP[side]; values[base+3]=g_planTPCustom[side] ? 1 : 0;
      values[base+4]=g_planGroup[side] ? 1 : 0;
     }
   values[10]=g_planBuy ? 1 : 0; values[11]=g_planSelected; values[12]=g_planMode ? 1 : 0;
  }
bool PlanStateApply(double &values[],bool &wasOpen)
  {
   if(ArraySize(values)!=PLAN_STATE_FIELDS) return false;
   for(int i=0;i<PLAN_STATE_FIELDS;i++) if(!MathIsValidNumber(values[i])) return false;
   for(int side=0;side<2;side++)
     {
      int base=side*5;
      if(values[base]<=0 || values[base+1]<=0 || values[base+2]<0 ||
         (values[base+3]!=0 && values[base+3]!=1) || (values[base+4]!=0 && values[base+4]!=1) ||
         (values[base+3]==1 && values[base+2]<=0)) return false;
     }
   if((values[10]!=0 && values[10]!=1) || (values[11]!=0 && values[11]!=1) ||
      (values[12]!=0 && values[12]!=1)) return false;
   for(int side=0;side<2;side++)
     {
      int base=side*5;
      g_planEntries[side]=values[base]; g_planStops[side]=values[base+1]; g_planTP[side]=values[base+2];
      g_planTPCustom[side]=values[base+3]==1; g_planGroup[side]=values[base+4]==1;
      g_planTouched[side]=true; // Restored prices must not be replaced by new S/R defaults.
     }
   g_planSelected=(int)values[11];
   PlanSetActive(values[10]==1 ? 0 : 1);
   wasOpen=values[12]==1;
   return true;
  }
string PlanStatePrefix()
  {
   // Symbol/account hash keeps terminal-global names below the 63-character limit.
   string identity=_Symbol+"_"+(string)AccountInfoInteger(ACCOUNT_LOGIN);
   uint hash=2166136261;
   for(int i=0;i<StringLen(identity);i++) hash=(hash^(uint)StringGetCharacter(identity,i))*16777619;
   return "MV9P_"+(string)ChartID()+"_"+(string)hash+"_";
  }
void PlanStateSave(int reason)
  {
   string prefix=PlanStatePrefix();
   GlobalVariablesDeleteAll(prefix);
   if(reason!=REASON_CHARTCHANGE && reason!=REASON_PARAMETERS && reason!=REASON_RECOMPILE) return;
   if(g_planEntries[0]<=0 || g_planEntries[1]<=0) return;
   double values[PLAN_STATE_FIELDS]; PlanStatePack(values);
   for(int i=0;i<PLAN_STATE_FIELDS;i++)
     {
      string key=prefix+(string)i;
      if(!GlobalVariableTemp(key) || GlobalVariableSet(key,values[i])==0) return;
     }
   // Commit marker is written last. Incomplete snapshots are never restored.
   if(GlobalVariableTemp(prefix+"ready")) GlobalVariableSet(prefix+"ready",1);
  }
bool PlanStateRestore(bool &wasOpen)
  {
   string prefix=PlanStatePrefix();
   if(!GlobalVariableCheck(prefix+"ready") || GlobalVariableGet(prefix+"ready")!=1) return false;
   double values[PLAN_STATE_FIELDS];
   for(int i=0;i<PLAN_STATE_FIELDS;i++)
     {
      string key=prefix+(string)i;
      if(!GlobalVariableCheck(key)) { GlobalVariablesDeleteAll(prefix); return false; }
      values[i]=GlobalVariableGet(key);
     }
   bool restored=PlanStateApply(values,wasOpen);
   GlobalVariablesDeleteAll(prefix);
   if(restored) PrintFormat("[Mamba planner] restored BUY=%.8f/%.8f SELL=%.8f/%.8f open=%s",
                           g_planEntries[0],g_planStops[0],g_planEntries[1],g_planStops[1],wasOpen ? "yes" : "no");
   return restored;
  }
