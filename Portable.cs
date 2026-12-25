using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Net.NetworkInformation;
using System.Collections.Generic;
using System.Drawing;
using System.Text;
using System.Threading.Tasks;
using System.Globalization;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

internal sealed class NocConfig {
  public string Adapter="",Gateway="",Upstream="";
  public static string FilePath {get{return Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"settings.ini");}}
  public static NocConfig Load(){var c=new NocConfig();try{foreach(var line in File.ReadAllLines(FilePath)){int x=line.IndexOf('=');if(x<1)continue;string key=line.Substring(0,x).Trim(),val=line.Substring(x+1).Trim();if(key=="adapter")c.Adapter=val=="auto"?"":val;if(key=="gateway")c.Gateway=val=="auto"?"":val;if(key=="upstream")c.Upstream=val;}}catch{}return c;}
  public void Save(){File.WriteAllLines(FilePath,new[]{"adapter="+(Adapter==""?"auto":Adapter),"gateway="+(Gateway==""?"auto":Gateway),"upstream="+Upstream},new UTF8Encoding(false));}
  static bool Ip(string s){IPAddress a;return IPAddress.TryParse(s,out a)&&a.AddressFamily==AddressFamily.InterNetwork;}
  public sealed class Route {public string Name,Local,Gateway,Upstream; public NetworkInterface Nic;}
  static string FirstAddress(NetworkInterface n){try{return n.GetIPProperties().UnicastAddresses.Where(u=>u.Address.AddressFamily==AddressFamily.InterNetwork&&!IPAddress.IsLoopback(u.Address)&&!u.Address.ToString().StartsWith("169.254.")).Select(u=>u.Address.ToString()).FirstOrDefault();}catch{return null;}}
  static string FirstGateway(NetworkInterface n){try{return n.GetIPProperties().GatewayAddresses.Select(g=>g.Address).Where(x=>x.AddressFamily==AddressFamily.InterNetwork&&!x.Equals(IPAddress.Any)&&!IPAddress.IsLoopback(x)).Select(x=>x.ToString()).FirstOrDefault();}catch{return null;}}
  public Route Select(){
    var r=new Route{Upstream=Ip(Upstream)?Upstream:"",Gateway=Ip(Gateway)?Gateway:"",Name=Adapter==""?"auto":Adapter};
    try {
      var all=NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up&&n.NetworkInterfaceType!=NetworkInterfaceType.Loopback&&FirstAddress(n)!=null).ToList();
      NetworkInterface ni=Adapter!=""?all.FirstOrDefault(n=>n.Name.Equals(Adapter,StringComparison.OrdinalIgnoreCase)):all.Where(n=>FirstGateway(n)!=null).OrderByDescending(n=>n.NetworkInterfaceType==NetworkInterfaceType.Ethernet||n.NetworkInterfaceType==NetworkInterfaceType.Wireless80211).ThenByDescending(n=>n.NetworkInterfaceType==NetworkInterfaceType.Ethernet).ThenByDescending(n=>n.Speed).FirstOrDefault();
      if(ni!=null){r.Nic=ni;r.Name=ni.Name;r.Local=FirstAddress(ni);if(r.Gateway=="")r.Gateway=FirstGateway(ni)??"";}
    }catch{}
    return r;
  }
  public static NocConfig Edit(Form owner,NocConfig old){
    using(var f=new Form{Text=UiPreferences.Tr("LIBE NOC — цели мониторинга (не настройки роутера)","LIBE NOC — Monitoring targets"),Width=610,Height=335,StartPosition=FormStartPosition.CenterParent,FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false,Font=new Font("Segoe UI",10),BackColor=UiPreferences.Light?Color.WhiteSmoke:Color.FromArgb(17,26,39),ForeColor=UiPreferences.Light?Color.FromArgb(18,34,41):Color.White}){
      var grid=new TableLayoutPanel{Dock=DockStyle.Fill,Padding=new Padding(18),ColumnCount=2,RowCount=5};grid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,180));grid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
      for(int i=0;i<3;i++)grid.RowStyles.Add(new RowStyle(SizeType.Absolute,46));grid.RowStyles.Add(new RowStyle(SizeType.Percent,100));grid.RowStyles.Add(new RowStyle(SizeType.Absolute,45));f.Controls.Add(grid);
      var adapter=new ComboBox{Dock=DockStyle.Fill,DropDownStyle=ComboBoxStyle.DropDownList};adapter.Items.Add(UiPreferences.Tr("Автоматически","Automatic"));foreach(var n in NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.NetworkInterfaceType!=NetworkInterfaceType.Loopback))if(!adapter.Items.Contains(n.Name))adapter.Items.Add(n.Name);if(old.Adapter!=""&&!adapter.Items.Contains(old.Adapter))adapter.Items.Add(old.Adapter);adapter.SelectedItem=old.Adapter==""?UiPreferences.Tr("Автоматически","Automatic"):old.Adapter;
      var gateway=new TextBox{Dock=DockStyle.Fill,Text=old.Gateway};var upstream=new TextBox{Dock=DockStyle.Fill,Text=old.Upstream};
      grid.Controls.Add(new Label{Text=UiPreferences.Tr("Сетевой адаптер","Network adapter"),AutoSize=true},0,0);grid.Controls.Add(adapter,1,0);grid.Controls.Add(new Label{Text=UiPreferences.Tr("Шлюз (IPv4)","Gateway (IPv4)"),AutoSize=true},0,1);grid.Controls.Add(gateway,1,1);grid.Controls.Add(new Label{Text=UiPreferences.Tr("Верхний шлюз (IPv4)","Upstream (IPv4)"),AutoSize=true},0,2);grid.Controls.Add(upstream,1,2);
      var note=new Label{Text=UiPreferences.Tr("Пустой шлюз определяется автоматически. Пустой верхний шлюз не проверяется. Настройки меняют только цели измерения, а не сеть Windows.","Leave the gateway blank for automatic detection. A blank upstream disables that probe. Changes apply only to monitoring targets and leave Windows networking untouched."),Dock=DockStyle.Fill,ForeColor=UiPreferences.Light?Color.DarkSlateGray:Color.LightGray};grid.Controls.Add(note,0,3);grid.SetColumnSpan(note,2);
      var save=new Button{Text=UiPreferences.Tr("Сохранить","Save"),Dock=DockStyle.Fill,DialogResult=DialogResult.None,ForeColor=Color.White,BackColor=Color.FromArgb(29,55,47),FlatStyle=FlatStyle.Flat};var cancel=new Button{Text=UiPreferences.Tr("Отмена","Cancel"),Dock=DockStyle.Fill,DialogResult=DialogResult.Cancel,ForeColor=Color.White,BackColor=Color.FromArgb(30,43,59),FlatStyle=FlatStyle.Flat};NocConfig result=null;
      save.Click+=(o,e)=>{string g=gateway.Text.Trim(),u=upstream.Text.Trim();if((g!=""&&!Ip(g))||(u!=""&&!Ip(u))){MessageBox.Show(f,UiPreferences.Tr("Введите действительный IPv4-адрес или оставьте поле пустым.","Enter a valid IPv4 address or leave the field blank."));return;}result=new NocConfig{Adapter=adapter.SelectedIndex==0?"":(string)adapter.SelectedItem,Gateway=g,Upstream=u};try{result.Save();f.DialogResult=DialogResult.OK;f.Close();}catch(Exception ex){MessageBox.Show(f,ex.Message);result=null;}};
      grid.Controls.Add(cancel,0,4);grid.Controls.Add(save,1,4);f.AcceptButton=save;f.CancelButton=cancel;return f.ShowDialog(owner)==DialogResult.OK?result:null;
    }
  }
}

internal sealed class NocData {
  readonly string dir;readonly Func<NocConfig> getConfig;public NocData(string data,Func<NocConfig> cfg){dir=data;getConfig=cfg;}
  static double? Num(string x){double d;return Double.TryParse(x,NumberStyles.Float,CultureInfo.InvariantCulture,out d)&&!Double.IsNaN(d)&&!Double.IsInfinity(d)?(double?)d:null;}
  static string[] Lines(string p){try{using(var fs=new FileStream(p,FileMode.Open,FileAccess.Read,FileShare.ReadWrite)){using(var sr=new StreamReader(fs,Encoding.UTF8)){var r=new List<string>();while(!sr.EndOfStream)r.Add(sr.ReadLine());return r.ToArray();}}}catch{return new string[0];}}
  public string Snapshot(int m){DateTime now=DateTime.Now;DateTime start=now.AddMinutes(-m-5);var rows=new List<object[]>();
    foreach(var day in new[]{now.AddDays(-1),now})foreach(var name in new[]{"samples-"+day.ToString("yyyy-MM-dd")+".csv","samples-v2-"+day.ToString("yyyy-MM-dd")+".csv","samples-v3-"+day.ToString("yyyy-MM-dd")+".csv"})foreach(var line in Lines(Path.Combine(dir,name))){var a=line.Split(',');DateTime t;if((a.Length!=7&&a.Length!=8&&a.Length!=9)||!DateTime.TryParse(a[0],CultureInfo.InvariantCulture,DateTimeStyles.RoundtripKind,out t)||t<start||t>now.AddMinutes(1))continue;
      var ts=(long)(t.ToUniversalTime()-new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc)).TotalMilliseconds;
      int rx=a.Length==7?5:6,tx=rx+1;rows.Add(new object[]{ts,Num(a[1]),Num(a[2]),Num(a[3]),Num(a[4]),a.Length>=8?Num(a[5]):null,Num(a[rx]),Num(a[tx]),a.Length>=8,a.Length!=9||a[8]=="1"});}
    var r=getConfig().Select();var ser=new JavaScriptSerializer();ser.MaxJsonLength=8000000;
    return ser.Serialize(new {now=(long)(now.ToUniversalTime()-new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc)).TotalMilliseconds, minutes=m, rows=rows.OrderBy(x=>(long)x[0]).ToArray(), events=Lines(Path.Combine(dir,"events.log")).Reverse().Take(100).ToArray(),config=new {gateway=r.Gateway,upstream=r.Upstream,adapter=r.Name}});
  }
}
internal sealed class EmbeddedDashboard : IDisposable {
  readonly Form owner;readonly Control fallback;readonly NocData data;readonly Action preferences,minimize,test;readonly string dir;readonly FastSampler fast;WebView2 view;
  public EmbeddedDashboard(Form parent,Control native,NocData source,string path,Action config,Action hide,Action notification,FastSampler fastSampler){owner=parent;fallback=native;data=source;dir=path;preferences=config;minimize=hide;test=notification;fast=fastSampler;}
  public async void Show(){try{
    var userFolder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Libe-NOC","WebView2");
    var env=await CoreWebView2Environment.CreateAsync(null,userFolder,null);
    if(owner.IsDisposed)return;view=new WebView2{Dock=DockStyle.Fill,Visible=true,DefaultBackgroundColor=UiPreferences.Light?Color.WhiteSmoke:Color.FromArgb(9,14,22)};owner.Controls.Add(view);view.BringToFront();view.CreateControl();
    await view.EnsureCoreWebView2Async(env);if(owner.IsDisposed||view.IsDisposed)return;
    var core=view.CoreWebView2;core.Settings.AreDefaultContextMenusEnabled=false;core.Settings.AreHostObjectsAllowed=false;core.Settings.IsStatusBarEnabled=false;core.Settings.IsWebMessageEnabled=true;
    bool initialized=false;core.NavigationStarting+=(o,e)=>{bool local=e.Uri=="about:blank"||e.Uri.StartsWith("data:text/html",StringComparison.OrdinalIgnoreCase);if(initialized||!local)e.Cancel=true;};
    core.NewWindowRequested+=(o,e)=>e.Handled=true;
    core.PermissionRequested+=(o,e)=>e.State=CoreWebView2PermissionState.Deny;
    core.WebMessageReceived+=Message;
    string html;using(var stream=System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("LibeDashboard")){using(var reader=new StreamReader(stream,Encoding.UTF8))html=reader.ReadToEnd();}
    core.NavigationCompleted+=(o,e)=>{if(e.IsSuccess&&!owner.IsDisposed){initialized=true;fallback.Visible=false;view.Visible=true;view.BringToFront();}};
    core.NavigateToString(UiPreferences.Initialize(html));
  }catch(Exception ex){if(view!=null){view.Dispose();view=null;}fallback.Visible=true;MessageBox.Show(owner,UiPreferences.Tr("Встроенный интерфейс WebView2 недоступен. Монитор продолжит работу в стандартном окне. ","WebView2 is unavailable. Monitoring will continue in the standard window. ")+ex.Message,"LIBE NOC");}}
  async void Message(object sender,CoreWebView2WebMessageReceivedEventArgs e){try{
    if(e.Source!="about:blank"&&!e.Source.StartsWith("data:text/html",StringComparison.OrdinalIgnoreCase))return;
    var ser=new JavaScriptSerializer();var cmd=ser.Deserialize<Dictionary<string,object>>(e.WebMessageAsJson);object kindObj;if(!cmd.TryGetValue("cmd",out kindObj))return;string kind=kindObj as string;
    if(kind=="appearance"){
      object language, theme;
      if(cmd.TryGetValue("language",out language) && cmd.TryGetValue("theme",out theme))
        UiPreferences.Save(language as string,theme as string);
    }
    else if(kind=="intel"){
      var intel=fast.intel;
      if(cmd.ContainsKey("stop"))fast.CancelTrace();
      if(cmd.ContainsKey("target"))await intel.Explore(((string)cmd["target"]).Trim());
      if(cmd.ContainsKey("days"))intel.Configure(Convert.ToInt32(cmd["ttl"]),Convert.ToInt32(cmd["tries"]),Convert.ToInt32(cmd["days"]),true,Convert.ToBoolean(cmd["online"]));
      if(cmd.ContainsKey("note"))intel.Note("Mark",((string)cmd["note"]).Substring(0,Math.Min(256,((string)cmd["note"]).Length)));
      string body=await Task.Run(()=>intel.Snapshot());
      if(view!=null&&!view.IsDisposed)view.CoreWebView2.PostWebMessageAsJson(body);
    }
    else if(kind=="data"){int m=Convert.ToInt32(cmd["minutes"]),token=Convert.ToInt32(cmd["token"]);if(!new[]{15,60,360,1440}.Contains(m))return;string body=await Task.Run(()=>data.Snapshot(m));if(view!=null&&!view.IsDisposed)view.CoreWebView2.PostWebMessageAsJson("{\"type\":\"data\",\"token\":"+token+",\"data\":"+body+"}");}
    else if(kind=="historyList"){var items=await Task.Run(()=>SessionArchive.List(dir));var j=new JavaScriptSerializer();j.MaxJsonLength=8000000;if(view!=null&&!view.IsDisposed)view.CoreWebView2.PostWebMessageAsJson(j.Serialize(new {type="historyList",items=items}));} else if(kind=="historyGet"){string id=cmd["id"] as string;int token=Convert.ToInt32(cmd["token"]);var archive=await Task.Run(()=>SessionArchive.Load(dir,id));var j=new JavaScriptSerializer();j.MaxJsonLength=8000000;if(view!=null&&!view.IsDisposed)view.CoreWebView2.PostWebMessageAsJson(j.Serialize(new {type="historyGet",token=token,archive=archive}));} else if(kind=="historyCompare"){string aid=cmd["a"] as string,bid=cmd["b"] as string;int token=Convert.ToInt32(cmd["token"]);var pair=await Task.Run(()=>{var a=SessionArchive.Load(dir,aid);var b=SessionArchive.Load(dir,bid);a.graph=null;b.graph=null;return new[]{a,b};});var j=new JavaScriptSerializer();j.MaxJsonLength=8000000;if(view!=null&&!view.IsDisposed)view.CoreWebView2.PostWebMessageAsJson(j.Serialize(new {type="historyCompare",token=token,pair=pair}));} else if(kind=="fast"){int token=Convert.ToInt32(cmd["token"]);if(view!=null&&!view.IsDisposed)view.CoreWebView2.PostWebMessageAsJson("{\"type\":\"fast\",\"token\":"+token+",\"data\":"+fast.Snapshot()+"}");}
    else if(kind=="session"){object value;cmd.TryGetValue("target",out value);fast.Toggle(value as string);}
    else if(kind=="mark"){fast.Mark();} else if(kind=="trace"){fast.RepeatRoute();} else if(kind=="telemetryFile"){using(var dlg=new OpenFileDialog{Filter="CSV (*.csv)|*.csv",Title=UiPreferences.Tr("Выбери файл игровой телеметрии (формат LIBE NOC)","Select a game telemetry file (LIBE NOC format)"),CheckFileExists=true,Multiselect=false}){if(dlg.ShowDialog(owner)==DialogResult.OK)fast.SetTelemetryFile(dlg.FileName);}} else if(kind=="telemetryUnlink"){fast.SetTelemetryFile("");}
    else if(kind=="settings"){preferences();}
    else if(kind=="minimize"){minimize();}
    else if(kind=="test"){test();}
    else if(kind=="copy"){string value=cmd["value"] as string;if(value!=null&&value.Length<20000){Clipboard.SetText(value);view.CoreWebView2.PostWebMessageAsJson("{\"type\":\"toast\",\"text\":\"Отчёт скопирован\"}");}}
    else if(kind=="csv"){string value=cmd["value"] as string;if(value!=null&&value.Length<3000000){using(var dlg=new SaveFileDialog{Filter="CSV (*.csv)|*.csv",FileName="libe-noc.csv",DefaultExt="csv",AddExtension=true,OverwritePrompt=true}){if(dlg.ShowDialog(owner)==DialogResult.OK){File.WriteAllText(dlg.FileName,value,new UTF8Encoding(true));view.CoreWebView2.PostWebMessageAsJson("{\"type\":\"toast\",\"text\":\"CSV сохранён\"}");}}}}
    else if(kind=="logs"){if(Directory.Exists(dir))System.Diagnostics.Process.Start("explorer.exe","\""+dir+"\"");}
  }catch(Exception ex){if(view!=null&&!view.IsDisposed){var ser=new JavaScriptSerializer();view.CoreWebView2.PostWebMessageAsJson(ser.Serialize(new {type="toast",text=ex.Message}));}}}
  public void Dispose(){if(view!=null){view.Dispose();view=null;}}
}
