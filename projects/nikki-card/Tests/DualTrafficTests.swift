import Foundation
@main struct DualTests {
 static func main() throws {
  var count=0
  func check(_ b:Bool,_ msg:String){count+=1;precondition(b,msg)}
  func data(_ up:Int,_ down:Int,_ pu:Int,_ pd:Int,_ include:Bool=true)->Data {
   let rows:[[String:Any]]=include ? [["id":"proxy","upload":pu,"download":pd,"chains":["node","group"]],["id":"direct","upload":8000,"download":9000,"chains":["DIRECT"]]]:[]
   return try! JSONSerialization.data(withJSONObject:["uploadTotal":up,"downloadTotal":down,"connections":rows])
  }
  let date=Date(timeIntervalSince1970:1000);var s=DualTrafficSampler()
  let first=s.sample(data(1000,2000,100,200),proxyTypes:[:],time:10,date:date)!
  check(first.allDown==nil && first.proxyDown==nil,"first observation is unknown")
  let p=s.sample(data(1500,3000,150,300),proxyTypes:[:],time:11,date:date.addingTimeInterval(1))!
  check(p.allDown==1000 && p.allUp==500,"core cumulative counters yield total speed")
  check(p.proxyDown==100 && p.proxyUp==50,"only proxy connections contribute")
  let closed=s.sample(data(1900,3800,0,0,false),proxyTypes:[:],time:12,date:date.addingTimeInterval(2))!
  check(closed.allDown==800 && closed.allUp==400,"closed connections never remove core total")
  check(closed.proxyDown==0,"no active proxy connection is measured zero")
  let reset=s.sample(data(0,0,0,0,false),proxyTypes:[:],time:13,date:date.addingTimeInterval(3))!
  check(reset.allDown==nil,"counter reset never produces negative speed")
  let restored=s.sample(data(10,20,0,0,false),proxyTypes:[:],time:14,date:date.addingTimeInterval(4))!
  check(restored.allDown==20,"counter reset rebaselines")
  let missing=try JSONSerialization.data(withJSONObject:["connections":[]])
  check(s.sample(missing,proxyTypes:[:],time:15,date:date.addingTimeInterval(5))!.allDown==nil,"missing total is not fabricated zero")
  let bool=try JSONSerialization.data(withJSONObject:["uploadTotal":true,"downloadTotal":true,"connections":[]])
  check(s.sample(bool,proxyTypes:[:],time:16,date:date.addingTimeInterval(6))!.allDown==nil,"booleans rejected")
  check(s.sample(Data("bad".utf8),proxyTypes:[:],time:17)==nil,"malformed payload resets")
  var m=MonitorSnapshot();m.trafficScope = .proxyOnly;m.recordTrafficComparison(p)
  check(m.downloadBps==100 && m.uploadBps==50,"proxy active numeric matches foreground")
  m.trafficScope = .all;m.selectTrafficComparison()
  check(m.downloadBps==1000 && m.trafficComparison?.count==1,"switch immediately keeps both aligned histories")
  for _ in 0..<40 {m.recordTrafficComparison(p)}
  check(m.trafficComparison?.count==30,"bounded 30 paired samples")
  check(m.trafficComparison!.allSatisfy{$0.value(proxy:false,upload:false)==1000 && $0.value(proxy:true,upload:false)==100},"pair order preserved")
  #if UNIFIED_DESK
  var light = TrafficCadence(lightweight: true), standard = TrafficCadence(lightweight: false)
  check(light.intervalMS == 3000 && standard.intervalMS == 1000, "light and standard query intervals")
  check((0...9).filter { light.accepts(Double($0)) } == [0,3,6,9], "ignore excess frames before decoding")
  check((0...9).allSatisfy { standard.accepts(Double($0)) }, "standard rate")
  check(light.accepts(11.91), "allow mild jitter")
  var resumed = TrafficCadence(lightweight: true)
  check(resumed.accepts(12), "new socket accepts immediate baseline")
  var slow = DualTrafficSampler()
  _ = slow.sample(data(0,0,0,0),proxyTypes:[:],time:1,maximumGap:light.maximumGap)
  let late = slow.sample(data(600,1200,60,120),proxyTypes:[:],time:7,maximumGap:light.maximumGap)!
  check(late.allDown == 200 && late.proxyDown == 20, "lost 3s frame still gives correct per-second rates")
  let stale = slow.sample(data(900,1800,90,180),proxyTypes:[:],time:18,maximumGap:light.maximumGap)!
  check(stale.allDown == nil && stale.proxyDown == nil, "expired data never gives a stale rate")
  let short = slow.sample(data(1000,2000,100,200),proxyTypes:[:],time:24,maximumGap:standard.maximumGap)!
  check(short.allDown == nil && short.proxyDown == nil, "standard gap stays at five seconds")
  m.trafficScope = .proxyOnly
  check(!m.trafficHint.contains("每秒"), "hosted hint describes samples without claiming every second")
  #endif
  print("PASS \(count) paired rate and mode-switch checks")
 }
}
