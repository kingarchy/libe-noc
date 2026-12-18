using System;
using System.Collections.Generic;
using System.Linq;

internal sealed class SessionGraph {
  readonly List<object[]> probes=new List<object[]>(),udp=new List<object[]>(),telemetry=new List<object[]>();
  readonly Queue<object[]> recent=new Queue<object[]>();int priorEpoch=-1;
  public long StartMs,EndMs;
  const int MaxRows=7200;
  static void Add(List<object[]> dst,object[] row){dst.Add(row);if(dst.Count>MaxRows)dst.RemoveRange(0,Math.Min(120,dst.Count-MaxRows));}
  public void Start(long ts){probes.Clear();udp.Clear();telemetry.Clear();recent.Clear();priorEpoch=-1;StartMs=ts;EndMs=0;}
  public void Stop(long ts){EndMs=ts;}
  static double? N(object o){if(o==null)return null;return Convert.ToDouble(o);}
  static double?[] Metric(IEnumerable<object[]> rows,int col,int attempt){
    int tried=0,bad=0,n=0;double sum=0;double? prior=null;long last=0;
    foreach(var r in rows){if(!(bool)r[attempt]){prior=null;continue;}tried++;var v=N(r[col]);long t=(long)r[0];if(!v.HasValue){bad++;prior=null;continue;}if(prior.HasValue&&t-last<=3500){sum+=Math.Abs(v.Value-prior.Value);n++;}prior=v;last=t;}
    return new double?[]{n>0?(double?)sum/n:null,tried>0?(double?)100.0*bad/tried:null};
  }
  public void Probe(long ts,double? gateway,double? reference,double? game,bool gameAttempt,int epoch,GameFlowSampler.View flow){
    if(epoch!=priorEpoch){recent.Clear();priorEpoch=epoch;}
    recent.Enqueue(new object[]{ts,gateway,reference,game,true,true,gameAttempt});
    while(recent.Count>30)recent.Dequeue();
    var a=Metric(recent,1,4);var b=Metric(recent,2,5);var c=Metric(recent,3,6);
    Add(probes,new object[]{ts,gateway,reference,game,a[0],b[0],c[0],a[1],b[1],c[1],epoch});
    bool f=flow!=null&&flow.found;
    Add(udp,new object[]{ts,f?(double?)flow.rxPps:null,f?(double?)flow.txPps:null,f?(double?)flow.rxGapMs:null,f?(double?)flow.txGapMs:null,epoch,f?flow.endpoint:""});
  }
  public void AddTelemetry(GameTelemetry.Sample t){if(t!=null)Add(telemetry,new object[]{t.unix_ms,t.rtt,t.rxJitter,t.txJitter,t.rxLoss,t.txLoss,t.rxMiss,t.txMiss});}
  // Keep the entire rolling 2h recording, preserve every channel's extrema when compacting the chart payload.
  static object[][] Compact(List<object[]> rows,int fields,int epochIndex){
    if(rows.Count<=1200)return rows.ToArray();
    int step=(int)Math.Ceiling(rows.Count/120.0);var keep=new SortedSet<int>();
    for(int a=0;a<rows.Count;a+=step){int b=Math.Min(rows.Count,a+step);keep.Add(a);keep.Add(b-1);
      for(int col=1;col<=fields;col++){double? min=null,max=null;int mi=-1,ma=-1;for(int i=a;i<b;i++){double? v=N(rows[i][col]);if(!v.HasValue){if(i>0&&rows[i-1][col]!=null){keep.Add(i-1);keep.Add(i);}continue;}if(!min.HasValue||v<min){min=v;mi=i;}if(!max.HasValue||v>max){max=v;ma=i;}}if(mi>=0)keep.Add(mi);if(ma>=0)keep.Add(ma);}
      if(epochIndex>=0)for(int i=Math.Max(1,a);i<b;i++)if(!Equals(rows[i][epochIndex],rows[i-1][epochIndex])){keep.Add(i-1);keep.Add(i);}
    }return keep.Select(i=>rows[i]).ToArray();
  }
  public object Snapshot(){return new {start=StartMs,end=EndMs,probes=Compact(probes,9,10),udp=Compact(udp,4,5),telemetry=Compact(telemetry,7,-1),probeCount=probes.Count,udpCount=udp.Count,telemetryCount=telemetry.Count};}
  public static void SelfTest(){var s=new SessionGraph();s.Start(1000);s.Probe(1000,1,20,10,true,1,null);s.Probe(2000,1,30,null,true,1,null);var r=s.probes.Last();if((double)r[5]!=10||(double)r[9]!=50)throw new Exception("Session jitter/loss test failed");s.Probe(3000,1,20,5,true,2,null);if(s.probes.Last()[6]!=null||(double)s.probes.Last()[9]!=0)throw new Exception("Route epoch isolation failed");s.Start(4000);if(s.probes.Count!=0||s.udp.Count!=0)throw new Exception("Session isolation failed");Console.WriteLine("Session graph rolling probes / epoch / reset tests PASS");}
}
