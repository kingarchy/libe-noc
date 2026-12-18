using System;
using System.IO;
using System.Linq;
using System.Globalization;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Net.NetworkInformation;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

internal sealed class FastSampler:IDisposable {
  readonly object gate=new object(); readonly Func<NocConfig> cfg; readonly string dir;
  readonly Queue<object[]> traffic=new Queue<object[]>(),pings=new Queue<object[]>();
  readonly Timer counterTimer,pingTimer; int counterBusy,pingBusy; volatile bool disposed;
  long priorRx,priorTx,priorAt; string priorId; double? capacity; string adapter="";
  readonly GameFlowSampler flows=new GameFlowSampler(); readonly GameRouteProbe routeProbe=new GameRouteProbe(); readonly SessionGraph sessionGraph=new SessionGraph(); GameTelemetry.Sample telemetry; string telemetryFile=""; long routeWritten,telemetryWritten; DynamicRouteState vpn=new DynamicRouteState(); int routeEpoch; GameFlowSampler.View currentFlow=new GameFlowSampler.View(); bool active; string target="",manualTarget="",sessionId="";DateTime? started;string message="";
  readonly List<string> markers=new List<string>();
  public FastSampler(string path,Func<NocConfig> config){dir=path;cfg=config;counterTimer=new Timer(Counter,null,0,1000);pingTimer=new Timer(Probe,null,0,1000);}
  static long MsNow(){return (long)(DateTime.UtcNow-new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc)).TotalMilliseconds;}
  static string F(double? x){return x.HasValue?x.Value.ToString("0.0",CultureInfo.InvariantCulture):"";}
  static void Ring(Queue<object[]> q,object[] row){q.Enqueue(row);while(q.Count>900)q.Dequeue();}
  static double? Rate(long now,long before,double dt){return dt>0&&dt<=5&&now>=before?(double?)((now-before)*8.0/dt/1e6):null;}
  void Append(string type,string line,string header){try{if(!active||sessionId=="")return;string f=Path.Combine(dir,sessionId+"-"+type+".csv");if(!File.Exists(f))File.WriteAllText(f,header+Environment.NewLine);File.AppendAllText(f,line+Environment.NewLine);}catch(Exception ex){message="Запись сеанса: "+ex.Message;}}
  void Counter(object unused){if(disposed||Interlocked.Exchange(ref counterBusy,1)!=0)return;
    try{var r=cfg().Select();long ticks=Stopwatch.GetTimestamp(),ts=MsNow();double? rx=null,tx=null,cap=null;string name=r.Name;
      if(r.Nic!=null){var s=r.Nic.GetIPv4Statistics();long br=s.BytesReceived,bt=s.BytesSent;double dt=(ticks-priorAt)/(double)Stopwatch.Frequency;
        if(priorAt!=0&&priorId==r.Nic.Id){rx=Rate(br,priorRx,dt);tx=Rate(bt,priorTx,dt);}priorRx=br;priorTx=bt;priorAt=ticks;priorId=r.Nic.Id;if(r.Nic.Speed>0)cap=r.Nic.Speed/1e6;}
      else {priorAt=0;priorId=null;}
      lock(gate){adapter=name;capacity=cap;Ring(traffic,new object[]{ts,rx,tx});Append("traffic",ts+","+F(rx)+","+F(tx),"unix_ms,rx_mbps,tx_mbps");}
    }catch{lock(gate){Ring(traffic,new object[]{MsNow(),null,null});}priorAt=0;}finally{Interlocked.Exchange(ref counterBusy,0);}}
  static double? PingOne(string host){if(String.IsNullOrEmpty(host))return null;try{using(var p=new Ping()){var r=p.Send(host,750);return r.Status==IPStatus.Success?(double?)r.RoundtripTime:null;}}catch{return null;}}
  static double? TcpOne(string local){if(String.IsNullOrEmpty(local))return null;try{using(var c=new TcpClient(new IPEndPoint(IPAddress.Parse(local),0))){var sw=Stopwatch.StartNew();var ar=c.BeginConnect("1.1.1.1",443,null,null);using(var wh=ar.AsyncWaitHandle){if(!wh.WaitOne(750))return null;c.EndConnect(ar);}return sw.Elapsed.TotalMilliseconds;}}catch{return null;}}
  async void Probe(object unused){if(disposed||Interlocked.Exchange(ref pingBusy,1)!=0)return;
    try{var r=cfg().Select();long ts=MsNow();bool recording;string game,id;int probeEpoch;lock(gate){recording=active;id=sessionId;if(recording){currentFlow=flows.Snapshot();string newTarget=manualTarget!=""?manualTarget:(currentFlow.found?currentFlow.address:"");if(newTarget!=target){target=newTarget;Append("events",ts+",TARGET_"+target,"unix_ms,event");}if(currentFlow.found)Append("udp",ts+","+currentFlow.pid+","+currentFlow.process.Replace(",","_")+","+currentFlow.endpoint+","+currentFlow.rxPps+","+currentFlow.txPps+","+F(currentFlow.rxKbps)+","+F(currentFlow.txKbps)+","+F(currentFlow.rxGapMs)+","+F(currentFlow.txGapMs),"unix_ms,pid,process,endpoint,rx_pps,tx_pps,rx_kbps,tx_kbps,rx_gap_ms,tx_gap_ms");}game=recording?target:"";var freshRoute=DynamicRouteState.Read(game);if(freshRoute.key!=vpn.key){routeEpoch++;routeProbe.Reset();routeWritten=0;if(recording){Append("events",ts+",ROUTE_CHANGE","unix_ms,event");Append("vpn",ts+","+routeEpoch+","+game+","+freshRoute.gameAdapter.Replace(",","_")+","+(freshRoute.gameVpn?"1":"0")+","+freshRoute.defaultAdapter.Replace(",","_")+","+(freshRoute.defaultVpn?"1":"0")+","+String.Join(";",freshRoute.vpnAdapters).Replace(",","_"),"unix_ms,route_epoch,game_target,game_adapter,game_tun,default_adapter,default_tun,active_tun_adapters");}}vpn=freshRoute;probeEpoch=routeEpoch;if(recording&&!String.IsNullOrEmpty(game)){routeProbe.Start(game,false);var rv=routeProbe.Snapshot();if(rv.address==game&&!rv.busy&&rv.at!=routeWritten&&rv.hops.Length>0){routeWritten=rv.at;foreach(var hop in rv.hops)Append("route",rv.at+","+rv.address+","+hop.ttl+","+hop.address+","+F(hop.ms)+","+hop.status+","+rv.adapter.Replace(",","_"),"unix_ms,target,ttl,hop,elapsed_ms,status,adapter");}}if(recording&&!String.IsNullOrEmpty(telemetryFile)){var fresh=GameTelemetry.Read(telemetryFile,(long)(started.Value-new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc)).TotalMilliseconds,ts,currentFlow.process,currentFlow.endpoint);if(fresh!=null&&fresh.unix_ms>telemetryWritten){telemetry=fresh;telemetryWritten=fresh.unix_ms;sessionGraph.AddTelemetry(fresh);Append("game-telemetry",GameTelemetry.Row(fresh)+",csv",GameTelemetry.Header+",source");}}}bool refAttempt=recording,gameAttempt=recording&&!String.IsNullOrEmpty(game);
      var lan=Task.Run(()=>PingOne(r.Gateway));var reference=Task.Run(()=>refAttempt?TcpOne(r.Local):null);var server=Task.Run(()=>gameAttempt?PingOne(game):null);
      await Task.WhenAll(lan,reference,server).ConfigureAwait(false);
      lock(gate){if(disposed)return;Ring(pings,new object[]{ts,lan.Result,reference.Result,server.Result,refAttempt,gameAttempt,game,probeEpoch});if(active&&sessionId==id&&recording){var routeView=routeProbe.Snapshot();bool trusted=gameAttempt&&!(routeView.address==game&&routeView.suspicious)&&!(vpn.gameVpn&&server.Result==0);sessionGraph.Probe(ts,lan.Result,reference.Result,trusted?server.Result:null,trusted,probeEpoch,currentFlow);Append("latency",ts+","+F(lan.Result)+","+F(reference.Result)+","+F(server.Result)+","+(gameAttempt?"1":"0")+","+game+","+probeEpoch,"unix_ms,gateway_icmp_ms,reference_tcp_ms,game_icmp_ms,game_attempted,game_target,route_epoch");}}
    }catch{}finally{Interlocked.Exchange(ref pingBusy,0);}}
  public void Toggle(string value){lock(gate){if(active){Append("events",MsNow()+",STOP","unix_ms,event");active=false;sessionGraph.Stop(MsNow());flows.Stop();routeProbe.Stop();message="Сеанс сохранён: "+sessionId;return;}
      string s=(value??"").Trim();IPAddress ip;if(s!=""&&(!IPAddress.TryParse(s,out ip)||ip.AddressFamily!=AddressFamily.InterNetwork||IPAddress.IsLoopback(ip)||ip.Equals(IPAddress.Any)||ip.Equals(IPAddress.Broadcast))){message="Введите IPv4 игрового узла или оставьте поле пустым.";return;}
      manualTarget=s;target=s;sessionId="game-"+DateTime.Now.ToString("yyyyMMdd-HHmmssfff");started=DateTime.UtcNow;active=true;markers.Clear();sessionGraph.Start(MsNow());routeProbe.Reset();vpn=new DynamicRouteState();routeEpoch++;routeWritten=0;telemetryWritten=0;telemetry=null;flows.Start();message="Сеанс начат. Переключись в игру для автоопределения UDP.";Append("events",MsNow()+",START","unix_ms,event");try{File.WriteAllText(Path.Combine(dir,sessionId+"-target.txt"),"reference=1.1.1.1:443"+Environment.NewLine+"game_icmp="+target+Environment.NewLine);}catch{}
    }}
  public void RepeatRoute(){lock(gate){if(active&&target!="")routeProbe.Start(target,true);else message="Сначала запусти сеанс и дождись обнаружения игрового узла.";}} public void SetTelemetryFile(string value){lock(gate){telemetryFile=value??"";message=telemetryFile==""?"Импорт CSV отключён.":"Источник игровой телеметрии подключён.";}} public void Mark(){lock(gate){if(!active){message="Для отметки сначала запустите сеанс.";return;}string s=DateTime.Now.ToString("HH:mm:ss");markers.Add(s);if(markers.Count>50)markers.RemoveAt(0);Append("events",MsNow()+",LAG","unix_ms,event");message="Отмечен лаг в "+s;}}
  public string Snapshot(){lock(gate){var ser=new JavaScriptSerializer();ser.MaxJsonLength=8000000;return ser.Serialize(new {now=MsNow(),traffic=traffic.Skip(Math.Max(0,traffic.Count-180)).ToArray(),pings=pings.Skip(Math.Max(0,pings.Count-180)).ToArray(),capacity=capacity,adapter=adapter,active=active,target=target,manualTarget=manualTarget,flow=active?currentFlow:flows.Snapshot(),route=routeProbe.Snapshot(),vpn=vpn,routeEpoch=routeEpoch,sessionGraph=sessionGraph.Snapshot(),telemetry=telemetry,telemetryFile=String.IsNullOrEmpty(telemetryFile)?"":Path.GetFileName(telemetryFile),session=sessionId,elapsed=started.HasValue?(int)(DateTime.UtcNow-started.Value).TotalSeconds:0,message=message,markers=markers.ToArray()});}}
  public void Dispose(){disposed=true;counterTimer.Dispose();pingTimer.Dispose();flows.Dispose();routeProbe.Dispose();lock(gate){if(active){Append("events",MsNow()+",STOP","unix_ms,event");sessionGraph.Stop(MsNow());active=false;}}}
  public static void SelfTest(){if(Rate(125000000,0,1)!=1000||Rate(0,12,1)!=null||Rate(10,0,10)!=null)throw new Exception("Traffic rate test failed");Console.WriteLine("Traffic rate / reset / sleep tests PASS");}
}
