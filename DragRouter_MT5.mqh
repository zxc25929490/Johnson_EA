// One physical mouse-button state and one owner for both preview and live dragging.
int g_dragOwner=0; // 0 none, 1 preview, 2 live position
bool g_dragButtonHeld=false;
int g_dragLastX=0,g_dragLastY=0;

int DragRoute(bool down,int candidate,bool previewRunning,bool liveRunning)
  {
   if((g_dragOwner==1 && !previewRunning) || (g_dragOwner==2 && !liveRunning)) g_dragOwner=0;
   // Entering another hit area while already held is never a new press.
   if(down && !g_dragButtonHeld) g_dragOwner=candidate;
   int recipient=g_dragOwner;
   g_dragButtonHeld=down;
   if(!down) g_dragOwner=0;
   return recipient;
  }

bool DragMouseEvent(int id,long lparam,double dparam,string flags)
  {
   bool click=id==CHARTEVENT_CLICK || id==CHARTEVENT_OBJECT_CLICK;
   if(id!=CHARTEVENT_MOUSE_MOVE && !(click && g_dragOwner!=0)) return false;
   bool down=!click && (StringToInteger(flags)&1)!=0;
   if(click) flags="0";
   bool pressed=down && !g_dragButtonHeld;
   int x=(int)lparam,y=(int)dparam;
   if(down) { g_dragLastX=x; g_dragLastY=y; }
   else if(!click && g_dragOwner!=0)
     { x=g_dragLastX; y=g_dragLastY; } // delayed button-up must not use a later hover position
   int side=-1,part=-1;
   bool previewHit=PlanAvailable() && g_planMode && PlanMouseHit(x,y,side,part);
   ulong ticket=0;
   bool sl=true;
   double level=0;
   bool liveHit=!previewHit && InpDragLines && LiveDragHit(x,y,ticket,sl,level);
   int candidate=previewHit ? 1 : (liveHit ? 2 : 0);
   int recipient=DragRoute(down,candidate,g_planDragging,g_liveDragging);
   if(recipient==1) PlanMouseMove(x,y,flags,pressed);
   else if(recipient==2) LiveDragEvent(CHARTEVENT_MOUSE_MOVE,x,y,flags,pressed);
   // Both observers always see every physical button transition, even when not the owner.
   g_planLeftDown=down;
   g_liveLeftDown=down;
   PlanMouseScroll(g_planDragging || g_liveDragging || previewHit || liveHit);
   return true;
  }
