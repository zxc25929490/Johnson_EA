using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public class RelayWindow : Form {
    public static void Surface(Control control,Graphics g){
        Form form=control.FindForm();
        if(form==null){g.Clear(control.BackColor);return;}
        Point origin=control.PointToClient(form.PointToScreen(Point.Empty));
        Rectangle bounds=new Rectangle(origin,form.ClientSize);
        if(bounds.Width<1||bounds.Height<1)return;
        using(var b=new LinearGradientBrush(bounds,Color.FromArgb(43,51,65),Color.FromArgb(24,26,31),72f))
            g.FillRectangle(b,control.ClientRectangle);
    }
    protected override void OnPaintBackground(PaintEventArgs e){Surface(this,e.Graphics);}
}
public static class RelayFonts {
    public static Font Face(float size,bool strong){
        foreach(string name in new[]{"PingFang TC","SF Pro Text","Helvetica Neue","Segoe UI Variable Text","Segoe UI"}){
            using(var probe=new Font(name,size)){
                if(probe.Name.Equals(name,StringComparison.OrdinalIgnoreCase))
                    return new Font(name,size,strong?FontStyle.Bold:FontStyle.Regular);
            }
        }
        return new Font(SystemFonts.MessageBoxFont.FontFamily,size,strong?FontStyle.Bold:FontStyle.Regular);
    }
}public sealed class TransferView : Control {
    readonly Stopwatch clock=Stopwatch.StartNew();
    readonly Timer frames=new Timer();
    readonly PointF[] stars=new PointF[27];
    readonly PointF[] nodes=new PointF[27];
    readonly PointF[] ball=new PointF[162];
    readonly PointF[] beads=new PointF[48];
    readonly double[] spread=new double[48];
    readonly Color blue=Color.FromArgb(130,201,255), mint=Color.FromArgb(139,239,207);
    double sent=-100,received=-100;
    readonly Stopwatch tvMotion=new Stopwatch(),eaMotion=new Stopwatch();
    void SetLink(Stopwatch motion,bool connected){
        if(motion.IsRunning==connected)return;
        if(connected)motion.Start();
        else {motion.Stop();sent=-100;received=-100;}
        Invalidate();
    }
    public bool TvOnline {get{return tvMotion.IsRunning;}set{SetLink(tvMotion,value);}}
    public bool EaOnline {get{return eaMotion.IsRunning;}set{SetLink(eaMotion,value);}}
    public void SendBatch(){if(TvOnline&&EaOnline){sent=clock.Elapsed.TotalSeconds;received=-100;}}
    public void Confirm(){if(EaOnline)received=clock.Elapsed.TotalSeconds;}
    public TransferView(){
        DoubleBuffered=true;BackColor=Color.FromArgb(29,30,33);
        var rng=new Random(105);
        for(int i=0;i<stars.Length;i++){double a=rng.NextDouble()*6.283,r=Math.Sqrt(rng.NextDouble())*39;stars[i]=P(r*Math.Cos(a),r*Math.Sin(a));}
        for(int i=0;i<48;i++)spread[i]=(rng.NextDouble()-.5)*48;
        frames.Interval=33;frames.Tick+=delegate{if(Visible && (TvOnline || EaOnline))Invalidate();};frames.Start();
    }
    protected override void Dispose(bool disposing){if(disposing)frames.Dispose();base.Dispose(disposing);}
    static PointF P(double x,double y){return new PointF((float)x,(float)y);}
    static double Clamp(double x){return Math.Max(0,Math.Min(1,x));}
    static double Ease(double x){x=Clamp(x);return x*x*(3-2*x);}
    static double Mix(double a,double b,double u){return a+(b-a)*u;}
    static void Glow(Graphics g,float x,Color color,double pulse){
        using(var path=new GraphicsPath()){path.AddEllipse(x-74,2,148,148);using(var b=new PathGradientBrush(path)){
            b.CenterColor=Color.FromArgb((int)(83+12*pulse),color);b.SurroundColors=new[]{Color.Transparent};g.FillPath(b,path);}}
    }
    protected override void OnPaint(PaintEventArgs e){
        var g=e.Graphics;RelayWindow.Surface(this,g);g.SmoothingMode=SmoothingMode.AntiAlias;float scale=Math.Min(Width/740f,Height/182f);g.TranslateTransform((Width-740*scale)/2,(Height-182*scale)/2);g.ScaleTransform(scale,scale);
        double now=clock.Elapsed.TotalSeconds,t=now-sent,launch=Math.Sin(Math.PI*Clamp(t/.76)),rot=eaMotion.Elapsed.TotalSeconds*.24,tvTime=tvMotion.Elapsed.TotalSeconds;
        if(TvOnline)Glow(g,93,blue,Math.Sin(now));if(EaOnline)Glow(g,647,mint,Math.Cos(now));
        using(var web=new Pen(Color.FromArgb(176,blue)))using(var spine=new Pen(mint,1.7f))using(var violet=new Pen(Color.FromArgb(176,173,255),1.7f))
        using(var bead=new SolidBrush(blue))using(var dust=new SolidBrush(mint)){
            for(int i=0;i<nodes.Length;i++){var s=stars[i];nodes[i]=P(93+s.X*(1-.16*launch)+3*Math.Sin(tvTime*.8+i)+5*launch,78+s.Y*(1-.16*launch)+3*Math.Cos(tvTime*.7+i));
                var p=nodes[i];for(int j=0;j<i;j++){double x=p.X-nodes[j].X,y=p.Y-nodes[j].Y;if(x*x+y*y<490)g.DrawLine(web,p,nodes[j]);}
                g.FillEllipse(bead,p.X-1.6f,p.Y-1.6f,3.2f,3.2f);}
            for(int i=0;i<162;i++){double y=1-2*(i+.5)/162,r=Math.Sqrt(1-y*y),a=i*2.39996+rot,z=r*Math.Sin(a);
                ball[i]=P(647+42*r*Math.Cos(a),78+42*y);float size=(float)(2.1+z*.85);
                dust.Color=Color.FromArgb((int)(147+76*z),mint);g.FillEllipse(dust,ball[i].X-size/2,ball[i].Y-size/2,size,size);}
            for(int i=0;i<48;i++){int j=i/2,side=i%2;var home=nodes[(11*i+3)%27];var dst=ball[(37*i)%162];
                bool active=t<4;double u=active?Ease((t-j*.014-side*.018)/.85):0,k=active?Ease((t-2.35-(23-j)*.023)/1.07):0;
                double x=Mix(home.X+2*Math.Cos(i*2.4),Mix(141,574,Ease(t/2.85))-(23-j)*4.1,u);
                double y=Mix(home.Y+2*Math.Sin(i*2.4),78+12*Math.Sin(j*.43+t*4+side*Math.PI),u);
                var p=P(Mix(x,dst.X,k),Mix(y,dst.Y,k)+Math.Sin(Math.PI*k)*spread[i]);beads[i]=p;
                var pen=side==0?spine:violet;if(i>=2 && u>.35 && k<.9)g.DrawLine(pen,beads[i-2],p);
                if(side==1 && j%2==0 && u>.35 && k<.9)g.DrawLine(web,beads[i-1],p);
                float sz=(float)(2.3+3*Math.Sin(Math.PI*k));bead.Color=pen.Color;g.FillRectangle(bead,p.X-sz/2,p.Y-sz/2,sz,sz);}
            double age=now-received;if(age>=0 && age<1){float r=(float)(45+age*20);web.Color=Color.FromArgb((int)(190*(1-age)),mint);g.DrawEllipse(web,647-r,78-r,2*r,2*r);}
        }
        Endpoint(g,93,"TradingView",TvOnline?"圖表已連線":"未讀到圖表",TvOnline,blue);
        Endpoint(g,647,"MetaTrader 5",EaOnline?"EA 在線":"未收到心跳",EaOnline,mint);
    }
    static void Endpoint(Graphics g,int x,string name,string status,bool online,Color accent){
        using(var title=RelayFonts.Face(12f,true))
        using(var caption=RelayFonts.Face(9f,false))
        using(var text=new SolidBrush(Color.FromArgb(185,187,194)))
        using(var indicator=new SolidBrush(online?accent:Color.Gray))
        using(var center=new StringFormat{Alignment=StringAlignment.Center}){
            g.DrawString(name,title,Brushes.White,x,130,center);
            float width=g.MeasureString(status,caption).Width;
            g.FillEllipse(indicator,x-width/2-6,159,5,5);
            g.DrawString(status,caption,text,x+4,152,center);
        }
    }
}

public sealed class MacButton : Button {
    public bool Primary {get;set;}
    public MacButton(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);Cursor=Cursors.Hand;FlatStyle=FlatStyle.Flat;}
    protected override void OnPaint(PaintEventArgs e){
        var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
        bool hover=ClientRectangle.Contains(PointToClient(MousePosition));
        bool pressed=hover && Capture && MouseButtons==MouseButtons.Left;
        Color fill=Primary?Color.FromArgb(46,108,203):Color.FromArgb(58,59,64);
        if(Enabled && hover)fill=pressed?ControlPaint.Dark(fill,.1f):ControlPaint.Light(fill,.12f);
        if(!Enabled)fill=Color.FromArgb(47,48,52);
        int d=Math.Min(Height-2,14);
        using(var p=new GraphicsPath()){
            p.AddArc(1,1,d,d,180,90);p.AddArc(Width-d-2,1,d,d,270,90);
            p.AddArc(Width-d-2,Height-d-2,d,d,0,90);p.AddArc(1,Height-d-2,d,d,90,90);p.CloseFigure();
            RelayWindow.Surface(this,g);
            using(var b=new SolidBrush(fill))g.FillPath(b,p);
            using(var pen=new Pen(Focused&&ShowFocusCues?Color.LightSkyBlue:Color.FromArgb(96,98,104)))g.DrawPath(pen,p);
        }
        TextRenderer.DrawText(g,Text,Font,ClientRectangle,Enabled?Color.WhiteSmoke:Color.Gray,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPrefix);
    }
    protected override void OnMouseEnter(EventArgs e){base.OnMouseEnter(e);Invalidate();}
    protected override void OnMouseLeave(EventArgs e){base.OnMouseLeave(e);Invalidate();}
}
public static class WindowTheme {
    [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    [System.Runtime.InteropServices.DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd,int attr,ref int value,int size);
}