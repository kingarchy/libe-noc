using System;
using System.IO;
using System.Linq;
internal static class IntelligenceTests {
 static void Check(bool ok,string info){if(!ok)throw new Exception(info);}
 static Observation Edge(string source,string state,int ttl,long time){
  return new Observation{source=source,time=time,text="192.0.2.1",hops=new[]{new GameRouteProbe.Hop{address="192.0.2.1",status=state,ttl=ttl}}};
 }
 public static void Run(bool live){
  UiPreferences.SelfTest();
  long now=Blackbox.Now();
  var links=Topology.Build(new[]{Edge("ARP","Reachable",1,now),Edge("NDP","Stale",1,now-200000),Edge("ICMP","TTL",3,now),Edge("ICMP","TTL",3,now-1000),Edge("Gateway","Gateway",1,now)},now);
  Check(links.Select(l=>l.state).Distinct().Count()==4&&links.Single(l=>l.source=="ICMP").count==2,"Evidence aggregation");
  Check(!new[]{"127.0.0.1","10.0.0.1","192.168.0.1","100.64.1.1","::1","fe80::1","fd00::1","2001:db8::1","203.0.113.1"}.Any(PrefixLookup.Eligible)&&PrefixLookup.Eligible("2606:4700:4700::1111"),"Public IP filter");
  if(live){
   var rows=NeighborTable.Read();
   Console.WriteLine("Neighbor table ARP="+rows.Count(e=>e.source=="ARP")+" NDP="+rows.Count(e=>e.source=="NDP"));
   var result=PrefixLookup.Lookup("1.1.1.1");
   Check(result.Contains("AS13335")&&result.Contains("1.1.1.0/24"),"BGP origin");Console.WriteLine(result);
  }
  using(var trace=new GameRouteProbe()){
   foreach(string target in new[]{"169.253.255.255","169.254.0.1","::ffff:192.168.1.1"}){
    trace.TestReply=i=>new GameRouteProbe.Hop{ttl=i,address=target,status="Достигнут"};
    trace.Start(target,true);
    Check(System.Threading.SpinWait.SpinUntil(()=>!trace.Snapshot().busy,3000),"TTL=1 timeout");
    var result=trace.Snapshot();
    bool expected=target=="169.253.255.255";
    Check(result.completed && result.suspicious==expected && (!String.IsNullOrEmpty(result.warning))==expected,
      "TTL=1 warning for "+target);
   }
   trace.TestReply=i=>new GameRouteProbe.Hop{ttl=i,address=i<=6?"*":"2001:db8::1",status=i<=6?"Нет ответа":"Достигнут"};
   trace.Start("2001:db8::1",true);
   Check(System.Threading.SpinWait.SpinUntil(()=>!trace.Snapshot().busy,8000)&&trace.Snapshot().completed&&trace.Snapshot().hops.Length==14,"Silent hops");
   trace.Start("192.0.2.1",true);trace.Stop();
   Check(System.Threading.SpinWait.SpinUntil(()=>!trace.Snapshot().busy,2000)&&!trace.Snapshot().completed,"Cancel");
  }
  Console.WriteLine("Evidence, address filtering, silent hops and cancellation PASS");
  string dir=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString());
  using(var a=new Intelligence(dir,false)){
   foreach(string ip in new[]{"192.0.2.1","192.0.2.2"})
    a.Route(new GameRouteProbe.Result{address="203.0.113.1",hops=new[]{new GameRouteProbe.Hop{ttl=1,address="*"},new GameRouteProbe.Hop{ttl=2,address=ip}}});
   var d=new Detective(a.log);
   for(int i=0;i<10;i++)d.Sample("test",10,"LAN");
   d.Sample("test",110,"LAN");d.Sample("test",null,"LAN");
   if(a.log.Read().Count(x=>x.kind=="Detective")!=3)throw new Exception("Detective");
   a.Configure(32,2,14);
  }
  using(var b=new Intelligence(dir,false)){
   if(b.log.days!=14||b.log.Read().Length!=5||!b.Snapshot().Contains("192.0.2.2"))throw new Exception("Replay");
   var conf=new NocConfig.Route{Name="A",Gateway="192.0.2.1"};
   b.Measure(conf,new DynamicRouteState(),"","",null,1,null,null,false);
   conf.Name="B";conf.Gateway="192.0.2.2";
   b.Measure(conf,new DynamicRouteState{vpnDetected=true},"","",null,null,null,null,false);
   Check(b.log.Read().Any(x=>x.kind=="Detective"&&x.text.Contains("VPN True")),"Network transition");
   for(int i=0;i<4250;i++)b.Note("Test","test");
   if(b.log.Read().Length!=4096||new Blackbox(dir).Read().Length!=4096)throw new Exception("Ring");
  }
  File.Delete(Path.Combine(dir,"neighbors-v1.jsonl"));
  File.Delete(Path.Combine(dir,"topology-v1.jsonl"));File.Delete(Path.Combine(dir,"blackbox-v1.jsonl"));File.Delete(Path.Combine(dir,"intelligence.ini"));Directory.Delete(dir);
  Console.WriteLine("Intelligence PASS");
 }
}
