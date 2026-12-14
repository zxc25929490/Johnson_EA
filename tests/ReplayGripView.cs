// Interactive integration fixture. Build with DualDNA/ZoneHandles.cs, not
// included by DualDNA.ps1. Displays the tester's real hit regions and replies.
// Dragging here edits the two current backtest previews only.
using System;
using System.Drawing;
using System.IO;
using System.Windows.Forms;

public sealed partial class ZoneHandles {
    static void Attach(Form host,bool second) {
        string directory=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                                      @"MetaQuotes\Terminal\Common\Files");
        string name=second?"US100.cash":"US30.cash";
        var panel=new ZoneHandles(directory,second);
        panel.timer.Stop();
        panel.TopLevel=false;
        panel.TopMost=false;
        panel.Opacity=1;
        panel.BackColor=Color.FromArgb(18,24,33);
        host.Controls.Add(panel);
        var values=new Label { ForeColor=Color.White,BackColor=panel.BackColor,
            Font=new Font("Consolas",11),Bounds=new Rectangle(second?562:12,84,303,105) };
        host.Controls.Add(values);
        panel.Paint+=delegate(object sender,PaintEventArgs e) {
            Graphics g=e.Graphics;
            g.DrawString(name,host.Font,Brushes.WhiteSmoke,panel.caption);
            g.DrawString("Zoom",host.Font,Brushes.LightBlue,panel.zoom);
            foreach(var p in panel.plans) {
                int low=Math.Min(p.entry,p.sl),high=Math.Max(p.entry,p.sl);
                g.FillRectangle(Brushes.Maroon,panel.CanvasRect(p.left,low,p.right,high));
                low=Math.Min(p.entry,p.tp);high=Math.Max(p.entry,p.tp);
                g.FillRectangle(Brushes.DarkGreen,panel.CanvasRect(p.left,low,p.right,high));
                for(int n=0;n<(p.hasTarget?3:2);n++){
                    int y=p.Line(n);
                    Rectangle bar=panel.CanvasRect(p.left,y,p.right,y+3);
                    g.FillRectangle(n==0?Brushes.White:n==1?Brushes.Orange:Brushes.LightGreen,bar);
                }
            }
        };
        var poll=new Timer { Interval=120 };
        poll.Tick+=delegate {
            if(panel.moving!=null || panel.held!=null)return;
            try {
                string path=Path.Combine(directory,"TN-zone-"+name+".layout");
                string data=File.ReadAllText(path);
                if(data==panel.lastLayout)return;
                string[] lines=data.Split(new[]{"\r\n"},StringSplitOptions.None);
                if(lines.Length<3 || lines[lines.Length-1]!="END")return;
                string[] header=lines[0].Split('|');
                if(header.Length!=4 || !header[0].EndsWith("-"+name))return;
                panel.ApplyLayout(data,lines,header,name,host.Handle,host.ClientRectangle);
                string text=name+"   Entry     SL      TP\r\n";
                foreach(var line in lines){
                    string[] f=line.Split('|');
                    if(f.Length==12 && f[0]=="P1")text+=(f[2]=="1"?">":" ")+(f[1]=="0"?"BUY  ":"SELL ")+
                       f[9]+" "+f[10]+" "+f[11]+"\r\n";
                }
                values.Text=text;
            }catch(IOException){}
        };
        host.FormClosed+=delegate {poll.Dispose();};
        poll.Start();
    }

    [STAThread] static void Main(){
        Application.EnableVisualStyles();
        using(var host=new Form { Text="Johnson | MT5 replay P drag test | Edits current tester previews",
            ClientSize=new Size(1100,680),BackColor=Color.FromArgb(18,24,33),
            StartPosition=FormStartPosition.CenterScreen,FormBorderStyle=FormBorderStyle.FixedSingle,
            Font=new Font("Segoe UI",9),MaximizeBox=false }) {
            Attach(host,false);
            Attach(host,true);
            Application.Run(host);
        }
    }
}
