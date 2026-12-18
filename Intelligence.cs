using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Net;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

internal interface IObservationSink { void Record(Observation e); }
internal sealed class Observation {
 public long time;
 public string source,kind,text,scope,cause,alternative,action,confidence,host;
 public GameRouteProbe.Hop[] hops;
}
internal sealed class Blackbox:IObservationSink {
 readonly string path;
 readonly Queue<Observation> ring=new Queue<Observation>();
 readonly JavaScriptSerializer json=new JavaScriptSerializer{MaxJsonLength=32000000};
 public int days=7;
 public string error="";
 int dirty;
 public static long Now(){return DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();}
 readonly int capacity;
 public Blackbox(string dir,string file="blackbox-v1.jsonl",int limit=4096,int retention=7){
  capacity=limit;days=retention;
  Directory.CreateDirectory(dir);path=Path.Combine(dir,file);
  try{if(File.Exists(path))foreach(var line in File.ReadLines(path))try{
   var e=json.Deserialize<Observation>(line);if(e!=null)ring.Enqueue(e);
  }catch(Exception ex){error=ex.Message;}
  }catch(Exception ex){error=ex.Message;} Trim();
 }
 void Trim(){
  long cut=Now()-days*86400000L;
  while(ring.Count>capacity || (ring.Count>0 && ring.Peek().time<cut)){ring.Dequeue();dirty++;}
 }
 public Observation[] Read(){lock(ring){Trim();return ring.ToArray();}}
 public void Record(Observation e){lock(ring){
  e.time=Now();ring.Enqueue(e);Trim();
  try{
   if(dirty>=Math.Min(128,capacity/4)){
    File.WriteAllLines(path+".tmp",ring.Select(x=>json.Serialize(x)));
    if(File.Exists(path))File.Replace(path+".tmp",path,null);else File.Move(path+".tmp",path);
    dirty=0;
   }else File.AppendAllText(path,json.Serialize(e)+"\n");
  }catch(Exception ex){error=ex.Message;}
 }}
}
internal sealed class Detective {
 readonly IObservationSink sink;
 readonly Dictionary<string,Queue<double>> series=new Dictionary<string,Queue<double>>();
 readonly Dictionary<string,long> alerts=new Dictionary<string,long>();
 public Detective(IObservationSink output){sink=output;}
 public void Alert(string key,string evidence,string scope,string cause,string alt,string action,string confidence="низкая"){
  long last;if(alerts.TryGetValue(key,out last)&&Blackbox.Now()-last<30000)return;
  alerts[key]=Blackbox.Now();
  sink.Record(new Observation{kind="Detective",text=key+" · "+evidence,scope=scope,cause=cause,alternative=alt,action=action,confidence=confidence});
 }
 readonly HashSet<string> missing=new HashSet<string>();
 public void Reset(){series.Clear();alerts.Clear();missing.Clear();}
 public void Sample(string key,double? value,string scope,bool rate=false){
  Queue<double> q;if(!series.TryGetValue(key,out q))series[key]=q=new Queue<double>();
  if(!value.HasValue){
   if(!rate&&q.Count>0){missing.Add(key);Alert(key+" · нет ответа","последнее значение "+q.Last(),scope,"Проба не получила ответа","Фильтрация, ICMP rate limiting или VPN","Сравнить с TCP и UDP");}
   q.Clear();return;
  }
  double v=value.Value;
  if(missing.Remove(key))sink.Record(new Observation{kind="Recovery",text=key+" · ответ восстановлен · "+v});
  if(q.Count>=8){
   double baseline=q.OrderBy(x=>x).ElementAt(q.Count/2);
   string reason=rate?(baseline>2&&v<baseline*.1?"Спад трафика":null):
    v>baseline*2+20?"Рост задержки":Math.Abs(v-q.Last())>Math.Max(25,baseline*.7)?"Скачок интервала":null;
   if(reason!=null)Alert(reason+" / "+key,"медиана "+baseline.ToString("F1")+" → "+v.ToString("F1"),scope,
    rate?"Снижение активности":"Очереди или смена пути","Изменение нагрузки, VPN или асимметрия","Сравнить с LAN и отметками сеанса");
  }
  q.Enqueue(v);if(q.Count>30)q.Dequeue();
 }
}
internal sealed class Intelligence:IDisposable {
 public readonly Blackbox log;
 readonly Detective rules;
 readonly Blackbox topology;
 readonly Blackbox neighbors;
 readonly PrefixLookup lookup;
 readonly System.Threading.Timer discovery;
 int discovering;
 volatile string discoveryError="";
 public void Poll(object unused){
  if(System.Threading.Interlocked.Exchange(ref discovering,1)!=0)return;
  try{
   var rows=NeighborTable.Read();
   foreach(var row in rows)neighbors.Record(row);
   discoveryError="";
   lookup.Schedule(topology.Read().Reverse().SelectMany(r=>r.hops.Select(h=>h.address).Concat(new[]{r.text})));
  }catch(Exception ex){discoveryError=ex.Message;}
  finally{System.Threading.Interlocked.Exchange(ref discovering,0);}
 }
 readonly GameRouteProbe manual=new GameRouteProbe();
 readonly string settings;
 readonly Dictionary<string,string> previous=new Dictionary<string,string>();
 readonly Dictionary<string,string> owners=new Dictionary<string,string>();
 long next,trafficAt;
 string epoch="",hostname="";
 long contextAt;
 volatile bool resolving;
 int generation;
 public Intelligence(string dir,bool background=true){
  settings=Path.Combine(dir,"intelligence.ini");
  int retention=7;
  try{if(File.Exists(settings))int.TryParse(File.ReadLines(settings).Skip(2).FirstOrDefault(),out retention);}catch(IOException){retention=7;}
  log=new Blackbox(dir,retention:retention>=1&&retention<=365?retention:7);
  lookup=new PrefixLookup(dir);neighbors=new Blackbox(dir,"neighbors-v1.jsonl",1024,1);rules=new Detective(log);topology=new Blackbox(dir,"topology-v1.jsonl",256,365);
  try{if(File.Exists(settings)){var a=File.ReadAllLines(settings);Configure(int.Parse(a[0]),int.Parse(a[1]),int.Parse(a[2]),false,a.Length>3&&a[3]=="1");}
   string file=Path.Combine(dir,"asn.tsv");
   if(File.Exists(file))foreach(var line in File.ReadLines(file).Take(50000)){var a=line.Split('\t');if(a.Length==3)owners[a[0]]=a[1]+" · "+a[2];}
  }catch(Exception ex){log.error=ex.Message;}
  foreach(var e in topology.Read().Where(x=>x.kind=="ICMP"))previous[e.text]=PathKey(e.hops);
  manual.Finished=r=>Route(r,hostname);
  discovery=new System.Threading.Timer(Poll,null,background?1000:-1,60000);
 }
 public void Configure(int ttl,int tries,int days,bool save=true,bool online=false){
  if(ttl<1||ttl>255||tries<1||tries>5||days<1||days>365)throw new ArgumentException("TTL 1–255 · пробы 1–5 · дни 1–365");
  if(save)File.WriteAllLines(settings,new[]{ttl.ToString(),tries.ToString(),days.ToString(),online?"1":"0"});
  lookup.enabled=online;
  GameRouteProbe.Limit=ttl;GameRouteProbe.Tries=tries;log.days=days;
 }
 static string PathKey(GameRouteProbe.Hop[] hops){return string.Join("/",hops.GroupBy(h=>h.ttl).Select(g=>string.Join(",",g.Select(h=>h.address).Where(a=>a!="*").Distinct().OrderBy(a=>a))));}
 public void Note(string kind,string text){log.Record(new Observation{kind=kind,text=text});}
 [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.Synchronized)] public void Route(GameRouteProbe.Result r,string host=""){
  string key=PathKey(r.hops),old;
  if(previous.TryGetValue(r.address,out old)&&old!=key)
   rules.Alert("Изменение пути",r.address+" · "+old+" → "+key,"Недостаточно данных","Изменился набор ответов TTL","ECMP, VPN или пропуск ответа","Повторить трассировку");
  if(previous.Count>=4096)previous.Clear();
  previous[r.address]=key;
  topology.Record(new Observation{source="ICMP",kind="ICMP",text=r.address,host=host,hops=r.hops});
  lookup.Schedule(r.hops.Select(h=>h.address).Concat(new[]{r.address}));
  Note("ICMP",r.address+" · "+r.hops.Length+" · "+r.warning);
 }
 [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.Synchronized)] public void Traffic(double? rx,double? tx){
  rules.Sample("RX Mbps",rx,"Компьютер / адаптер",true);rules.Sample("TX Mbps",tx,"Компьютер / адаптер",true);
  if(Blackbox.Now()>trafficAt){trafficAt=Blackbox.Now()+30000;Note("Mbps",string.Format("RX {0:F2} · TX {1:F2}",rx,tx));}
 }
 [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.Synchronized)] public void Measure(NocConfig.Route r,DynamicRouteState v,string game,string endpoint,double? gap,double? lan,double? tcp,double? remote,bool active){
  string dns="";try{dns=r.Nic==null?"":string.Join(", ",r.Nic.GetIPProperties().DnsAddresses.Select(a=>a.ToString()));}catch(Exception ex){dns=ex.GetType().Name;}
  var id=r.Name+" · GW "+r.Gateway+" · DNS "+dns+" · VPN "+v.vpnDetected+" · "+v.defaultAdapter+" / "+v.gameAdapter+" · "+game+" "+endpoint+" "+active;
  if(epoch!=id||Blackbox.Now()-contextAt>300000){
   contextAt=Blackbox.Now();
   if(epoch!=id)rules.Reset();if(epoch!=""&&epoch!=id)rules.Alert("Контекст сети",epoch+" → "+id,"Компьютер / адаптер","Смена интерфейса, VPN, DNS, шлюза или потока","Начало или конец сеанса","Проверить выбранный Windows путь","средняя");
   Note("Windows",id);
   if(r.Gateway!="")topology.Record(new Observation{source="Gateway",kind="Windows",text=r.Gateway,hops=new[]{new GameRouteProbe.Hop{ttl=1,address=r.Gateway,ms=lan,status="Gateway"}}});
   if(endpoint!=""&&game!="")topology.Record(new Observation{source="ETW",kind="UDP",text=game,hops=new[]{new GameRouteProbe.Hop{ttl=1,address=game,status=endpoint}}});
   epoch=id;next=0;
  }
  if(r.Gateway!="")rules.Sample("LAN ms",lan,"Локальная сеть / маршрутизатор");
  if(active)rules.Sample("TCP ms",tcp,lan.HasValue?"Провайдер или вышестоящий оператор":"Недостаточно данных");
  if(game!="")rules.Sample("ICMP ms",remote,tcp.HasValue?"Удалённый сервер или путь к нему":"Недостаточно данных");
  if(gap.HasValue)rules.Sample("UDP RX ms",gap,"Недостаточно данных");
  if(Blackbox.Now()>=next){next=Blackbox.Now()+30000;Note("Probe",string.Format("LAN {0} · TCP {1} · ICMP {2} · UDP gap {3} ms · {4}",lan,tcp,remote,gap,game));}
 }
 public async Task Explore(string input){
  if(resolving||manual.Snapshot().busy)return;
  if(input.Length>253||Uri.CheckHostName(input)==UriHostNameType.Unknown)throw new ArgumentException("Введите IP или домен");
  resolving=true;int ticket=++generation;
  try{
   IPAddress ip;hostname="";
   if(!IPAddress.TryParse(input,out ip)){hostname=input;ip=(await Dns.GetHostAddressesAsync(input)).First();if(ticket!=generation)return;Note("DNS",input+" → "+ip);}
   if(IPAddress.IsLoopback(ip))throw new ArgumentException("Loopback");
   if(ticket==generation)manual.Start(ip.ToString(),true);
  }catch(System.Net.Sockets.SocketException ex){lock(this)rules.Alert("DNS",input+" · "+ex.Message,"Недостаточно данных","Ошибка разрешения имени","Опечатка или нет сети","Проверить DNS");throw;}
  finally{resolving=false;}
 }
 public string Snapshot(){
  var all=log.Read();var history=topology.Read().Reverse().ToArray();
  var local=neighbors.Read().Reverse().ToArray();
  var paths=history.Take(80).Concat(local.GroupBy(e=>e.text).Select(g=>g.First()).Take(64)).ToArray();
  var links=Topology.Build(history.Take(80).Concat(local).OrderByDescending(e=>e.time),Blackbox.Now());
  var nodes=history.Concat(local).SelectMany(r=>r.hops.Where(h=>h.address!="*").Select(h=>new{h.address,r.time,h.ms,h.status})).GroupBy(x=>x.address)
   .ToDictionary(g=>g.Key,g=>new{first=g.Min(x=>x.time),last=g.Max(x=>x.time),count=g.Count(),min=g.Min(x=>x.ms),avg=g.Average(x=>x.ms),max=g.Max(x=>x.ms),state=g.OrderByDescending(x=>x.time).First().status});
  var labels=lookup.Cached().ToDictionary(x=>x.Key,x=>x.Value.host+" · RIPE RIS "+DateTimeOffset.FromUnixTimeMilliseconds(x.Value.time).ToString("yyyy-MM-dd"));
  foreach(var pair in owners)labels[pair.Key]=pair.Value;
  var ips=new HashSet<string>(paths.SelectMany(x=>x.hops.Select(h=>h.address)));
  return new JavaScriptSerializer{MaxJsonLength=32000000}.Serialize(new{type="intel",paths,links,nodes,online=lookup.enabled,events=all.Reverse().Take(200).ToArray(),alerts=all.Reverse().Where(x=>x.kind=="Detective").Take(100).ToArray(),owners=labels.Where(x=>ips.Contains(x.Key)).ToDictionary(x=>x.Key,x=>x.Value),ttl=GameRouteProbe.Limit,tries=GameRouteProbe.Tries,days=log.days,probe=manual.Snapshot(),resolving,error=log.error+topology.error+neighbors.error+lookup.status+discoveryError});
 }
 public void Stop(){generation++;manual.Stop();}
 public void Dispose(){discovery.Dispose();lookup.Dispose();Stop();manual.Dispose();}
}
