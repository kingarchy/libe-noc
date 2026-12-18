using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;

internal sealed class GameFlowSampler:IDisposable {
  // Windows emits only socket metadata. No game memory, packet payloads or injected probes.
  internal sealed class View {
    public string state="",process="",address="",endpoint="";
    public int pid,rxPps,txPps; public double rxKbps,txKbps,rxGapMs,txGapMs;
    public bool admin,found;
  }
  sealed class Bucket {public long sec;public int rx,tx,rb,tb;public double rg,tg;}
  sealed class Flow {
    public int pid,port;public string address,name;
    public long last;public double lastRx=-1,lastTx=-1;
    public Queue<Bucket> history=new Queue<Bucket>();
  }
  readonly object gate=new object();readonly Dictionary<string,Flow> flows=new Dictionary<string,Flow>();
  readonly Dictionary<int,string> allowed=new Dictionary<int,string>();
  readonly int self=Process.GetCurrentProcess().Id;
  readonly bool admin;string state="";string chosen="";volatile bool stop;
  Thread thread;Timer focus;ulong session;IntPtr props=IntPtr.Zero;string sessionName;
  readonly RecordCallback cb;
  long epoch=Stopwatch.GetTimestamp(), epochFileTime=DateTime.UtcNow.ToFileTimeUtc();
  double Now(){return (Stopwatch.GetTimestamp()-epoch)*1000.0/Stopwatch.Frequency;}
  public GameFlowSampler(){cb=OnRecord;try{admin=new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);}catch{}state=admin?"Готово к отслеживанию":"Для автоопределения запусти LIBE NOC от администратора";}
  public void Start(){lock(gate){if(!admin||thread!=null)return;stop=false;flows.Clear();allowed.Clear();chosen="";epoch=Stopwatch.GetTimestamp();epochFileTime=DateTime.UtcNow.ToFileTimeUtc();state="Ожидание UDP-трафика активной игры";focus=new Timer(Focus,null,0,500);sessionName="LibeNocFlow-"+Guid.NewGuid().ToString("N");thread=new Thread(Run){IsBackground=true,Name="LIBE NOC network metadata"};thread.Start();}}
  void Focus(object o){if(stop)return;try{uint p;GetWindowThreadProcessId(GetForegroundWindow(),out p);if(p==0||p==self)return;using(var proc=Process.GetProcessById((int)p)){string name=proc.ProcessName;if(name=="explorer"||name=="dwm"||name=="SearchHost"||name=="StartMenuExperienceHost"||name=="msedgewebview2"||name=="LIBE-NOC")return;lock(gate){if(allowed.Count>32)allowed.Clear();allowed[(int)p]=name;}}}catch{}}
  static bool Decode(int id,byte[] d,out int pid,out int size,out string addr,out int port,out bool send){
    pid=size=port=0;addr="";send=id==42||id==58;if(id!=42&&id!=43&&id!=58&&id!=59)return false;
    bool ipv6=id==58||id==59;int n=ipv6?16:4,offset=8;
    if(d==null||d.Length<offset+2*n+4)return false;
    pid=BitConverter.ToInt32(d,0);size=BitConverter.ToInt32(d,4);
    if(pid<=0||size<=0||size>10000000)return false;
    var a=new byte[n];Array.Copy(d,offset+(send?0:n),a,0,n);var ip=new IPAddress(a);
    int q=offset+2*n+(send?0:2);port=(d[q]<<8)|d[q+1];
    if(port==0||port==53||port==67||port==68||port==5353||IPAddress.IsLoopback(ip)||ip.Equals(IPAddress.Any)||ip.Equals(IPAddress.IPv6Any)||ip.IsIPv6Multicast||(!ipv6&&(a[0]>=224||a[0]==0||a[0]==255)))return false;
    addr=ip.ToString();return true;
  }
  void OnRecord(IntPtr rec){try{
    if(stop||rec==IntPtr.Zero)return;int id=(ushort)Marshal.ReadInt16(rec,40);
    if(id!=42&&id!=43&&id!=58&&id!=59)return;
    int len=(ushort)Marshal.ReadInt16(rec,86);IntPtr data=Marshal.ReadIntPtr(rec,96);if(data==IntPtr.Zero||len<20||len>256)return;
    int pid=Marshal.ReadInt32(data,0);lock(gate){if(!allowed.ContainsKey(pid))return;}
    byte[] buf=new byte[len];Marshal.Copy(data,buf,0,len);int sz,port;bool tx;string a;
    double at=(Marshal.ReadInt64(rec,16)-epochFileTime)/10000.0; if(at<0||Math.Abs(at-Now())>10000)return; if(Decode(id,buf,out pid,out sz,out a,out port,out tx))Add(pid,a,port,tx,sz,at);
  }catch{}}
  void Add(int pid,string address,int port,bool tx,int size,double at){
    lock(gate){string name;if(!allowed.TryGetValue(pid,out name))return;long sec=(long)(at/1000);string k=pid+"|"+address+"|"+port;Flow f;
      if(!flows.TryGetValue(k,out f)){if(flows.Count>=512)return;f=new Flow{pid=pid,port=port,address=address,name=name};flows[k]=f;}
      f.last=sec;Bucket b=f.history.LastOrDefault();if(b==null||b.sec!=sec){b=new Bucket{sec=sec};f.history.Enqueue(b);}
      if(tx){b.tx++;b.tb+=size;if(f.lastTx>=0)b.tg=Math.Max(b.tg,at-f.lastTx);f.lastTx=at;}
      else {b.rx++;b.rb+=size;if(f.lastRx>=0)b.rg=Math.Max(b.rg,at-f.lastRx);f.lastRx=at;}
      while(f.history.Count>12)f.history.Dequeue();
    }}
  public View Snapshot(){lock(gate){return Select((long)(Now()/1000));}}
  View Select(long sec){
    var v=new View{admin=admin,state=state};
    foreach(var k in flows.Where(x=>sec-x.Value.last>12).Select(x=>x.Key).ToArray())flows.Remove(k);
    Func<Flow,int> score=f=>{var b=f.history.Where(x=>x.sec>=sec-5);return Math.Min(b.Sum(x=>x.rx),b.Sum(x=>x.tx));};
    var best=flows.OrderByDescending(x=>score(x.Value)).FirstOrDefault();Flow current;
    bool keep=flows.TryGetValue(chosen,out current)&&score(current)>=8;
    if(best.Value!=null&&score(best.Value)>=12&&(!keep||(best.Key!=chosen&&score(best.Value)>score(current)*2))){chosen=best.Key;current=best.Value;keep=true;}
    if(!keep){chosen="";return v;}
    var w=current.history.Where(x=>x.sec>=sec-3&&x.sec<sec).ToArray();
    v.found=true;v.process=current.name;v.pid=current.pid;v.address=current.address;v.endpoint=(current.address.Contains(":")?"["+current.address+"]":current.address)+":"+current.port;
    v.state="Активный UDP-узел (кандидат)";v.rxPps=w.Sum(x=>x.rx)/3;v.txPps=w.Sum(x=>x.tx)/3;v.rxKbps=w.Sum(x=>(double)x.rb)*8/3000;v.txKbps=w.Sum(x=>(double)x.tb)*8/3000;
    v.rxGapMs=w.Length==0?0:w.Max(x=>x.rg);v.txGapMs=w.Length==0?0:w.Max(x=>x.tg);return v;
  }
  void Run(){
    IntPtr logger=IntPtr.Zero,log=IntPtr.Zero;ulong trace=ulong.MaxValue;uint status=0;
    try{
      // x64 EVENT_TRACE_PROPERTIES (120 bytes) and EVENT_TRACE_LOGFILEW (448 bytes).
      if(IntPtr.Size!=8)throw new Exception("Требуется x64");
      int bytes=120+2048;IntPtr p=Marshal.AllocHGlobal(bytes);for(int i=0;i<bytes;i++)Marshal.WriteByte(p,i,0);
      Marshal.WriteInt32(p,0,bytes);Marshal.WriteInt32(p,40,1);Marshal.WriteInt32(p,44,0x20000);
      Marshal.WriteInt32(p,48,64);Marshal.WriteInt32(p,52,4);Marshal.WriteInt32(p,56,16);Marshal.WriteInt32(p,64,0x100);Marshal.WriteInt32(p,68,1);Marshal.WriteInt32(p,116,120);
      byte[] name=Encoding.Unicode.GetBytes(sessionName+"\0");Marshal.Copy(name,0,IntPtr.Add(p,120),name.Length);
      lock(gate){props=p;if(stop)return;status=StartTrace(out session,sessionName,p);if(status!=0){session=0;throw new Exception("StartTrace: "+status);}}
      Guid provider=new Guid("7DD42A49-5329-4832-8DFD-43D979153A88");status=EnableTraceEx2(session,ref provider,1,4,0x30,0,0,IntPtr.Zero);if(status!=0)throw new Exception("EnableTrace: "+status);
      logger=Marshal.StringToHGlobalUni(sessionName);log=Marshal.AllocHGlobal(448);for(int i=0;i<448;i++)Marshal.WriteByte(log,i,0);
      Marshal.WriteIntPtr(log,8,logger);Marshal.WriteInt32(log,28,0x10000100); // REAL_TIME + EVENT_RECORD
      Marshal.WriteIntPtr(log,424,Marshal.GetFunctionPointerForDelegate(cb));
      trace=OpenTrace(log);if(trace==ulong.MaxValue)throw new Exception("OpenTrace: "+Marshal.GetLastWin32Error());
      lock(gate){state="Ожидание UDP-трафика активного приложения";}
      if(!stop){status=ProcessTrace(new[]{trace},1,IntPtr.Zero,IntPtr.Zero);if(status!=0&&!stop)throw new Exception("ProcessTrace: "+status);}
    }catch(Exception e){lock(gate){state="Автоопределение недоступно: "+e.Message;}}
    finally{if(trace!=ulong.MaxValue)CloseTrace(trace);lock(gate){if(session!=0&&props!=IntPtr.Zero){ControlTrace(session,sessionName,props,1);session=0;}if(props!=IntPtr.Zero){Marshal.FreeHGlobal(props);props=IntPtr.Zero;}if(focus!=null){focus.Dispose();focus=null;}}if(log!=IntPtr.Zero)Marshal.FreeHGlobal(log);if(logger!=IntPtr.Zero)Marshal.FreeHGlobal(logger);}
  }
  public void Stop(){Thread t;lock(gate){stop=true;t=thread;if(focus!=null){focus.Dispose();focus=null;}if(session!=0&&props!=IntPtr.Zero){ControlTrace(session,sessionName,props,1);session=0;}}if(t!=null)t.Join(2000);lock(gate){if(t==null||!t.IsAlive){thread=null;flows.Clear();allowed.Clear();chosen="";state=admin?"Готово к отслеживанию":"Для автоопределения запусти LIBE NOC от администратора";}}}
  public void Dispose(){Stop();}
  [UnmanagedFunctionPointer(CallingConvention.Winapi)]delegate void RecordCallback(IntPtr record);
  [DllImport("advapi32.dll",CharSet=CharSet.Unicode,EntryPoint="StartTraceW")]static extern uint StartTrace(out ulong h,string name,IntPtr p);
  [DllImport("advapi32.dll",CharSet=CharSet.Unicode,EntryPoint="ControlTraceW")]static extern uint ControlTrace(ulong h,string name,IntPtr p,uint code);
  [DllImport("advapi32.dll")]static extern uint EnableTraceEx2(ulong h,ref Guid provider,uint control,byte level,ulong any,ulong all,uint timeout,IntPtr param);
  [DllImport("advapi32.dll",EntryPoint="OpenTraceW",SetLastError=true)]static extern ulong OpenTrace(IntPtr log);
  [DllImport("advapi32.dll")]static extern uint ProcessTrace(ulong[] handles,uint count,IntPtr start,IntPtr end);
  [DllImport("advapi32.dll")]static extern uint CloseTrace(ulong handle);
  [DllImport("user32.dll")]static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr window,out uint pid);
  public static void SelfTest(){
    int p,s,port;string addr;bool send;byte[] b=new byte[24];Array.Copy(BitConverter.GetBytes(42),0,b,0,4);Array.Copy(BitConverter.GetBytes(120),0,b,4,4);b[8]=192;b[9]=0;b[10]=2;b[11]=10;b[12]=10;b[15]=2;b[16]=0x69;b[17]=0x87;b[18]=0xc0;b[19]=0x01;
    if(!Decode(42,b,out p,out s,out addr,out port,out send)||p!=42||addr!="192.0.2.10"||port!=27015||!send)throw new Exception("UDP decode test failed");
    using(var g=new GameFlowSampler()){g.allowed[42]="test-game";g.allowed[43]="browser";for(int i=0;i<80;i++){g.Add(42,"192.0.2.10",27015,true,120,i*35);g.Add(42,"192.0.2.10",27015,false,100,i*35);g.Add(43,"192.0.2.11",443,true,50,i*35);}var v=g.Select(3);if(!v.found||v.process!="test-game"||v.endpoint!="192.0.2.10:27015"||v.rxPps<20||g.Select(20).found)throw new Exception("UDP flow selection test failed");}
    Console.WriteLine("UDP metadata decoding / candidate / expiry tests PASS");
  }
}
