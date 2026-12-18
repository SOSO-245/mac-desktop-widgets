import Foundation
@main struct TrafficScopeTests {
    static func main() throws {
        var checks = 0
        func check(_ value: Bool, _ message: String) { precondition(value, message); checks += 1 }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func row(_ id: String, _ leaf: String, _ up: Double, _ down: Double, _ offset: Double = -10) -> [String: Any] {
            ["id":id, "chains":[leaf,"策略组"], "upload":up,"download":down,
             "start":ISO8601DateFormatter().string(from:start.addingTimeInterval(offset))]
        }
        func data(_ rows: [[String: Any]]) throws -> Data { try JSONSerialization.data(withJSONObject:["connections":rows]) }
        let types = ["本地出口":"Direct","阻止":"Reject","节点":"Shadowsocks"]
        var sampler = ProxyTrafficSampler()
        let first = try data([row("p","节点",100,200),row("d","DIRECT",1_000,2_000),row("a","本地出口",3_000,4_000)])
        check(sampler.sample(first,proxyTypes:types,time:10,date:start) == nil,"initial baseline")
        let second = try data([row("p","节点",120,260),row("d","DIRECT",9_000,20_000),row("a","本地出口",30_000,40_000)])
        let rate = sampler.sample(second,proxyTypes:types,time:12,date:start.addingTimeInterval(2))!
        check(rate.uploadBps == 10 && rate.downloadBps == 30,"exclude direct and custom direct; elapsed time")
        let changed = try data([row("p","节点",140,300), row("new","节点",50,90,3),row("old","节点",9_999_999,9_999_999)])
        let newRate = sampler.sample(changed,proxyTypes:types,time:14,date:start.addingTimeInterval(4))!
        check(newRate.uploadBps == 35 && newRate.downloadBps == 65,"new interval connection; never old cumulative spike")
        let empty = try data([])
        let closed = sampler.sample(empty,proxyTypes:types,time:15,date:start.addingTimeInterval(5))!
        check(closed.uploadBps == 0 && closed.downloadBps == 0,"closing connections never produce negative spikes")
        check(sampler.sample(empty,proxyTypes:types,time:30,date:start.addingTimeInterval(20)) == nil,"stale gap resets")
        check(sampler.sample(empty,proxyTypes:types,time:29,date:start.addingTimeInterval(21)) == nil,"monotonic rollback")
        check(sampler.sample(Data("{}".utf8),proxyTypes:types,time:31,date:start) == nil,"missing array invalid")
        check(sampler.sample(first,proxyTypes:types,time:32,date:start) == nil,"invalid packet resets baseline")
        check(sampler.sample(try data([row("p","节点",1,2)]),proxyTypes:types,time:33,date:start) == nil,"counter reset no spike")
        check(!ProxyTrafficSampler.isProxy(["DIRECT","代理选择"],types:types),"actual leaf direct")
        check(ProxyTrafficSampler.isProxy(["节点","DIRECT"],types:types),"group name is not leaf")
        check(!ProxyTrafficSampler.isProxy(["阻止"],types:types),"custom reject")
        check(!ProxyTrafficSampler.isProxy(["REJECT-DROP"],types:types),"builtin reject drop")
        check(ProxyTrafficSampler.isProxy(["订阅专用节点"],types:types),"provider-only outbound")
        check(!ProxyTrafficSampler.isProxy([],types:types),"empty chain")
        var bad = row("bad","节点",1,2); bad["upload"] = true
        check(sampler.sample(try data([bad]),proxyTypes:types,time:34,date:start) == nil,"boolean rejected")
        check(sampler.sample(try data([row("x","节点",1,2),row("x","节点",3,4)]),proxyTypes:types,time:35,date:start) == nil,"duplicate id rejected")
        var nullSampler = ProxyTrafficSampler()
        let null = Data("{\"connections\":null}".utf8)
        check(nullSampler.sample(null,proxyTypes:types,time:1,date:start) == nil,"null empty baseline")
        check(nullSampler.sample(null,proxyTypes:types,time:2,date:start)?.downloadBps == 0,"null means no active connections")
        var changedSampler = ProxyTrafficSampler()
        _ = changedSampler.sample(first,proxyTypes:types,time:1,date:start)
        check(changedSampler.sample(try data([row("p","新节点",10000,20000)]),proxyTypes:types,time:2,date:start)?.downloadBps == 0,"chain change baseline")
        let oldCache = try JSONEncoder().encode(MonitorSnapshot())
        check(try JSONDecoder().decode(MonitorSnapshot.self, from:oldCache).trafficScope == .all,"old cache defaults all")
        var selected = MonitorSnapshot(); selected.trafficScope = .proxyOnly
        let roundtrip = try JSONDecoder().decode(MonitorSnapshot.self, from:JSONEncoder().encode(selected))
        check(roundtrip.trafficScope == .proxyOnly,"widget scope roundtrip")
        // The count-only HTTP path accepts empty objects and skips all of their fields.
        check(ConnectionMetrics.countResponse(Data(#"{"connections":[{},{"metadata":{"chains":[true,false]}}]}"#.utf8)) == 2, "HTTP counts valid objects only")
        check(ConnectionMetrics.countResponse(empty) == 0, "HTTP empty list")
        check(ConnectionMetrics.countResponse(null) == nil, "HTTP null remains unknown")
        check(ConnectionMetrics.countResponse(Data(#"{"connections":[{},1]}"#.utf8)) == nil, "HTTP invalid row shape")
        check(ConnectionMetrics.countResponse(nil) == nil, "no HTTP response")

        var paired = DualTrafficSampler()
        func feed(_ json: String, _ timestamp: Double) -> TrafficPairPoint? {
            paired.sample(Data(json.utf8), proxyTypes: types, time: timestamp, date: start.addingTimeInterval(timestamp))
        }
        check(feed(#"{"connections":null,"uploadTotal":10,"downloadTotal":15}"#, 0)?.allDown == nil && paired.connectionCount == 0, "WS null is an empty baseline")
        let newRows = #"""
        {"connections":[
          {"id":"a","upload":6,"download":4,"start":"2023-11-14T22:13:20.987654321Z","chains":["节点"],"metadata":{"download":9999,"chains":["DIRECT"]}},
          {"id":"b","upload":8,"download":6,"start":"2023-11-15T06:13:21+08:00","chains":["节点"]},
          {"id":"c","upload":1,"download":2,"start":"2023-11-14T22:13:23Z","chains":["节点"]},
          {"id":"d","upload":1,"download":2,"start":false,"chains":["节点"]}],
          "uploadTotal":110,"downloadTotal":215}
        """#
        let rates = feed(newRows, 2)
        check(paired.connectionCount == 4 && rates?.proxyUp == 7 && rates?.proxyDown == 5, "ISO seconds, nanoseconds, offset, future and invalid starts")
        check(rates?.allUp == 50 && rates?.allDown == 100, "independent global counters")
        let malformed = feed(#"{"connections":[{"id":"x","chains":["node"],"upload":false,"download":1}],"uploadTotal":112,"downloadTotal":219}"#, 3)
        check(malformed?.proxyUp == nil && malformed?.allUp == 2 && paired.connectionCount == 1, "bad field does not discard global rates")
        check(feed(#"{"connections":[],"uploadTotal":114,"downloadTotal":221}"#, 4)?.proxyDown == nil, "bad row resets proxy baseline")
        let badTotal = feed(#"{"connections":[],"uploadTotal":"117","downloadTotal":225}"#, 5)
        check(badTotal?.allDown == nil && badTotal?.proxyUp == 0, "invalid total does not discard proxy rates")
        check(feed(#"{"connections":[false]}"#, 6) == nil && paired.connectionCount == nil, "bad row shape invalidates entire frame")
        check(feed(#"{"uploadTotal":12,"downloadTotal":34}"#, 7) == nil && paired.connectionCount == nil, "missing list is not null")
        let oversized = #"{"connections":["# + String(repeating: "{},", count: 100_000) + "{}]}"
        check(feed(oversized, 8)?.proxyDown == nil && paired.connectionCount == 100_001, "oversized baseline rejected, count preserved")
        print("Traffic scope checks: \(checks) passed")
    }
}
