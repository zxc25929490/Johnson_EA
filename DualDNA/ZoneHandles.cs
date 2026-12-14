using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

// Input regions follow the foreground tester only. No keyboard or global mouse hooks.
public sealed partial class ZoneHandles : Form {
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left,Top,Right,Bottom; }
    delegate bool Child(IntPtr window, IntPtr param);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, Child cb, IntPtr param);
    [DllImport("user32.dll")] static extern int GetClassName(IntPtr h,StringBuilder name,int capacity);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h,out Rect rect);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h,ref Point point);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    protected override bool ShowWithoutActivation {get{return true;}}
    protected override void WndProc(ref Message m){
        if(m.Msg==0x21){m.Result=(IntPtr)3;return;} // MA_NOACTIVATE
        base.WndProc(ref m);
    }
    protected override CreateParams CreateParams {get{var p=base.CreateParams;p.ExStyle|=0x08000080;return p;}}
    readonly Timer timer=new Timer();
    readonly string dir;
    readonly List<Grip> grips=new List<Grip>();
    readonly Dictionary<string,Zone> pending=new Dictionary<string,Zone>();
    string symbol,session,version,lastLayout;
    Rectangle chartBounds;
    int viewWidth,viewHeight;
    Grip moving;
    Point start;
    IntPtr tester;
    sealed class Zone {
        public string id; public double x,y,r,b,left,right,high,low,seconds,price;
        public Zone Copy(){return (Zone)MemberwiseClone();}
    }
    sealed class Grip {public Zone z; public int x,y; public Rectangle box;}
    static readonly CultureInfo inv=CultureInfo.InvariantCulture;
    // P1 uses the same coordinates as the two panes on the EA canvas.
    // A press owns one direction and one price scale until mouse-up.
    sealed class Plan {
        public int side,left,right,entry,sl,tp;
        public bool active,hasTarget;
        public double perPixel;
        public static Plan Parse(string[] f) {
            if(f.Length!=12 || f[0]!="P1")return null;
            var p=new Plan {side=int.Parse(f[1],inv),active=f[2]=="1",left=int.Parse(f[3],inv),
                right=int.Parse(f[4],inv),entry=int.Parse(f[5],inv),sl=int.Parse(f[6],inv),
                tp=int.Parse(f[7],inv),perPixel=double.Parse(f[8],inv),hasTarget=double.Parse(f[11],inv)>0};
            return p.side>=0 && p.side<=1 && p.perPixel>0 && p.right>p.left?p:null;
        }
        public int Top {get{return Math.Min(entry,Math.Min(sl,tp));}}
        public int Bottom {get{return Math.Max(entry,Math.Max(sl,tp));}}
        public int Line(int part){return part==0?entry:part==1?sl:tp;}
    }
    readonly List<Plan> plans=new List<Plan>();
    Rectangle plot,caption,zoom;
    string epoch,gesture;
    Plan held;
    int field,lastDy;
    readonly Stopwatch throttle=new Stopwatch();
    Plan PickPlan(Point point,out int part) {
        part=-1;
        if(!plot.Contains(point))return null;
        int x=(int)Math.Round(point.X*(double)viewWidth/Width);
        int y=(int)Math.Round(point.Y*(double)viewHeight/Height);
        Plan best=null,body=null;
        int nearest=11;
        foreach(var p in plans) {
            if(x<p.left-10 || x>p.right+10)continue;
            for(int k=0;k<(p.hasTarget?3:2);k++) {
                int dist=Math.Abs(p.Line(k)-y);
                if(dist<=10 && (dist<nearest || (dist==nearest && p.active && best!=null && !best.active))) {
                    nearest=dist;best=p;part=k;
                }
            }
            if(x>=p.left && x<p.right && y>=p.Top && y<=p.Bottom && (body==null || p.active))body=p;
        }
        if(best!=null)return best;
        if(body!=null)part=3;
        return body;
    }
    Rectangle CanvasRect(int x,int y,int r,int b){
        return Rectangle.FromLTRB((int)Math.Round(x*(double)Width/viewWidth),(int)Math.Round(y*(double)Height/viewHeight),
            (int)Math.Round(r*(double)Width/viewWidth),(int)Math.Round(b*(double)Height/viewHeight));
    }
    void WritePlan(string part,double delta,bool release) {
        if(epoch==null || GetForegroundWindow()!=tester)return;
        string path=Path.Combine(dir,"TN-plan-"+symbol+".edit");
        string tmp=path+"."+gesture+".tmp";
        string line=String.Join("|","P1",session,version,epoch,gesture,held==null?"0":held.side.ToString(inv),part,
                              delta.ToString("F12",inv),release?"up":"move");
        // Do not remove a published edit. A fast release can replace the last move.
        try {
            File.WriteAllText(tmp,line,Encoding.ASCII);
            for(int attempt=0;;attempt++){
                try {
                    if(File.Exists(path))File.Replace(tmp,path,null);else File.Move(tmp,path);
                    break;
                }catch(IOException){if(!release || attempt>=4)throw;System.Threading.Thread.Sleep(5);}
            }
        }catch(IOException ex){if(release)MessageBox.Show(ex.Message,"P 更新失敗");}
        catch(UnauthorizedAccessException ex){if(release)MessageBox.Show(ex.Message,"P 更新失敗");}
        finally{try{if(File.Exists(tmp))File.Delete(tmp);}catch(IOException){}catch(UnauthorizedAccessException){}}
    }
    void SendPlan(Point point,bool release) {
        int dy=PointToScreen(point).Y-start.Y;
        if(!release && (dy==lastDy || throttle.ElapsedMilliseconds<32))return;
        lastDy=dy;throttle.Restart();
        WritePlan(field.ToString(inv),-dy*held.perPixel*viewHeight/Height,release);
    }
    protected override void OnMouseDoubleClick(MouseEventArgs e) {
        if(e.Button!=MouseButtons.Left || epoch==null || held!=null || moving!=null)return;
        if(!caption.Contains(e.Location) && !zoom.Contains(e.Location))return;
        gesture=Guid.NewGuid().ToString("N");
        WritePlan(caption.Contains(e.Location)?"toggle":"fit",0,true);
    }

    // Only inspect B/S while the local visual tester is in the foreground.
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
    static ZoneHandles rightPane;
    ulong lastSample;
    bool armed;
    void ReplayKeys() {
        if(peer)return;
        if(!Visible || tester==IntPtr.Zero || GetForegroundWindow()!=tester || moving!=null || held!=null){
            armed=false;return;
        }
        // Very short taps can start and end between two form timer ticks.
        // Discard any edges accumulated while the tester was not in focus.
        ulong now=GetTickCount64();
        short b=GetAsyncKeyState(66),s=GetAsyncKeyState(83);
        bool buy=(b & 0x8001)!=0,sell=(s & 0x8001)!=0;
        bool fire=armed && now-lastSample<=150 && buy!=sell;
        armed=b>=0 && s>=0;
        lastSample=now;
        if(!fire || ModifierKeys!=Keys.None || MouseButtons!=MouseButtons.None)return;
        Point pos=Cursor.Position;
        ZoneHandles pane=plot.Contains(PointToClient(pos))?this:rightPane;
        if(pane==null || !pane.Visible || pane.tester!=tester || pane.held!=null || pane.moving!=null ||
           pane.epoch==null || pane.lastLayout==null || !pane.InPlot(pos))return;
        pane.SendReplayKey(buy);
    }
    bool InPlot(Point pos){return plot.Contains(PointToClient(pos));}
    void SendReplayKey(bool buy) {
        string stop="0";
        foreach(string row in lastLayout.Split('\n')){
            string[] cols=row.Split('|');
            if(cols.Length==12 && cols[0]=="P1" && cols[1]==(buy?"0":"1"))stop=cols[10];
        }
        string line=String.Join("|","K1",session,version,epoch,buy?"B":"S",stop,GetTickCount64().ToString(inv));
        string dest=Path.Combine(dir,"TN-replay-"+symbol+".key");
        string tmp=dest+"."+Guid.NewGuid().ToString("N")+".tmp";
        try {
            File.WriteAllText(tmp,line,Encoding.ASCII);
            if(File.Exists(dest))File.Replace(tmp,dest,null);else File.Move(tmp,dest);
        }finally{if(File.Exists(tmp))File.Delete(tmp);}
    }

    readonly bool peer; public ZoneHandles(string directory, bool second) { peer=second; if(peer)rightPane=this;
        dir=directory; FormBorderStyle=FormBorderStyle.None;ShowInTaskbar=false;TopMost=true;
        StartPosition=FormStartPosition.Manual; AutoScaleMode=AutoScaleMode.None;
        BackColor=Color.Black;Opacity=0.008;DoubleBuffered=true;
        timer.Interval=35;timer.Tick+=delegate{try{RefreshChart();ReplayKeys();}catch(IOException){}catch(UnauthorizedAccessException){Hide();}catch(ArgumentException){Hide();}catch(FormatException){Hide();}catch(OverflowException){Hide();}catch(InvalidOperationException){Hide();}};
        timer.Start();
    }
    protected override void Dispose(bool disposing){if(disposing)timer.Dispose();base.Dispose(disposing);}
    static IntPtr ChartView(IntPtr parent){
        IntPtr best=IntPtr.Zero;long area=0;
        EnumChildWindows(parent,delegate(IntPtr h,IntPtr unused){
            var name=new StringBuilder(128);GetClassName(h,name,128);
            Rect r;if(IsWindowVisible(h)&&name.ToString().StartsWith("AfxFrameOrView")&&GetClientRect(h,out r)){
                long size=(long)r.Right*r.Bottom;if(size>area){area=size;best=h;}
            }return true;
        },IntPtr.Zero);return best;
    }
    void RefreshChart(){
        if(moving!=null || held!=null) {
            if(GetForegroundWindow()!=tester){Capture=false;Hide();}
            return;
        }
        IntPtr active=GetForegroundWindow();
        Process target=null;
        foreach(var p in Process.GetProcessesByName("metatester64")){
            if(p.MainWindowHandle==active && p.MainWindowTitle.Contains("MambaFx_SR_v9_EA on ")){target=p;break;}p.Dispose();
        }
        if(target==null){Hide();return;}
        using(target){
            string title=target.MainWindowTitle;
            string name=title.Substring(title.IndexOf("MambaFx_SR_v9_EA on " )+"MambaFx_SR_v9_EA on ".Length).Split(',')[0];
            if(name.IndexOfAny(Path.GetInvalidFileNameChars())>=0){Hide();return;}
            string path=Path.Combine(dir,"TN-zone-"+name+".layout");
            if(!File.Exists(path)||File.GetLastWriteTime(path)<target.StartTime){Hide();return;}
            string data=File.ReadAllText(path);
            string[] primary=data.Split('|');
            if(primary.Length<4 || !primary[0].EndsWith("-"+name,StringComparison.Ordinal)){Hide();return;}
            if(peer){
                string sessionPrefix=primary[0].Substring(0,primary[0].Length-name.Length);
                string second=null;
                foreach(string candidate in Directory.GetFiles(dir,"TN-zone-*.layout")){
                    if(candidate==path || File.GetLastWriteTime(candidate)<target.StartTime)continue;
                    string key=Path.GetFileNameWithoutExtension(candidate).Substring("TN-zone-".Length);
                    string body=File.ReadAllText(candidate);
                    if(key!=name && body.StartsWith(sessionPrefix+key+"|",StringComparison.Ordinal)){
                        second=key;data=body;break;
                    }
                }
                if(second==null){Hide();return;}
                name=second;
            }
            string[] lines=data.Split(new[]{"\r\n"},StringSplitOptions.None);
            if(lines.Length<2 || lines[lines.Length-1]!="END"){Hide();return;}
            string[] header=lines[0].Split('|');if(header.Length!=4){Hide();return;}
            IntPtr view=ChartView(active);Rect rc;Point origin=new Point();
            if(view==IntPtr.Zero||!GetClientRect(view,out rc)||!ClientToScreen(view,ref origin)){Hide();return;}
            int plotWidth=int.Parse(header[2]),plotHeight=int.Parse(header[3]);
            // MT5 reports the plot without the price/time axes; those are part of the child HWND.
            var bounds=new Rectangle(origin,new Size(Math.Min(rc.Right,plotWidth),Math.Min(rc.Bottom,plotHeight)));
            ApplyLayout(data,lines,header,name,active,bounds);
        }
    }
    void ApplyLayout(string data,string[] lines,string[] header,string name,IntPtr active,Rectangle bounds){
            if(data==lastLayout && bounds==chartBounds && pending.Count==0 && Visible)return;
            if(header[0]!=session||header[1]!=version||tester!=active)pending.Clear();
            session=header[0];version=header[1];symbol=name;tester=active;
            viewWidth=int.Parse(header[2]);viewHeight=int.Parse(header[3]);
            if(viewWidth<=0||viewHeight<=0){Hide();return;}
            chartBounds=bounds;Bounds=bounds;lastLayout=data;grips.Clear();
            plans.Clear();epoch=null;caption=zoom=Rectangle.Empty;
            int w=viewWidth/2,x=peer?w:0;
            plot=CanvasRect(x+5,52,x+w-60,viewHeight-51);
            for(int i=1;i<lines.Length-1;i++){
                string[] f=lines[i].Split('|');
                if(f.Length==4 && f[0]=="P0"){
                    epoch=f[1];
                    plot=CanvasRect(x+5,int.Parse(f[2],inv),x+w-60,int.Parse(f[3],inv)+1);
                    caption=CanvasRect(x+1,1,x+Math.Min(215,w-110),24);
                    zoom=CanvasRect(x+68,26,x+145,49);
                    continue;
                }
                if(f.Length==12 && f[0]=="P1"){
                    Plan plan=Plan.Parse(f);
                    if(plan!=null && epoch!=null)plans.Add(plan);
                    continue;
                }
                if(f.Length!=11)continue;
                double[] n=new double[10];
                for(int j=0;j<n.Length;j++) n[j]=Double.Parse(f[j+1],inv);
                Zone z=new Zone{id=f[0],x=n[0],y=n[1],r=n[2],b=n[3],left=n[4],right=n[5],high=n[6],low=n[7],seconds=n[8],price=n[9]};
                Zone local;
                if(pending.TryGetValue(z.id,out local)){
                    if(File.Exists(EditPath(z.id)))z=local;else pending.Remove(z.id);
                }
                AddGrips(z);
            }
            LayoutGrips();
    }
    string EditPath(string id){return Path.Combine(dir,"TN-zone-"+symbol+"-"+id+".edit");}
    void AddGrips(Zone z){
        int left=(int)Math.Round(z.x*Width/viewWidth),right=(int)Math.Round(z.r*Width/viewWidth);
        int top=(int)Math.Round(z.y*Height/viewHeight),bottom=(int)Math.Round(z.b*Height/viewHeight);
        Rectangle box=Rectangle.FromLTRB(left-5,top-5,right+6,bottom+6);
        box.Intersect(plot);
        if(box.Width>0 && box.Height>0)grips.Add(new Grip{z=z,box=box});
    }
    void LayoutGrips(){
        var region=new Region();region.MakeEmpty();
        foreach(var g in grips)region.Union(g.box);
        if(epoch!=null) {
            region.Union(caption);region.Union(zoom);
            foreach(var p in plans){
                var box=CanvasRect(p.left-10,p.Top-10,p.right+11,p.Bottom+11);
                box.Intersect(plot);
                if(box.Width>0 && box.Height>0)region.Union(box);
            }
        }
        var old=Region;Region=region;if(old!=null)old.Dispose();
        if(grips.Count>0 || epoch!=null){if(!Visible)Show();Invalidate();}else Hide();
    }
    protected override void OnPaint(PaintEventArgs e){
        base.OnPaint(e);
        if(moving==null)return;
        using(var pen=new Pen(Color.DarkGoldenrod,3)){
            foreach(var g in grips)if(g.z.id==moving.z.id){
                var r=g.box;r.Inflate(-4,-4);
                if(r.Width>0 && r.Height>0)e.Graphics.DrawRectangle(pen,r);
            }
        }
    }
    static int Edge(double at,double lo,double hi){
        // Even a very thin zone keeps a move band down its middle.
        double inside=Math.Min(4,Math.Max(0,(hi-lo)/5));
        if(at<lo+inside)return -1;
        if(at>hi-inside)return 1;
        return 0;
    }
    Grip Hit(Point p){
        Grip best=null;double smallest=Double.MaxValue;
        foreach(var g in grips)if(g.box.Contains(p)){
            double area=(g.z.r-g.z.x)*(g.z.b-g.z.y);
            if(area<=smallest){best=g;smallest=area;}
        }
        if(best==null)return null;
        var z=best.z;
        return new Grip{z=z,x=Edge(p.X*(double)viewWidth/Width,z.x,z.r),
            y=Edge(p.Y*(double)viewHeight/Height,z.y,z.b)};
    }
    protected override void OnMouseDown(MouseEventArgs e){
        if(e.Button!=MouseButtons.Left)return;
        if(held!=null || moving!=null)return;
        if((ModifierKeys & Keys.Shift)==0)held=PickPlan(e.Location,out field);
        if(held!=null){
            start=PointToScreen(e.Location);gesture=Guid.NewGuid().ToString("N");
            Capture=true;throttle.Restart();lastDy=0;
            WritePlan(field.ToString(inv),0,false);
            return;
        }
        moving=Hit(e.Location);if(moving==null)return;
        start=PointToScreen(e.Location);Capture=true;Opacity=0.22;
    }
    Zone Shift(Point screen){
        var z=moving.z.Copy();
        double dx=(screen.X-start.X)*(double)viewWidth/Width,dy=(screen.Y-start.Y)*(double)viewHeight/Height;
        bool move=moving.x==0 && moving.y==0;
        if(move||moving.x<0){z.x+=dx;z.left+=dx*z.seconds;}
        if(move||moving.x>0){z.r+=dx;z.right+=dx*z.seconds;}
        if(move||moving.y<0){z.y+=dy;z.high+=dy*z.price;}
        if(move||moving.y>0){z.b+=dy;z.low+=dy*z.price;}
        return z;
    }
    protected override void OnMouseMove(MouseEventArgs e){
        if(held!=null){SendPlan(e.Location,false);return;}
        if(moving!=null){
            Zone z=Shift(PointToScreen(e.Location));
            if(z.right<=z.left||z.high<=z.low)return;
            grips.RemoveAll(g=>g.z.id==z.id);AddGrips(z);LayoutGrips();
        }else{
            if(caption.Contains(e.Location)||zoom.Contains(e.Location)){Cursor=Cursors.Hand;return;}
            int part;
            if((ModifierKeys & Keys.Shift)==0 && PickPlan(e.Location,out part)!=null) {
                Cursor=part==3?Cursors.SizeAll:Cursors.SizeNS;return;
            }
            Grip h=Hit(e.Location);
            Cursor=h==null?Cursors.Default:h.x==0&&h.y==0?Cursors.SizeAll:h.x==0?Cursors.SizeNS:h.y==0?Cursors.SizeWE:h.x==h.y?Cursors.SizeNWSE:Cursors.SizeNESW;
        }
    }
    protected override void OnMouseCaptureChanged(EventArgs e){
        if(!Capture){moving=null;held=null;lastLayout=null;Opacity=0.008;}
    }
    protected override void OnMouseUp(MouseEventArgs e){
        if(e.Button!=MouseButtons.Left)return;
        if(held!=null){
            SendPlan(e.Location,true);held=null;Capture=false;lastLayout=null;return;
        }
        if(moving==null)return;
        Point end=PointToScreen(e.Location);Zone z=Shift(end);moving=null;Capture=false;lastLayout=null;Opacity=0.008;
        if(end==start)return;
        if(z.high<=z.low||z.right-z.left<1||z.low<=0)return;
        string path=EditPath(z.id),tmp=path+"."+Guid.NewGuid()+".tmp";
        try{
            File.WriteAllText(tmp,String.Join("|",session,version,Math.Round(z.left).ToString(inv),Math.Round(z.right).ToString(inv),z.high.ToString("R",inv),z.low.ToString("R",inv)),Encoding.ASCII);
            if(File.Exists(path))File.Replace(tmp,path,null);else File.Move(tmp,path);
            pending[z.id]=z;
        }catch(IOException ex){MessageBox.Show(ex.Message,"區域更新失敗");}
        finally{if(File.Exists(tmp))File.Delete(tmp);}
    }
}
