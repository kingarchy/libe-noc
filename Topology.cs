using System;
using System.Collections.Generic;
using System.Linq;

internal static class Topology {
 public sealed class Link {
  public string from,to,source,state,reason;
  public int score,count;
  public long last;
  public bool current;
  public List<long> history=new List<long>();
 }
 // Newest observation first. Scores express evidence strength, never packet delivery probabilities.
 public static Link[] Build(IEnumerable<Observation> rows,long now){
  var latest=new HashSet<string>();
  var links=new Dictionary<string,Link>();
  foreach(var r in rows){
   string source=r.source??"ICMP";
   bool neighbor=source=="ARP"||source=="NDP";
   bool recent=latest.Add(source+"|"+r.text)&&now-r.time<=(neighbor?150000:600000);
   var prev=new[]{"LOCAL"};int last=0;
   foreach(var group in r.hops.Where(h=>h.address!="*").GroupBy(h=>h.ttl).OrderBy(g=>g.Key)){
    var ips=group.Select(h=>h.address).Distinct().ToArray();
    foreach(string a in prev)foreach(string b in ips){
     if(a==b)continue;
     string id=source+"|"+a+">"+b;
     Link l;
     if(!links.TryGetValue(id,out l)){
      l=new Link{from=a,to=b,source=source,last=r.time};links.Add(id,l);
     }
     l.count++;if(l.history.Count<32)l.history.Add(r.time);
     if(l.count>1&&(!recent||l.current))continue;
     l.current=recent;
     string status=group.First(h=>h.address==b).status??"";
     bool gap=group.Key-last>1,multi=prev.Length>1||ips.Length>1;
     l.state="Предполагаемая";l.score=multi?35:55;l.reason=multi?"ECMP / несколько ответов":"Смежные TTL";
     if(gap){l.state="Неизвестная";l.score=10;l.reason="Пропуск TTL";}
     if(neighbor){
      l.reason=status;l.score=status.StartsWith("Reachable")?95:status.StartsWith("Permanent")?70:status.StartsWith("Stale")?40:15;
      l.state=l.score==95?"Подтверждённая":l.score<30?"Неизвестная":"Предполагаемая";
     }
     if(source=="ETW"){l.score=95;l.state="Подтверждённая";l.reason="Двусторонний UDP, логическая связь";}
     if(source=="Gateway"){l.score=60;l.reason="Настроенный шлюз";}
    }
    prev=ips;last=group.Key;
   }
  }
  foreach(var l in links.Values){
   if(!l.current){l.state="Историческая";l.score=Math.Min(25,l.score);}
   else if(l.source=="ICMP"&&l.score>=35)l.score+=Math.Min(10,2*(l.count-1));
  }
  return links.Values.ToArray();
 }
}
