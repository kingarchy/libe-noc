using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Collections.Generic;

internal sealed class GameTelemetry {
  // A local, opt-in adapter for sources that explicitly export numeric telemetry.
  // Never infer these numbers from passive UDP packet spacing or ICMP.
  public sealed class Sample {public long unix_ms;public string source="",game="",endpoint="";public double? rtt,rxJitter,txJitter,rxLoss,txLoss,rxMiss,txMiss;}
  public const string Header="unix_ms,game,endpoint,rtt_ms,rx_jitter_ms,tx_jitter_ms,rx_loss_pct,tx_loss_pct,rx_missed_pct,tx_missed_pct";
  static double? N(string s,double max){double x;if(String.IsNullOrWhiteSpace(s))return null;if(!Double.TryParse(s,NumberStyles.Float,CultureInfo.InvariantCulture,out x)||Double.IsNaN(x)||Double.IsInfinity(x)||x<0||x>max)throw new FormatException("Invalid metric");return x;}
  static string S(string s){return (s??"").Replace(",","_").Replace("\r","").Replace("\n","");}
  public static Sample Parse(string line){try{var a=line.Split(',');if(a.Length!=10)return null;long ts;if(!Int64.TryParse(a[0],out ts)||ts<=0||a[1].Length>80||a[2].Length>100)return null;var v=new Sample{unix_ms=ts,source="CSV",game=S(a[1]),endpoint=S(a[2]),rtt=N(a[3],100000),rxJitter=N(a[4],100000),txJitter=N(a[5],100000),rxLoss=N(a[6],100),txLoss=N(a[7],100),rxMiss=N(a[8],100),txMiss=N(a[9],100)};return v.rtt.HasValue||v.rxJitter.HasValue||v.txJitter.HasValue||v.rxLoss.HasValue||v.txLoss.HasValue||v.rxMiss.HasValue||v.txMiss.HasValue?v:null;}catch{return null;}}
  public static Sample Read(string path,long start,long now,string game,string endpoint){if(String.IsNullOrEmpty(path))return null;try{using(var file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)){using(var sr=new StreamReader(file,Encoding.UTF8,true,1024,true)){string head=sr.ReadLine();if(head==null||head.Trim()!=Header)return null;}file.Seek(Math.Max(0,file.Length-65536),SeekOrigin.Begin);using(var reader=new StreamReader(file,Encoding.UTF8,true)){if(file.Position>0)reader.ReadLine();var values=new List<Sample>();while(!reader.EndOfStream){var s=Parse(reader.ReadLine());if(s==null||s.unix_ms<start||s.unix_ms>now+5000||now-s.unix_ms>60000)continue;if(!String.IsNullOrEmpty(game)&&!String.Equals(s.game,game,StringComparison.OrdinalIgnoreCase))continue;if(!String.IsNullOrEmpty(s.endpoint)&&!String.IsNullOrEmpty(endpoint)&&!String.Equals(s.endpoint,endpoint,StringComparison.OrdinalIgnoreCase))continue;values.Add(s);}return values.OrderByDescending(x=>x.unix_ms).FirstOrDefault();}}}catch{return null;}}
  static string F(double? x){return x.HasValue?x.Value.ToString("0.###",CultureInfo.InvariantCulture):"";}
  public static string Row(Sample s){return s.unix_ms+","+S(s.game)+","+S(s.endpoint)+","+F(s.rtt)+","+F(s.rxJitter)+","+F(s.txJitter)+","+F(s.rxLoss)+","+F(s.txLoss)+","+F(s.rxMiss)+","+F(s.txMiss);}
  public static void SelfTest(){var x=Parse("123,cs2,192.0.2.1:27015,133,2,135,0,0,0,5.1");if(x==null||x.rtt!=133||x.txJitter!=135||x.txMiss!=5.1||Parse("123,x,,0,,,101,,,")!=null||Parse("123,x,,NaN,,,,,,")!=null)throw new Exception("Telemetry test failed");Console.WriteLine("Game telemetry validation PASS");}
}
