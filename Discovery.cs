using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

internal static class NeighborTable {
 [DllImport("iphlpapi.dll")] static extern uint GetIpNetTable2(ushort family,out IntPtr table);
 [DllImport("iphlpapi.dll")] static extern void FreeMibTable(IntPtr table);
 // MIB_IPNET_ROW2, Windows x64. SOCKADDR_INET is followed by index and aligned LUID.
 [StructLayout(LayoutKind.Explicit,Size=88)]
 struct Row {
  [FieldOffset(0)] public ushort family;
  [FieldOffset(24)] public uint zone;
  [FieldOffset(28)] public uint index;
  [FieldOffset(76)] public int state;
 }
 public static Observation[] Read(){
  IntPtr table;
  uint rc=GetIpNetTable2(0,out table);
  if(rc==232)return new Observation[0];
  if(rc!=0)throw new System.ComponentModel.Win32Exception((int)rc);
  try{
   var result=new List<Observation>();
   var states=new[]{"Unreachable","Incomplete","Probe","Delay","Stale","Reachable","Permanent"};
   int count=Marshal.ReadInt32(table);
   for(int i=0;i<count;i++){
    var ptr=IntPtr.Add(table,8+i*Marshal.SizeOf(typeof(Row)));
    var row=(Row)Marshal.PtrToStructure(ptr,typeof(Row));
    if((row.family!=2&&row.family!=23)||row.state<0||row.state>=states.Length)continue;
    bool v6=row.family==23;
    var bytes=new byte[v6?16:4];
    Marshal.Copy(IntPtr.Add(ptr,v6?8:4),bytes,0,bytes.Length);
    var ip=new IPAddress(bytes);
    if(IPAddress.IsLoopback(ip)||ip.IsIPv6Multicast||ip.Equals(IPAddress.Any)||ip.Equals(IPAddress.IPv6Any)||(!v6&&(bytes[0]>=224||bytes[3]==255)))continue;
    if(ip.IsIPv6LinkLocal)ip.ScopeId=row.zone==0?row.index:row.zone;
    result.Add(new Observation{source=v6?"NDP":"ARP",kind="Windows",text=ip.ToString(),
     hops=new[]{new GameRouteProbe.Hop{address=ip.ToString(),ttl=1,status=states[row.state]+" · if "+row.index}}});
   }
   return result.GroupBy(r=>r.source).SelectMany(g=>g.OrderByDescending(r=>r.hops[0].status.StartsWith("Reachable")).Take(32)).ToArray();
  }finally{FreeMibTable(table);}
 }
}

internal sealed class PrefixLookup:IDisposable {
 public sealed class Origin { public long asn{get;set;} public string holder{get;set;} }
 public sealed class Prefix {public string resource{get;set;}public bool announced{get;set;}public Origin[] asns{get;set;}}
 public sealed class Reply {public Prefix data{get;set;}}
 readonly Blackbox cache;
 readonly CancellationTokenSource stop=new CancellationTokenSource();
 int busy;
 public volatile bool enabled;
 public volatile string status="";
 public PrefixLookup(string dir){cache=new Blackbox(dir,"origins-v1.jsonl",1024,30);}
 public static bool Eligible(string address){
  IPAddress ip;if(!IPAddress.TryParse(address,out ip)||IPAddress.IsLoopback(ip))return false;
  byte[] b=ip.GetAddressBytes();int a=b[0],n=b[1],c=b[2];
  if(b.Length==16)return (a&224)==32&&!(a==32&&n==1&&c==13&&b[3]==184)&&!(a==63&&n==255);
  return a>0&&a<224&&a!=10&&a!=127&&!(a==100&&n>=64&&n<=127)&&!(a==169&&n==254)&&!(a==172&&n>=16&&n<=31)&&
   !(a==192&&(n==168||n==0||n==88&&c==99))&&!(a==198&&(n==18||n==19||n==51&&c==100))&&!(a==203&&n==0&&c==113);
 }
 public static string Lookup(string address){
  if(!Eligible(address))throw new ArgumentException("Non-public address");
  if(ServicePointManager.SecurityProtocol!=SecurityProtocolType.SystemDefault)ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
  var request=(HttpWebRequest)WebRequest.Create("https://stat.ripe.net/data/prefix-overview/data.json?resource="+Uri.EscapeDataString(address));
  request.Timeout=request.ReadWriteTimeout=6000;request.AllowAutoRedirect=false;
  request.UserAgent="LIBE-NOC/0.10.0";
  using(var response=request.GetResponse())
  using(var reader=new System.IO.StreamReader(response.GetResponseStream())){
   var data=new JavaScriptSerializer{MaxJsonLength=131072}.Deserialize<Reply>(reader.ReadToEnd()).data;
   if(data==null||!data.announced||data.asns==null||data.asns.Length==0)return "Нет анонса в RIPE RIS";
   return data.resource+" · "+string.Join(" / ",data.asns.Take(8).Select(x=>"AS"+x.asn+" "+x.holder));
  }
 }
 public Dictionary<string,Observation> Cached(){return cache.Read().GroupBy(e=>e.text).ToDictionary(g=>g.Key,g=>g.Last());}
 public void Schedule(IEnumerable<string> addresses){
  if(!enabled||Interlocked.Exchange(ref busy,1)!=0)return;
  var token=stop.Token;
  Task.Run(async ()=>{
   try{
    var known=Cached();
    foreach(var ip in addresses.Where(Eligible).Distinct().Where(x=>!known.ContainsKey(x)||Blackbox.Now()-known[x].time>86400000).Take(20)){
     if(!enabled||token.IsCancellationRequested)break;
     try{
      var label=Lookup(ip);
      if(token.IsCancellationRequested)break;
      cache.Record(new Observation{kind="BGP",source="RIPE RIS",text=ip,host=label});status=cache.error;
     }catch(Exception ex){status="RIPEstat · "+ex.Message;break;}
     await Task.Delay(1500,token);
    }
   }catch(OperationCanceledException){}finally{Interlocked.Exchange(ref busy,0);}
  });
 }
 public void Dispose(){enabled=false;stop.Cancel();}
}
