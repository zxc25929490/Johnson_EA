// Shared instantaneous tick direction and threshold rules.
#ifndef MAMBA_TICK_SPEED_STYLE
#define MAMBA_TICK_SPEED_STYLE
#define MAMBA_SPEED_EVENT 723
#define MAMBA_SPEED_TAG "MambaTickSpeed"
int SpeedTickDirection(double current,double previous,int lastDirection)
  {
   return current>previous ? 1 : (current<previous ? -1 : lastDirection);
  }
color SpeedDirectionColor(int direction)
  {
   return direction>0 ? C'0,230,150' : (direction<0 ? C'255,90,90' : clrWhite);
  }
int SpeedHighlightDirection(double speed,double threshold,int direction)
  {
   return speed>threshold ? direction : 0;
  }
#endif
