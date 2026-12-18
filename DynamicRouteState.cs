using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

internal sealed class DynamicRouteState {
  public string state="Определение сети",gameAddress="",gameAdapter="",gameType="",defaultAdapter="",defaultType="",key="";
  public bool gameVpn,defaultVpn,vpnDetected,gameRouteKnown,defaultRouteKnown;
  public string[] vpnAdapters=new string[0];
  internal static bool Tunnel(string name,string description,NetworkInterfaceType type){
    if(type==NetworkInterfaceType.Tunnel)return true;
    string s=((name??"")+" "+(description??"")).ToLowerInvariant();
    string[] tokens={"wintun","wireguard","openvpn","happ","xray","sing-box","singbox","tailscale","zerotier","clash","tunnel","vpn","tap-windows","tap adapter","tun adapter","proton","nordlynx","outline","nekoray","v2ray","mihomo","tun2socks"};
    return tokens.Any(s.Contains);
  }
  static bool Tunnel(NetworkInterface n){return n!=null&&Tunnel(n.Name,n.Description,n.NetworkInterfaceType);}
  static string AdapterKey(NetworkInterface n){
    if(n==null)return "?";try{var p=n.GetIPProperties();var addr=p.UnicastAddresses.Select(x=>x.Address.ToString()).OrderBy(x=>x);var gateways=p.GatewayAddresses.Select(x=>x.Address.ToString()).OrderBy(x=>x);return n.Id+"|"+n.OperationalStatus+"|"+String.Join(";",addr)+"|"+String.Join(";",gateways);}catch{return n.Id;}
  }
  public static DynamicRouteState Read(string game){
    var r=new DynamicRouteState{gameAddress=game??""};try{
      NetworkInterface g=null;IPAddress ip;if(IPAddress.TryParse(game,out ip))g=GameRouteProbe.BestAdapter(ip);
      var d=GameRouteProbe.BestAdapter(IPAddress.Parse("1.1.1.1"));
      var all=NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up&&n.NetworkInterfaceType!=NetworkInterfaceType.Loopback&&Tunnel(n)).OrderBy(n=>n.Id).ToArray();
      r.gameRouteKnown=g!=null;r.defaultRouteKnown=d!=null;
      r.gameAdapter=g==null?"":g.Name;r.gameType=g==null?"":g.NetworkInterfaceType.ToString();r.gameVpn=Tunnel(g);
      r.defaultAdapter=d==null?"":d.Name;r.defaultType=d==null?"":d.NetworkInterfaceType.ToString();r.defaultVpn=Tunnel(d);
      r.vpnAdapters=all.Select(n=>n.Name).Distinct().OrderBy(x=>x).ToArray();r.vpnDetected=r.gameVpn||r.defaultVpn||all.Length>0;
      if(r.gameAddress!=""){r.state=!r.gameRouteKnown?"Маршрут игры неизвестен":r.gameVpn?"Игра через VPN/TUN":r.vpnDetected?"Игра по другому интерфейсу; VPN/TUN обнаружен":"Маршрут игры без обнаруженного TUN";}
      else {r.state=!r.defaultRouteKnown?"Системный маршрут неизвестен":r.defaultVpn?"Системный маршрут через VPN/TUN":r.vpnDetected?"VPN/TUN обнаружен; системный маршрут другой":"VPN/TUN не обнаружен";}
      r.key=r.gameAddress+"|"+AdapterKey(g)+"|"+AdapterKey(d)+"|"+String.Join(";",all.Select(AdapterKey));
    }catch{r.state="Не удалось проверить маршруты";r.key="?";}
    return r;
  }
  public static void SelfTest(){if(!Tunnel("happ-xray","Wintun",NetworkInterfaceType.Ethernet)||Tunnel("Ethernet","Intel Ethernet Controller",NetworkInterfaceType.Ethernet)||!Tunnel("WireGuard","",NetworkInterfaceType.Ethernet)||!Tunnel("other","",NetworkInterfaceType.Tunnel))throw new Exception("VPN adapter classifier test failed");var s=Read("1.1.1.1");Console.WriteLine("Dynamic route classification PASS: "+s.state+" / "+s.gameAdapter);}
}
