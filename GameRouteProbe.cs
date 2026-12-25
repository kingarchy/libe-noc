using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

internal sealed class GameRouteProbe:IDisposable {
  public sealed class Hop {public int ttl;public string address,status;public double? ms;}
  public sealed class Result {public string address="",adapter="",adapterType="",state="Ожидание игрового узла",warning="";public bool busy,completed,suspicious;public long at;public Hop[] hops=new Hop[0];}
  readonly object gate=new object();Result result=new Result();CancellationTokenSource cancel;bool disposed;long lastStart;
  static long Now(){return (long)(DateTime.UtcNow-new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc)).TotalMilliseconds;}
  [DllImport("iphlpapi.dll")] static extern uint GetBestInterface(uint address,out uint index);
  [DllImport("iphlpapi.dll")] static extern uint GetBestInterfaceEx(byte[] address,out uint index);
  internal static NetworkInterface BestAdapter(IPAddress ip){
    try{uint idx,code;if(ip.AddressFamily==AddressFamily.InterNetwork){code=GetBestInterface(BitConverter.ToUInt32(ip.GetAddressBytes(),0),out idx);}
      else{var a=new IPEndPoint(ip,0).Serialize();var b=new byte[a.Size];for(int i=0;i<b.Length;i++)b[i]=a[i];code=GetBestInterfaceEx(b,out idx);}if(code!=0)return null;
      foreach(var n in NetworkInterface.GetAllNetworkInterfaces())try{var p=n.GetIPProperties();int? i=ip.AddressFamily==AddressFamily.InterNetwork?(int?)p.GetIPv4Properties().Index:p.GetIPv6Properties().Index;if(i==idx)return n;}catch{}
    }catch{}return null;
  }
  // Apply the same TTL=1 heuristic to native and IPv4-mapped addresses.
  static bool Public(IPAddress ip){
    if(ip.IsIPv4MappedToIPv6)ip=ip.MapToIPv4();
    if(IPAddress.IsLoopback(ip))return false;
    var b=ip.GetAddressBytes();
    if(ip.AddressFamily==AddressFamily.InterNetworkV6)
      return !ip.Equals(IPAddress.IPv6Any) && !ip.IsIPv6Multicast &&
        !ip.IsIPv6LinkLocal && !ip.IsIPv6SiteLocal && (b[0]&0xfe)!=0xfc;
    return b[0]>0 && b[0]<224 && b[0]!=10 &&
      !(b[0]==169 && b[1]==254) && !(b[0]==192 && b[1]==168) &&
      !(b[0]==172 && b[1]>=16 && b[1]<=31) && !(b[0]==100 && b[1]>=64 && b[1]<=127);
  }
  public Result Snapshot(){lock(gate){var s=result;return new Result{address=s.address,adapter=s.adapter,adapterType=s.adapterType,state=s.state,warning=s.warning,busy=s.busy,completed=s.completed,suspicious=s.suspicious,at=s.at,hops=s.hops.ToArray()};}}
  public void Start(string target,bool force){IPAddress ip;if(!IPAddress.TryParse(target,out ip)||IPAddress.IsLoopback(ip))return;
    Result current;CancellationTokenSource local;lock(gate){if(disposed)return;if(!force&&result.address==target&&Now()-result.at<90000)return;if(result.busy&&result.address==target)return;if(!force&&Now()-lastStart<15000)return;if(cancel!=null)cancel.Cancel();
      cancel=new CancellationTokenSource();local=cancel;lastStart=Now();result=current=new Result{address=target,busy=true,state="Трассировка ICMP (не UDP-маршрут)",at=Now()};}
    Task.Run(()=>Trace(ip,current,local.Token));
  }
  internal Func<int,Hop> TestReply;
  public static volatile int Limit=32,Tries=2; public Action<Result> Finished;
  void Trace(IPAddress ip,Result r,CancellationToken token){
    var hops=new List<Hop>();
    try{var adapter=BestAdapter(ip);lock(gate){if(result!=r)return;if(adapter!=null){r.adapter=adapter.Name;r.adapterType=adapter.NetworkInterfaceType.ToString();}else r.adapter="Не определён";}
      int limit=Limit,count=Tries,timeout=600;var seen=new HashSet<string>();bool end=false;
      for(int ttl=1;ttl<=limit&&!token.IsCancellationRequested;ttl++){
        for(int i=0;i<count;i++){if(token.WaitHandle.WaitOne(180))return;
        var row=new Hop{ttl=ttl,address="*",status="Нет ответа"};
        if(TestReply!=null){row=TestReply(ttl);end|=row.status=="Достигнут";}else try{using(var ping=new Ping()){var sw=Stopwatch.StartNew();var reply=ping.Send(ip,timeout,new byte[24],new PingOptions(ttl,false));if(reply.Status==IPStatus.Success||reply.Status==IPStatus.TtlExpired||reply.Status==IPStatus.TtlReassemblyTimeExceeded){row.address=reply.Address==null?"*":reply.Address.ToString();row.ms=Math.Round(sw.Elapsed.TotalMilliseconds,1);row.status=reply.Status==IPStatus.Success?"Достигнут":"TTL";timeout=Math.Min(1500,Math.Max(350,(int)row.ms.Value*4));end|=reply.Status==IPStatus.Success;}else if(reply.Status!=IPStatus.TimedOut){row.status=reply.Status.ToString();}else timeout=Math.Min(1500,timeout+150);}}catch(Exception ex){row.status=ex.GetType().Name;lock(gate)r.warning=ex.Message;}
        if(seen.Contains(row.address))row.status+=" · повтор";
        lock(gate){if(result!=r||token.IsCancellationRequested)return;hops.Add(row);r.hops=hops.ToArray();if(end&&i==count-1){r.completed=true;if(ttl==1&&Public(ip)){r.suspicious=true;r.warning="Внешний адрес ответил при TTL=1: возможно, VPN/TUN или локальный ICMP-ответ. Это не подтверждённая сквозная задержка.";}break;}
          }}
        if(end)break;foreach(var h in hops.Where(h=>h.ttl==ttl&&h.address!="*"))seen.Add(h.address);
      }
    }catch(Exception ex){lock(gate){if(result==r)r.warning=ex.Message;}}
    finally{lock(gate){if(result==r){r.busy=false;r.state=token.IsCancellationRequested?"Остановлено":r.completed?"ICMP-маршрут получен":"ICMP-маршрут неполный";r.at=Now();}}if(!token.IsCancellationRequested&&r.hops.Length>0&&Finished!=null)Finished(r);}
  }
  public void Stop(){lock(gate){if(cancel!=null)cancel.Cancel();}}
  public void Reset(){lock(gate){if(cancel!=null)cancel.Cancel();result=new Result();lastStart=0;}}
  public void Dispose(){lock(gate){disposed=true;if(cancel!=null)cancel.Cancel();}}
  public static void SelfTest(){
    foreach(var address in new[]{"169.253.255.255","169.255.0.0","1.1.1.1","::ffff:1.1.1.1","2606:4700:4700::1111"})
      if(!Public(IPAddress.Parse(address)))throw new Exception("Missing TTL=1 warning for "+address);
    foreach(var address in new[]{
      "169.254.0.0","169.254.255.255","192.168.1.1","::ffff:192.168.1.1","::ffff:169.254.1.1",
      "100.64.0.1","0.0.0.0","224.0.0.1","255.255.255.255","::","ff02::1","fe80::1","fd00::1"})
      if(Public(IPAddress.Parse(address)))throw new Exception("Unexpected TTL=1 warning for "+address);
    var n=BestAdapter(IPAddress.Parse("1.1.1.1"));
    Console.WriteLine("Route metadata PASS, Windows adapter: "+(n==null?"unavailable":n.Name));
  }
}
