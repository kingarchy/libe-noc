using System;
using System.IO;
using System.Linq;
using System.Globalization;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Net.Security;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Windows.Forms.DataVisualization.Charting;

public sealed class LibeNoc : Form {
  static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
  static readonly Color Bg = Color.FromArgb(15,21,31), Card = Color.FromArgb(24,34,48), Ink = Color.FromArgb(225,234,244), Muted = Color.FromArgb(140,160,182), Good = Color.FromArgb(52,211,153), Warn = Color.FromArgb(251,191,36), Bad = Color.FromArgb(248,113,113);
  static readonly string[] Names = {"Шлюз", "Upstream", "Cloudflare TLS", "Google TLS", "Yandex TLS"};
  static readonly Color[] Colors = {Color.FromArgb(96,165,250), Color.FromArgb(167,139,250), Good, Warn, Color.FromArgb(244,114,182)};
  sealed class Sample { public DateTime At; public double?[] Ms=new double?[5]; public bool HasYandex=true,HasUpstream=true; public double? Rx,Tx; public long BytesRx,BytesTx; public bool Counters; public string Adapter="Ethernet"; }
  sealed class Detector {
    int[] fail=new int[6], good=new int[6]; bool[] down=new bool[6]; DateTime?[] since=new DateTime?[6];
    static readonly string[] What={"Шлюз (ICMP)","Верхний шлюз (ICMP)","Cloudflare (TLS)","Google (TLS)","Яндекс (TLS)","Интернет (все TLS-пробы)"};
    public string[] Update(bool[] ok, DateTime at) {
      var msgs=new List<string>();
      for(int i=0;i<6;i++) {
        if(ok[i]) { fail[i]=0;good[i]=Math.Min(2,good[i]+1);if(down[i]&&good[i]>=2){down[i]=false;string elapsed=since[i].HasValue?" • наблюдалось "+Duration(at-since[i].Value):"";msgs.Add("Восстановлено: "+What[i]+elapsed);since[i]=null;} }
        else {good[i]=0;fail[i]=Math.Min(3,fail[i]+1);if(!down[i]&&fail[i]>=3){down[i]=true;since[i]=at.AddSeconds(-20);msgs.Add("Нет ответа: "+What[i]);}}
      }
      return msgs.ToArray();
    }
    public static string Duration(TimeSpan t){if(t.TotalSeconds<0)t=TimeSpan.Zero;return t.TotalHours>=1?((int)t.TotalHours)+"ч "+t.Minutes+"м":((int)t.TotalMinutes)+"м "+t.Seconds+"с";}
    public void Gap(){for(int i=0;i<6;i++){fail[i]=0;good[i]=0;if(down[i])since[i]=null;}}
    public bool IsDown(int i){return down[i];}
  }
  sealed class MetricSummary {
    public int Count, Ok;public double? Avg,P95,Max,Jitter;public double? Loss {get{return Count>0?(double?)((Count-Ok)*100.0/Count):null;}}
  }
  static MetricSummary Summarize(IEnumerable<Sample> window,int i){
    var stat=new MetricSummary();var vals=new List<double>();var steps=new List<double>();Sample prior=null;
    foreach(var s in window){
      if((i==4&&!s.HasYandex)||(i==1&&!s.HasUpstream)){prior=null;continue;}
      stat.Count++;if(s.Ms[i].HasValue){vals.Add(s.Ms[i].Value);stat.Ok++;
        if(prior!=null&&prior.Ms[i].HasValue&&(s.At-prior.At).TotalSeconds<=35&&(s.At-prior.At).TotalSeconds>=0)steps.Add(Math.Abs(s.Ms[i].Value-prior.Ms[i].Value));}
      prior=s;
    }
    if(vals.Count>0){vals.Sort();stat.Avg=vals.Average();stat.P95=vals[(int)Math.Ceiling(vals.Count*0.95)-1];stat.Max=vals[vals.Count-1];}
    if(steps.Count>0)stat.Jitter=steps.Average();return stat;
  }
  static double? PingMs(string host) { try { using(var p=new Ping()){var r=p.Send(host,900);return r.Status==IPStatus.Success?(double?)r.RoundtripTime:null;} }catch{return null;} }
  static double? TlsMs(string addr,string host,string local) {
    try {
      if(String.IsNullOrEmpty(local))return null;
      var sw=Stopwatch.StartNew();
      using(var c=new TcpClient(new IPEndPoint(IPAddress.Parse(local),0))) {
        var con=c.BeginConnect(addr,443,null,null);
        using(var wh=con.AsyncWaitHandle){if(!wh.WaitOne(1500))return null;c.EndConnect(con);}
        using(var s=new SslStream(c.GetStream(),false)){var a=s.AuthenticateAsClientAsync(host, null, System.Security.Authentication.SslProtocols.Tls12, false);if(!a.Wait(2400)||!s.IsAuthenticated)return null;return sw.Elapsed.TotalMilliseconds;}
      }
    } catch {return null;}
  }
  static Sample ReadSample() {
    var s=new Sample();s.At=DateTime.Now;
    var route=config.Select();string ip=route.Local;s.HasUpstream=!String.IsNullOrEmpty(route.Upstream);s.Adapter=route.Name;
    try{if(route.Nic!=null){var st=route.Nic.GetIPv4Statistics();s.BytesRx=st.BytesReceived;s.BytesTx=st.BytesSent;s.Counters=route.Nic.OperationalStatus==OperationalStatus.Up;}}catch{}
    var t1=Task.Run(()=>String.IsNullOrEmpty(route.Gateway)?(double?)null:PingMs(route.Gateway));var t2=Task.Run(()=>s.HasUpstream?PingMs(route.Upstream):(double?)null);
    var t3=Task.Run(()=>TlsMs("1.1.1.1","cloudflare-dns.com",ip));var t4=Task.Run(()=>TlsMs("8.8.8.8","dns.google",ip));
    var t5=Task.Run(()=>TlsMs("ya.ru","ya.ru",ip)); Task.WaitAll(t1,t2,t3,t4,t5);s.Ms[0]=t1.Result;s.Ms[1]=t2.Result;s.Ms[2]=t3.Result;s.Ms[3]=t4.Result;s.Ms[4]=t5.Result;
    return s;
  }
  readonly string dir; readonly EmbeddedDashboard embedded;readonly FastSampler fast; static volatile NocConfig config=NocConfig.Load(); readonly Detector detector=new Detector();readonly List<Sample> samples=new List<Sample>();
  readonly Label[] labels=new Label[7],subLabels=new Label[7];readonly TextBox events=new TextBox();readonly ComboBox period=new ComboBox(); readonly Label footer=new Label(), badge=new Label(); readonly DataGridView summary=new DataGridView(); readonly ToolTip tips=new ToolTip(); string lastReport=""; bool writeError=false;
  readonly Chart latency,traffic,loss; readonly NotifyIcon tray;readonly System.Windows.Forms.Timer timer; Task<Sample> pending; Sample prev; bool closing,alert=true; DateTime lastEvent=DateTime.MinValue,lastTick=DateTime.MinValue;
  static string F(double? x){return x.HasValue?x.Value.ToString("0.0",Inv):"";}
  static double? Parse(string s){double v;return double.TryParse(s,NumberStyles.Float,Inv,out v)?(double?)v:null;}
  static string Csv(Sample s){return s.At.ToString("o",Inv)+","+String.Join(",",s.Ms.Select(v=>F(v)))+","+F(s.Rx)+","+F(s.Tx)+","+(s.HasUpstream?"1":"0");}
  static Sample FromCsv(string x){var a=x.Split(',');DateTime t;if((a.Length!=7&&a.Length!=8&&a.Length!=9)||!DateTime.TryParse(a[0],Inv,DateTimeStyles.RoundtripKind,out t))return null;var s=new Sample();s.At=t;s.HasYandex=a.Length>=8;s.HasUpstream=a.Length!=9||a[8]=="1";for(int i=0;i<(s.HasYandex?5:4);i++)s.Ms[i]=Parse(a[i+1]);int rx=a.Length==7?5:6;s.Rx=Parse(a[rx]);s.Tx=Parse(a[rx+1]);return s;}
  string Daily(DateTime t){return Path.Combine(dir,"samples-v3-"+t.ToString("yyyy-MM-dd")+".csv");}
  void LoadHistory(){try{foreach(var d in new[]{DateTime.Now.AddDays(-1),DateTime.Now}){foreach(string p in new[]{Path.Combine(dir,"samples-"+d.ToString("yyyy-MM-dd")+".csv"),Path.Combine(dir,"samples-v2-"+d.ToString("yyyy-MM-dd")+".csv"),Daily(d)}){if(!File.Exists(p))continue;foreach(var x in File.ReadLines(p)){var s=FromCsv(x);if(s!=null&&s.At>=DateTime.Now.AddHours(-24)&&s.At<=DateTime.Now.AddMinutes(1))samples.Add(s);}}}samples.Sort((a,b)=>a.At.CompareTo(b.At));}catch{} try{string p=Path.Combine(dir,"events.log");if(File.Exists(p))events.Lines=File.ReadLines(p).Reverse().Take(100).Reverse().ToArray();}catch{}}
  static Label TextLabel(string s, float size, Color col, bool bold=false){return new Label{Text=s,AutoSize=true,ForeColor=col,Font=new Font("Segoe UI",size,bold?FontStyle.Bold:FontStyle.Regular),BackColor=Color.Transparent};}
  static Button ActionButton(string caption){return new Button{Text=caption,AutoSize=true,FlatStyle=FlatStyle.Flat,BackColor=Card,ForeColor=Ink,Margin=new Padding(5,9,0,0),Padding=new Padding(5,2,5,2),Cursor=Cursors.Hand};}
  static Chart MakeChart(string title,string unit,string[] names,Color[] cols) {
    var c=new Chart{Dock=DockStyle.Fill,BackColor=Card,Palette=ChartColorPalette.None,AntiAliasing=AntiAliasingStyles.All,TextAntiAliasingQuality=TextAntiAliasingQuality.High,Margin=new Padding(6)};
    var a=new ChartArea("main");a.BackColor=Card;a.AxisX.LabelStyle.ForeColor=Muted;a.AxisY.LabelStyle.ForeColor=Muted;a.AxisX.LabelStyle.Format="HH:mm";a.AxisX.MajorGrid.LineColor=Color.FromArgb(38,51,67);a.AxisY.MajorGrid.LineColor=Color.FromArgb(38,51,67);a.AxisX.LineColor=Muted;a.AxisY.LineColor=Muted;a.AxisY.Title=unit;a.AxisY.TitleForeColor=Muted;a.AxisY.Minimum=0;a.AxisX.IntervalAutoMode=IntervalAutoMode.VariableCount;c.ChartAreas.Add(a);
    c.Titles.Add(new Title(title,Docking.Top,new Font("Segoe UI",11,FontStyle.Bold),Ink));
    var l=new Legend{Docking=Docking.Bottom,BackColor=Card,ForeColor=Muted,Font=new Font("Segoe UI",9)};c.Legends.Add(l);
    for(int i=0;i<names.Length;i++){var s=new Series(names[i]){ChartType=SeriesChartType.FastLine,Color=cols[i],BorderWidth=2,XValueType=ChartValueType.DateTime,IsXValueIndexed=false,ToolTip="#SERIESNAME  #VALX{HH:mm:ss}: #VALY{0.0} "+unit};c.Series.Add(s);}
    return c;
  }
  Panel Metric(string heading,int i){var p=new Panel{Dock=DockStyle.Fill,BackColor=Card,Margin=new Padding(6),Padding=new Padding(12)};var h=TextLabel(heading,9,Muted);h.Location=new Point(12,10);p.Controls.Add(h);var v=TextLabel("—",17,Ink,true);v.Location=new Point(12,29);labels[i]=v;p.Controls.Add(v);var sub=TextLabel("Сбор данных…",9,Muted);sub.Location=new Point(12,60);subLabels[i]=sub;p.Controls.Add(sub);return p;}
  LibeNoc(string path){
    dir=path;Directory.CreateDirectory(dir);AutoScaleDimensions=new SizeF(96F,96F);AutoScaleMode=AutoScaleMode.Dpi;Text="LIBE NOC / 0.9.0 | Network Observatory";BackColor=Bg;ForeColor=Ink;Font=new Font("Segoe UI",10);MinimumSize=new Size(850,600);Size=new Size(1440,970);StartPosition=FormStartPosition.CenterScreen;WindowState=FormWindowState.Maximized;
    var grid=new TableLayoutPanel{Dock=DockStyle.Fill,Padding=new Padding(12),ColumnCount=1,RowCount=6,BackColor=Bg};grid.RowStyles.Add(new RowStyle(SizeType.Absolute,62));grid.RowStyles.Add(new RowStyle(SizeType.Absolute,101));grid.RowStyles.Add(new RowStyle(SizeType.Percent,35));grid.RowStyles.Add(new RowStyle(SizeType.Percent,33));grid.RowStyles.Add(new RowStyle(SizeType.Percent,32));grid.RowStyles.Add(new RowStyle(SizeType.Absolute,27));Controls.Add(grid);
    var top=new FlowLayoutPanel{Dock=DockStyle.Fill,WrapContents=false,Padding=new Padding(4,8,4,0)};var title=TextLabel("LIBE / NOC",23,Ink,true);top.Controls.Add(title);
    badge.Text="ПРОВЕРКА…";badge.AutoSize=false;badge.Size=new Size(155,35);badge.ForeColor=Muted;badge.Font=new Font("Segoe UI",10,FontStyle.Bold);badge.Margin=new Padding(13,10,5,0);top.Controls.Add(badge);
    period.DropDownStyle=ComboBoxStyle.DropDownList;period.Items.AddRange(new object[]{"15 минут","1 час","6 часов","24 часа"});period.SelectedIndex=0;period.Width=104;period.BackColor=Card;period.ForeColor=Ink;period.Margin=new Padding(4,13,8,0);top.Controls.Add(period);period.SelectedIndexChanged+=(a,b)=>Draw();
    var check=new CheckBox{Text="Оповещения",Checked=true,AutoSize=true,ForeColor=Ink,Margin=new Padding(6,14,8,0)};check.CheckedChanged+=(a,b)=>alert=check.Checked;top.Controls.Add(check);
    var test=ActionButton("Тест сигнала");test.Click+=(a,b)=>Notify("Тест LIBE NOC: уведомления работают");top.Controls.Add(test);
    var openLogs=ActionButton("Журналы");openLogs.Click+=(a,b)=>{try{Process.Start("explorer.exe","\""+dir+"\"");}catch(Exception ex){MessageBox.Show(ex.Message);}};top.Controls.Add(openLogs);
    var report=ActionButton("Копировать отчёт");report.Click+=(a,b)=>{if(!String.IsNullOrEmpty(lastReport)){Clipboard.SetText(lastReport); report.Text="Скопировано";}};top.Controls.Add(report);
    var networkButton=ActionButton("Сеть");networkButton.Click+=(a,b)=>EditTargets();top.Controls.Add(networkButton);
    var hide=ActionButton("В трей");hide.Click+=(a,b)=>Hide();top.Controls.Add(hide);grid.Controls.Add(top,0,0);
    var stats=new TableLayoutPanel{ColumnCount=7,RowCount=1,Dock=DockStyle.Fill};for(int i=0;i<7;i++)stats.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100f/7f));
    string[] titles={"Шлюз  /  ICMP","UPSTREAM / ICMP","Cloudflare  /  TLS","Google  /  TLS","Yandex  /  TLS","PC RX  /  Mbps","PC TX  /  Mbps"};for(int i=0;i<7;i++)stats.Controls.Add(Metric(titles[i],i),i,0);grid.Controls.Add(stats,0,1);
    latency=MakeChart("ЗАДЕРЖКА  •  ICMP локальных узлов и TLS внешних узлов","мс",Names,Colors);grid.Controls.Add(latency,0,2);
    var pair=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=2,RowCount=1};pair.RowStyles.Add(new RowStyle(SizeType.Percent,100));pair.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,55));pair.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,45));
    traffic=MakeChart("ТРАФИК  •  сетевой интерфейс ПК","Мбит/с",new[]{"RX","TX"},new[]{Good,Color.FromArgb(96,165,250)}); loss=MakeChart("ПОТЕРИ / НЕУДАЧНЫЕ ПРОБЫ  •  5 минут","%",Names,Colors);loss.ChartAreas[0].AxisY.Maximum=100;pair.Controls.Add(traffic,0,0);pair.Controls.Add(loss,1,0);grid.Controls.Add(pair,0,3);
    var bottom=new Panel{Dock=DockStyle.Fill,BackColor=Card,Margin=new Padding(6),Padding=new Padding(10)};var head=TextLabel("ЖУРНАЛ  •  3 сбоя / 2 успеха",10,Ink,true);head.Dock=DockStyle.Top;events.Multiline=true;events.ReadOnly=true;events.ScrollBars=ScrollBars.Vertical;events.BackColor=Card;events.ForeColor=Muted;events.BorderStyle=BorderStyle.None;events.Dock=DockStyle.Fill;events.Font=new Font("Consolas",10);bottom.Controls.Add(events);bottom.Controls.Add(head);
    var detail=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=2,RowCount=1};detail.RowStyles.Add(new RowStyle(SizeType.Percent,100));detail.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,62));detail.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,38));
    var tablePanel=new Panel{Dock=DockStyle.Fill,BackColor=Card,Padding=new Padding(10),Margin=new Padding(6)};
    var statHead=TextLabel("СТАТИСТИКА  •  выбранный период",10,Ink,true);statHead.Dock=DockStyle.Top;
    summary.Dock=DockStyle.Fill;summary.BackgroundColor=Card;summary.BorderStyle=BorderStyle.None;summary.GridColor=Color.FromArgb(38,51,67);summary.ReadOnly=true;summary.RowHeadersVisible=false;summary.AllowUserToAddRows=false;summary.AllowUserToDeleteRows=false;summary.AllowUserToResizeRows=false;summary.SelectionMode=DataGridViewSelectionMode.FullRowSelect;summary.AutoSizeColumnsMode=DataGridViewAutoSizeColumnsMode.Fill;summary.EnableHeadersVisualStyles=false;summary.ColumnHeadersDefaultCellStyle.BackColor=Bg;summary.ColumnHeadersDefaultCellStyle.ForeColor=Muted;summary.ColumnHeadersHeight=29;summary.DefaultCellStyle.BackColor=Card;summary.DefaultCellStyle.ForeColor=Ink;summary.DefaultCellStyle.SelectionBackColor=Color.FromArgb(38,51,67);summary.DefaultCellStyle.SelectionForeColor=Ink;summary.DefaultCellStyle.Font=new Font("Segoe UI",9);summary.RowTemplate.Height=26;
    string[] cols={"Узел","Успехи","Доступность","Сред. мс","P95 мс","Макс. мс","Джиттер, мс"};for(int i=0;i<cols.Length;i++){var col=new DataGridViewTextBoxColumn{HeaderText=cols[i],Name="col"+i,SortMode=DataGridViewColumnSortMode.NotSortable,FillWeight=i==0?150:100};summary.Columns.Add(col);}for(int i=0;i<5;i++)summary.Rows.Add(Names[i],"—","—","—","—","—","—");
    tips.SetToolTip(statHead,"P95: 95% успешных проб быстрее или равны значению. Джиттер RTT: средняя абсолютная разница соседних успешных проб без разрыва. TLS включает TCP и рукопожатие, это не ICMP-пинг.");
    tablePanel.Controls.Add(summary);tablePanel.Controls.Add(statHead);detail.Controls.Add(tablePanel,0,0);detail.Controls.Add(bottom,1,0);grid.Controls.Add(detail,0,4);
    footer.Text="Сбор каждые 10 с • TLS: TCP + шифрованное рукопожатие; маршрут может идти через VPN • Данные только локально";footer.ForeColor=Muted;footer.Dock=DockStyle.Fill;grid.Controls.Add(footer,0,5);
    tray=new NotifyIcon{Icon=SystemIcons.Information,Visible=true,Text="LIBE NOC"};var menu=new ContextMenuStrip();menu.Items.Add("Открыть",null,(a,b)=>RestoreWindow());menu.Items.Add("Завершить мониторинг",null,(a,b)=>{closing=true;Close();});tray.ContextMenuStrip=menu;tray.DoubleClick+=(a,b)=>RestoreWindow();
    Resize+=(a,b)=>{if(WindowState==FormWindowState.Minimized)Hide();};FormClosing+=(a,b)=>{if(!closing&&b.CloseReason==CloseReason.UserClosing){var yes=MessageBox.Show("Остановить мониторинг? Нет — оставить в трее.","LIBE NOC",MessageBoxButtons.YesNoCancel);if(yes!=DialogResult.Yes){b.Cancel=true;if(yes==DialogResult.No)Hide();return;}}timer.Stop();if(fast!=null)fast.Dispose();if(embedded!=null)embedded.Dispose();tray.Visible=false;tray.Dispose();};
    LoadHistory();Draw();timer=new System.Windows.Forms.Timer{Interval=500};timer.Tick+=(a,b)=>Tick();timer.Start();Tick();fast=new FastSampler(dir,()=>config);embedded=new EmbeddedDashboard(this,grid,new NocData(dir,()=>config),dir,()=>EditTargets(),()=>Hide(),()=>Notify("Тест LIBE NOC: уведомления работают"),fast);Shown+=(a,b)=>embedded.Show();
  }
  void EditTargets(){var edited=NocConfig.Edit(this,config);if(edited!=null){config=edited;detector.Gap();prev=null;Log("Изменены цели мониторинга (не сетевые настройки Windows).");}}
  void RestoreWindow(){Show();WindowState=FormWindowState.Normal;Activate();}
  void Notify(string msg){try{tray.BalloonTipTitle="LIBE NOC";tray.BalloonTipText=msg;tray.BalloonTipIcon=ToolTipIcon.Info;tray.ShowBalloonTip(5000);}catch{}}
  void Log(string msg){string line=DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss")+"  "+msg;events.AppendText(line+Environment.NewLine);if(events.Lines.Length>200)events.Lines=events.Lines.Skip(events.Lines.Length-150).ToArray();events.SelectionStart=events.TextLength;events.ScrollToCaret();try{File.AppendAllText(Path.Combine(dir,"events.log"),line+Environment.NewLine);}catch{}}
  void Tick(){if(pending!=null){if(!pending.IsCompleted)return;try{AcceptSample(pending.Result);}catch(Exception ex){Log("Ошибка сбора: "+ex.GetBaseException().Message);}pending=null;}
    if(lastTick==DateTime.MinValue||(DateTime.Now-lastTick).TotalSeconds>=10){lastTick=DateTime.Now;pending=Task.Run(()=>ReadSample());}}
  void AcceptSample(Sample s){
    if(prev!=null){double dt=(s.At-prev.At).TotalSeconds;if(dt>0&&dt<35&&s.Counters&&prev.Counters&&s.Adapter==prev.Adapter){if(s.BytesRx>=prev.BytesRx)s.Rx=(s.BytesRx-prev.BytesRx)*8.0/dt/1e6;if(s.BytesTx>=prev.BytesTx)s.Tx=(s.BytesTx-prev.BytesTx)*8.0/dt/1e6;}if(dt>35){detector.Gap();Log("Пауза мониторинга: "+Math.Round(dt)+" с (сон/выключение/задержка).");}}
    prev=s;samples.Add(s);samples.RemoveAll(x=>x.At<DateTime.Now.AddHours(-24));
    try{string f=Daily(s.At);if(!File.Exists(f))File.WriteAllText(f,"time,er605_ms,upstream_ms,cloudflare_tls_ms,google_tls_ms,yandex_tls_ms,pc_rx_mbps,pc_tx_mbps,upstream_enabled"+Environment.NewLine);File.AppendAllText(f,Csv(s)+Environment.NewLine);}catch(Exception ex){writeError=true;footer.Text="Запись CSV: "+ex.Message;}
    bool any=s.Ms[2].HasValue||s.Ms[3].HasValue||s.Ms[4].HasValue;
    var ok=s.Ms.Select(v=>v.HasValue).Concat(new[]{any}).ToArray();if(!s.HasUpstream)ok[1]=true;
    var changes=detector.Update(ok,s.At);foreach(var msg in changes)Log(msg);
    if(alert&&changes.Length>0){var major=changes.FirstOrDefault(x=>x.Contains("Интернет (все TLS-пробы)"))??changes.FirstOrDefault(x=>x.Contains("Шлюз (ICMP)"));Notify(major??String.Join("\n",changes.Take(3)));}
    int found=ok.Take(5).Count(v=>v)-(s.HasUpstream?0:1);int expected=s.HasUpstream?5:4;
    badge.Text=found==expected?"● СЕТЬ OK":!ok[5]||!ok[0]?"● НЕТ ОТВЕТА":"● ЧАСТИЧНЫЙ СБОЙ";badge.ForeColor=found==expected?Good:!ok[5]||!ok[0]?Bad:Warn;
    if(!writeError)footer.Text="Последняя проба: "+s.At.ToString("HH:mm:ss")+"  •  "+found+"/"+expected+" узлов  •  интервал 10 с  •  TLS (не ICMP), маршрут может идти через VPN";
    Draw();
  }
  static void Point(Series s,DateTime t,double? v){if(v.HasValue)s.Points.AddXY(t.ToOADate(),v.Value);else{var p=new DataPoint(t.ToOADate(),0){IsEmpty=true};s.Points.Add(p);}}
  static string StatText(double? v){return v.HasValue?v.Value.ToString("0.0",Inv):"—";}
  void Draw(){
    if(samples.Count==0)return;var latest=samples[samples.Count-1];var vals=latest.Ms.Concat(new[]{latest.Rx,latest.Tx}).ToArray();
    for(int i=0;i<7;i++){labels[i].Text=vals[i].HasValue?(i<5?(i<2&&vals[i].Value==0?"<1 ms":vals[i].Value.ToString("0.0",Inv)+" ms"):vals[i].Value.ToString("0.0",Inv)):((i==4&&!latest.HasYandex)||(i==1&&!latest.HasUpstream)?"—":i<5?"нет ответа":"—");labels[i].ForeColor=vals[i].HasValue?(i<5?Colors[i]:Ink):(i<5?Bad:Muted);}
    int minutes=new[]{15,60,360,1440}[Math.Max(0,period.SelectedIndex)];DateTime end=DateTime.Now,start=end.AddMinutes(-minutes);var win=samples.Where(x=>x.At>=start&&x.At<=end).OrderBy(x=>x.At).ToList();var report=new List<string>{"LIBE NOC 0.9.0 | "+end.ToString("yyyy-MM-dd HH:mm:ss"),"Период: "+minutes+" мин, фактические пробы: "+win.Count,"ICMP локальная сеть, TLS = TCP + рукопожатие (не ping)."};
    for(int i=0;i<5;i++){var st=Summarize(win,i);string availability=st.Count==0?"—":(100.0*st.Ok/st.Count).ToString("0.0",Inv)+"%";summary.Rows[i].SetValues(Names[i],st.Ok+"/"+st.Count,availability,StatText(st.Avg),StatText(st.P95),StatText(st.Max),StatText(st.Jitter));summary.Rows[i].Cells[2].Style.ForeColor=st.Count==0?Muted:st.Loss.Value>0?Warn:Good;subLabels[i].Text=st.Count==0?"Нет истории":"Доступность "+availability;report.Add(Names[i]+": "+availability+" ("+st.Ok+"/"+st.Count+") • avg "+StatText(st.Avg)+" / p95 "+StatText(st.P95)+" / max "+StatText(st.Max)+" ms");}
    var rx=win.Where(x=>x.Rx.HasValue).Select(x=>x.Rx.Value).ToList();var tx=win.Where(x=>x.Tx.HasValue).Select(x=>x.Tx.Value).ToList();subLabels[5].Text=rx.Count>0?"Пик "+rx.Max().ToString("0.0",Inv):"Сбор данных…";subLabels[6].Text=tx.Count>0?"Пик "+tx.Max().ToString("0.0",Inv):"Сбор данных…";report.Add("Трафик ПК: RX peak "+(rx.Count>0?rx.Max().ToString("0.0",Inv):"—")+" Mbps, TX peak "+(tx.Count>0?tx.Max().ToString("0.0",Inv):"—")+" Mbps");lastReport=String.Join(Environment.NewLine,report);
    foreach(var c in new[]{latency,traffic,loss}){foreach(var ser in c.Series)ser.Points.Clear();c.ChartAreas[0].AxisX.Minimum=start.ToOADate();c.ChartAreas[0].AxisX.Maximum=end.ToOADate();c.ChartAreas[0].AxisX.LabelStyle.Format=minutes>60?"HH:mm":"HH:mm";}
    DateTime last=DateTime.MinValue;var q=new Queue<Sample>();int[] misses=new int[5], totals=new int[5];
    foreach(var s in samples.OrderBy(x=>x.At)){q.Enqueue(s);for(int i=0;i<5;i++){if((i==4&&!s.HasYandex)||(i==1&&!s.HasUpstream))continue;totals[i]++;if(!s.Ms[i].HasValue)misses[i]++;}while(q.Count>0&&(s.At-q.Peek().At).TotalSeconds>300){var old=q.Dequeue();for(int i=0;i<5;i++){if((i==4&&!old.HasYandex)||(i==1&&!old.HasUpstream))continue;totals[i]--;if(!old.Ms[i].HasValue)misses[i]--;}}
      if(s.At<start)continue;if(last!=DateTime.MinValue&&(s.At-last).TotalSeconds>35){var gap=last.AddSeconds(1);foreach(var c in new[]{latency,traffic,loss})foreach(var ser in c.Series)Point(ser,gap,null);}
      for(int i=0;i<5;i++){Point(latency.Series[i],s.At,s.Ms[i]);Point(loss.Series[i],s.At,totals[i]>0&&(i!=4||s.HasYandex)&&(i!=1||s.HasUpstream)?(double?)(100.0*misses[i]/totals[i]):null);}Point(traffic.Series[0],s.At,s.Rx);Point(traffic.Series[1],s.At,s.Tx);last=s.At;}
  }
  public static void SelfTest(bool offline){var d=new Detector();var t=DateTime.Now;bool[] fail={false,true,true,true,true,true},ok={true,true,true,true,true,true};if(d.Update(fail,t).Length!=0||d.Update(fail,t.AddSeconds(10)).Length!=0||d.Update(fail,t.AddSeconds(20)).Length!=1||d.Update(fail,t.AddSeconds(30)).Length!=0||d.Update(ok,t.AddSeconds(40)).Length!=0||d.Update(ok,t.AddSeconds(50)).Length!=1)throw new Exception("Detector self-test failed");
    var a=new Sample{At=t,HasYandex=false};var b=new Sample{At=t.AddSeconds(10)};var c1=new Sample{At=t.AddSeconds(20)};var c2=new Sample{At=t.AddSeconds(30)};a.Ms[0]=1;b.Ms[0]=3;c1.Ms[0]=null;c2.Ms[0]=9;b.Ms[4]=20;c1.Ms[4]=40;c2.Ms[4]=null;var list=new[]{a,b,c1,c2};var m=Summarize(list,0);var y=Summarize(list,4);if(m.Ok!=3||m.Count!=4||m.P95!=9||m.Jitter!=2||y.Count!=3||y.Ok!=2||Math.Abs(y.Avg.Value-30)>0.01)throw new Exception("Metrics self-test failed");Console.WriteLine("Metrics, alert debounce & recovery PASS");
    var s=offline?new Sample{At=t,HasYandex=true}:ReadSample();Console.WriteLine("Probe "+Csv(s));var old=FromCsv("2026-12-18T16:00:00+03:00,1,0,20,30,10,5");var fresh=FromCsv(Csv(s));if(old==null||old.HasYandex||old.Rx!=10||fresh==null||!fresh.HasYandex||Math.Abs(fresh.Ms[4].GetValueOrDefault()-s.Ms[4].GetValueOrDefault())>0.051)throw new Exception("CSV self-test failed");if(!offline&&!s.Ms[4].HasValue)throw new Exception("Yandex TLS probe failed");Console.WriteLine("Ethernet counters available: "+s.Counters+"; Alert/Recovery test PASS");using(var c=MakeChart("test","ms",Names,Colors)){Point(c.Series[0],DateTime.Now,1);Point(c.Series[0],DateTime.Now.AddSeconds(10),null);Console.WriteLine("Charts PASS");}}
    [STAThread] public static void Main(string[] args){if(args.Length==2&&args[0]=="--archive-test"){SessionArchive.SelfTest(args[1]);return;}if(args.Contains("--test")) {IntelligenceTests.Run(!args.Contains("--offline"));SelfTest(args.Contains("--offline"));FastSampler.SelfTest();GameFlowSampler.SelfTest();GameRouteProbe.SelfTest();GameTelemetry.SelfTest();DynamicRouteState.SelfTest();SessionGraph.SelfTest();SessionArchive.SelfTest(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"data"));var route=config.Select();Console.WriteLine("Route: "+route.Name+" gateway="+route.Gateway+" upstream="+route.Upstream);return;}Run(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"data"));}
  public static void Run(string path){bool created;using(var mutex=new Mutex(true,"Local\\LibeNocHomeMonitor",out created)){if(!created){MessageBox.Show("LIBE NOC уже работает в трее.");return;}Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);Application.Run(new LibeNoc(path));mutex.ReleaseMutex();}}
}
