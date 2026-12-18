using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Globalization;
using System.Collections.Generic;
using System.Text.RegularExpressions;

internal static class SessionArchive {
  const int Limit=60000;
  sealed class Row {
    public long t;public Dictionary<string,string> data;
    public string S(string key){string x;return data.TryGetValue(key,out x)?x:"";}
    public double? N(string key){double x;return Double.TryParse(S(key),NumberStyles.Float,CultureInfo.InvariantCulture,out x)&&!Double.IsNaN(x)&&!Double.IsInfinity(x)&&x>=0?(double?)x:null;}
  }
  public sealed class Measure {public int count,ok,failed;public double? avg,p50,p95,p99,max,jitter,failedPct;}
  public sealed class Overview {public string id="",game="",endpoint="",vpn="неизвестно";public long start,end;public bool active;public int marks;}
  public sealed class Report {
    public Overview info; public Measure gateway,reference,gameProbe,rxGap,txGap,rxPps,txPps,gameRtt,gameRxJitter,gameTxJitter,gameRxLoss,gameTxLoss;
    public int gatewaySpikes,referenceSpikes,rxStalls,txStalls;public object graph;public string[] conclusions;public object[] routeSegments,lagEvents,peaks;
  }
  static bool Id(string s){return !String.IsNullOrEmpty(s)&&Regex.IsMatch(s,@"\Agame-\d{8}-\d{9}\z");}
  static List<Row> Read(string path){
    var r=new List<Row>();try{using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete))using(var sr=new StreamReader(f,Encoding.UTF8)){
      string head=sr.ReadLine();if(String.IsNullOrEmpty(head))return r;var h=head.Split(',');if(h[0]!="unix_ms"||h.Length>30)return r;
      string line;while((line=sr.ReadLine())!=null&&r.Count<Limit){if(line.Length>4096)continue;var a=line.Split(',');long t;if(a.Length!=h.Length||!Int64.TryParse(a[0],out t)||t<=0||t>253402300799999)continue;var d=new Dictionary<string,string>(StringComparer.Ordinal);for(int i=1;i<h.Length;i++)d[h[i]]=a[i];r.Add(new Row{t=t,data=d});}
    }}catch{}return r.OrderBy(x=>x.t).ToList();
  }
  static double? Quantile(double[] a,double p){return a.Length==0?null:(double?)a[Math.Max(0,(int)Math.Ceiling(p*a.Length)-1)];}
  static Measure Stat(IEnumerable<Row> input,string col,Func<Row,bool> eligible,bool countFailure,bool delta){
    var rows=input.Where(eligible).ToArray();var v=rows.Select(x=>x.N(col)).Where(x=>x.HasValue).Select(x=>x.Value).OrderBy(x=>x).ToArray();
    var dif=new List<double>();if(delta)for(int i=1;i<rows.Length;i++){var a=rows[i-1];var b=rows[i];var x=a.N(col);var y=b.N(col);if(x.HasValue&&y.HasValue&&b.t-a.t<=3500&&a.S("route_epoch")==b.S("route_epoch")&&a.S("game_target")==b.S("game_target"))dif.Add(Math.Abs(y.Value-x.Value));}
    return new Measure{count=rows.Length,ok=v.Length,failed=countFailure?rows.Length-v.Length:0,avg=v.Length>0?(double?)v.Average():null,p50=Quantile(v,.5),p95=Quantile(v,.95),p99=Quantile(v,.99),max=v.Length>0?(double?)v.Last():null,jitter=dif.Count>0?(double?)dif.Average():null,failedPct=countFailure&&rows.Length>0?(double?)100.0*(rows.Length-v.Length)/rows.Length:null};
  }
  static Row LastRow(string path){try{using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)){string head;using(var sr=new StreamReader(f,Encoding.UTF8,true,1024,true))head=sr.ReadLine();if(String.IsNullOrEmpty(head))return null;var h=head.Split(',');long offset=Math.Max(0,f.Length-8192);f.Seek(offset,SeekOrigin.Begin);using(var reader=new StreamReader(f,Encoding.UTF8,true)){if(offset>0)reader.ReadLine();Row last=null;while(!reader.EndOfStream){var a=(reader.ReadLine()??"").Split(',');long t;if(a.Length!=h.Length||!Int64.TryParse(a[0],out t)||t<=0||t>253402300799999)continue;var dict=new Dictionary<string,string>();for(int i=1;i<h.Length;i++)dict[h[i]]=a[i];last=new Row{t=t,data=dict};}return last;}}}catch{return null;}} static Overview OverviewOf(string dir,string id){
    string b=Path.Combine(dir,id);var ev=Read(b+"-events.csv");var flow=LastRow(b+"-udp.csv");var v=Read(b+"-vpn.csv");var lastProbe=LastRow(b+"-latency.csv");
    var start=ev.FirstOrDefault(e=>e.S("event")=="START");var stop=ev.LastOrDefault(e=>e.S("event")=="STOP");
    long begin=start==null?(lastProbe==null?0:lastProbe.t):start.t;long end=stop==null?(lastProbe==null?begin:lastProbe.t):stop.t;
    var route=v.Where(x=>x.S("game_target")!="").Select(x=>x.S("game_tun")).Where(x=>x=="1"||x=="0").Distinct().ToArray();
    return new Overview{id=id,start=begin,end=end,active=stop==null,game=flow==null?"":flow.S("process"),endpoint=flow==null?"":flow.S("endpoint"),marks=ev.Count(e=>e.S("event")=="LAG"),vpn=route.Length>1?"смешанный":route.Length==1?(route[0]=="1"?"VPN/TUN":"без обнаруженного TUN"):"неизвестно"};
  }
  public static Overview[] List(string dir){
    try{return Directory.GetFiles(dir,"game-*-events.csv").Select(Path.GetFileNameWithoutExtension).Select(x=>x.Substring(0,x.Length-7)).Where(Id).OrderByDescending(x=>x).Take(100).Select(x=>OverviewOf(dir,x)).ToArray();}catch{return new Overview[0];}
  }
  static string F(double? x){return x.HasValue?x.Value.ToString("0.0",CultureInfo.InvariantCulture):"—";}
  static bool Over(Row r,string k,double limit){return r!=null&&r.N(k).HasValue&&r.N(k).Value>=limit;}
  public static Report Load(string dir,string id){
    if(!Id(id)||!File.Exists(Path.Combine(dir,id+"-events.csv")))throw new ArgumentException("Сеанс не найден.");
    string b=Path.Combine(dir,id);var p=Read(b+"-latency.csv");var u=Read(b+"-udp.csv");var e=Read(b+"-events.csv");var vpn=Read(b+"-vpn.csv");var routes=Read(b+"-route.csv");var tele=Read(b+"-game-telemetry.csv");
    var info=OverviewOf(dir,id);
    var suspect=new HashSet<string>(routes.Where(x=>x.S("ttl")=="1"&&x.S("target")==x.S("hop")).Select(x=>x.S("target")));
    var vpnEpoch=vpn.Where(x=>x.S("route_epoch")!="").GroupBy(x=>x.S("route_epoch")).ToDictionary(x=>x.Key,x=>x.Last().S("game_tun")=="1");var suspectEpoch=new HashSet<string>();foreach(var trace in routes.Where(x=>x.S("ttl")=="1"&&x.S("target")==x.S("hop"))){var vr=vpn.LastOrDefault(x=>x.t<=trace.t&&x.S("game_target")==trace.S("target"));if(vr!=null)suspectEpoch.Add(vr.S("route_epoch"));}
    Func<Row,bool> gameValid=r=>{bool tun;vpnEpoch.TryGetValue(r.S("route_epoch"),out tun);return r.S("game_attempted")=="1"&&!suspectEpoch.Contains(r.S("route_epoch"))&&!(r.S("route_epoch")==""&&suspect.Contains(r.S("game_target")))&&!(r.N("game_icmp_ms")==0&&(tun||r.S("game_target")!=""));};
    // Old recordings may lack target and route metadata. Treat unexplained 0ms as unavailable, not true remote RTT.
    Func<Row,bool> oldSafe=r=>gameValid(r)&&r.N("game_icmp_ms")!=0;
    var report=new Report{info=info,gateway=Stat(p,"gateway_icmp_ms",x=>true,true,true),reference=Stat(p,"reference_tcp_ms",x=>true,true,true),gameProbe=Stat(p,"game_icmp_ms",oldSafe,true,true),rxGap=Stat(u,"rx_gap_ms",x=>true,false,false),txGap=Stat(u,"tx_gap_ms",x=>true,false,false),rxPps=Stat(u,"rx_pps",x=>true,false,false),txPps=Stat(u,"tx_pps",x=>true,false,false),gameRtt=Stat(tele,"rtt_ms",x=>true,false,false),gameRxJitter=Stat(tele,"rx_jitter_ms",x=>true,false,false),gameTxJitter=Stat(tele,"tx_jitter_ms",x=>true,false,false),gameRxLoss=Stat(tele,"rx_loss_pct",x=>true,false,false),gameTxLoss=Stat(tele,"tx_loss_pct",x=>true,false,false)};
    report.gatewaySpikes=p.Count(x=>Over(x,"gateway_icmp_ms",10));report.referenceSpikes=p.Count(x=>Over(x,"reference_tcp_ms",40));report.rxStalls=u.Count(x=>Over(x,"rx_gap_ms",100));report.txStalls=u.Count(x=>Over(x,"tx_gap_ms",100));
    var findings=new List<string>();
    if(report.gateway.count==0)findings.Add("Нет проб шлюза.");
    else if(report.gateway.failed>0||report.gatewaySpikes>0)findings.Add("Зафиксированы аномалии проб шлюза. Проверь локальный линк, роутер и нагрузку.");
    else findings.Add("Шлюз: неудачных проб нет, пиков ≥10 мс нет. Локальный участок по этим пробам выглядит стабильным.");
    if(report.reference.failed>0||report.referenceSpikes>0)findings.Add("Внешний TCP-ориентир: "+report.reference.failed+" неудачных проб, "+report.referenceSpikes+" проб ≥40 мс. Это наблюдение общего маршрута, не игровой RTT.");
    else if(report.reference.ok>0)findings.Add("Внешние TCP-пробы без заметных всплесков по выбранному порогу.");
    if(report.rxStalls>0||report.txStalls>0)findings.Add("Окна с UDP-интервалом ≥100 мс: RX "+report.rxStalls+", TX "+report.txStalls+". Это интервалы на ПК, не доказанные потери пакетов.");
    else if(u.Count>0)findings.Add("В записанных окнах UDP не обнаружено интервалов ≥100 мс.");
    if(suspect.Count>0||info.vpn=="VPN/TUN")findings.Add("Туннель/локальный ICMP-ответ может скрывать удалённый маршрут. Нулевые ответы не использованы как настоящий RTT.");
    if(report.gameRtt.ok==0)findings.Add("RTT, потери и односторонний джиттер игры неизвестны: источник игровой телеметрии не подключён.");
    if(info.marks==0)findings.Add("Пользователь не отметил лаги; сопоставление конкретных ощущаемых лагов невозможно.");
    if(p.Count>=Limit||u.Count>=Limit)findings.Add("Отчёт ограничен первыми "+Limit+" строками каждого большого файла.");
    report.conclusions=findings.ToArray();
    report.routeSegments=vpn.Select(x=>(object)new {t=x.t,epoch=x.S("route_epoch"),target=x.S("game_target"),adapter=x.S("game_adapter"),tun=x.S("game_tun")=="1",defaultAdapter=x.S("default_adapter")}).ToArray();
    report.lagEvents=e.Where(x=>x.S("event")=="LAG").Select(x=>{var a=p.Where(y=>Math.Abs(y.t-x.t)<=3000).ToArray();var z=u.Where(y=>Math.Abs(y.t-x.t)<=3000).ToArray();return (object)new {t=x.t,gateway=Stat(a,"gateway_icmp_ms",r=>true,true,false).max,reference=Stat(a,"reference_tcp_ms",r=>true,true,false).max,rxGap=Stat(z,"rx_gap_ms",r=>true,false,false).max,txGap=Stat(z,"tx_gap_ms",r=>true,false,false).max,observed=a.Any(r=>!r.N("gateway_icmp_ms").HasValue||Over(r,"gateway_icmp_ms",10)||!r.N("reference_tcp_ms").HasValue||Over(r,"reference_tcp_ms",40))||z.Any(r=>Over(r,"rx_gap_ms",100)||Over(r,"tx_gap_ms",100))};}).ToArray();
    report.peaks=p.Where(x=>Over(x,"gateway_icmp_ms",10)||Over(x,"reference_tcp_ms",40)||!x.N("reference_tcp_ms").HasValue).Select(x=>(object)new {t=x.t,metric="Сетевые пробы",gateway=x.N("gateway_icmp_ms"),reference=x.N("reference_tcp_ms")}).Concat(u.Where(x=>Over(x,"rx_gap_ms",100)||Over(x,"tx_gap_ms",100)).Select(x=>(object)new {t=x.t,metric="UDP-интервал",rxGap=x.N("rx_gap_ms"),txGap=x.N("tx_gap_ms")})).Take(100).ToArray();
    var g=new SessionGraph();g.Start(info.start);var ud=u.GroupBy(x=>x.t).ToDictionary(x=>x.Key,x=>x.Last());int fallbackEpoch=0;string prev="";foreach(var x in p){int ep;if(!Int32.TryParse(x.S("route_epoch"),out ep)){string target=x.S("game_target");if(target!=prev){fallbackEpoch++;prev=target;}ep=fallbackEpoch;}Row z;GameFlowSampler.View flow=null;if(ud.TryGetValue(x.t,out z))flow=new GameFlowSampler.View{found=true,endpoint=z.S("endpoint"),rxPps=(int)z.N("rx_pps").GetValueOrDefault(),txPps=(int)z.N("tx_pps").GetValueOrDefault(),rxGapMs=z.N("rx_gap_ms").GetValueOrDefault(),txGapMs=z.N("tx_gap_ms").GetValueOrDefault()};bool ok=oldSafe(x);g.Probe(x.t,x.N("gateway_icmp_ms"),x.N("reference_tcp_ms"),ok?x.N("game_icmp_ms"):null,ok,ep,flow);}
    foreach(var x in tele){var line=x.t+","+x.S("game")+","+x.S("endpoint")+","+x.S("rtt_ms")+","+x.S("rx_jitter_ms")+","+x.S("tx_jitter_ms")+","+x.S("rx_loss_pct")+","+x.S("tx_loss_pct")+","+x.S("rx_missed_pct")+","+x.S("tx_missed_pct");g.AddTelemetry(GameTelemetry.Parse(line));}
    g.Stop(info.end);report.graph=g.Snapshot();return report;
  }
  public static void SelfTest(string dir){
    if(Id("../settings")||!Id("game-20200101-123456123"))throw new Exception("Archive ID validation failed");
    var r=new[]{new Row{t=1000,data=new Dictionary<string,string>{{"x","10"}}},new Row{t=2000,data=new Dictionary<string,string>{{"x","30"}}},new Row{t=3000,data=new Dictionary<string,string>{{"x",""}}}};
    var s=Stat(r,"x",x=>true,true,true);if(s.p95!=30||s.p99!=30||s.failed!=1||s.jitter!=20)throw new Exception("Archive summary failed");
    var list=List(dir);if(list.Length>0){foreach(var item in list.Take(20)){var a=Load(dir,item.id);if(a.info.id!=item.id||a.graph==null)throw new Exception("Saved archive replay failed");}Console.WriteLine("Saved archive replay PASS ("+Math.Min(20,list.Length)+" sessions)");}
    Console.WriteLine("Archive validation, P95/P99, failed probes PASS");
  }
}
