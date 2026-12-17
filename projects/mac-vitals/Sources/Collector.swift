import Foundation
import Darwin
@MainActor final class Collector {
    var snapshot=Metrics()
    var onUpdate:((Metrics)->Void)?
    private var process:Process?, timer:Timer?, pipe:Pipe?
    private var pending=Data(), network=NetworkRate(), lastStart=Date.distantPast
    private var running=false
    private var thermalMood=ThermalMoodFilter()
    private var period = 1000

    func start(milliseconds: Int = 1000) {
        let sampleInterval = max(1000, min(milliseconds, 6000))
        guard !running || period != sampleInterval else { return }
        timer?.invalidate()
        period = sampleInterval
        running = true
        launch()
        let check = max(2, Double(period) / 1000)
        timer = Timer.scheduledTimer(withTimeInterval: check, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running, Date().timeIntervalSince(self.snapshot.date) > max(10, check * 3) else { return }
                self.snapshot.message = "等待采集恢复"
                self.onUpdate?(self.snapshot)
                if Date().timeIntervalSince(self.lastStart) > max(15, check * 3) { self.launch() }
            }
        }
        timer?.tolerance = 0.5
    }
    private func launch(){
        guard running else{return};stopProcess();lastStart=Date();pending=Data();network=NetworkRate()
        let p=Process(),output=Pipe();p.executableURL=Bundle.main.url(forResource:"macmon",withExtension:nil);p.arguments=["pipe","--soc-info","-i",String(period)];p.standardOutput=output;p.standardError=FileHandle.nullDevice
        guard p.executableURL != nil else{snapshot.message="采集器缺失";onUpdate?(snapshot);return}
        process=p;pipe=output
        output.fileHandleForReading.readabilityHandler = {[weak self,weak p] handle in
            let data=handle.availableData
            if data.isEmpty{handle.readabilityHandler=nil;return}
            Task{@MainActor in guard let self, self.running, let p, self.process === p else{return};self.receive(data)}
        }
        do{try p.run()}catch{snapshot.message="采集器无法启动";onUpdate?(snapshot)}
    }
    private func receive(_ bytes:Data){
        pending.append(bytes);if pending.count>1_000_000{pending=Data();return}
        while let i=pending.firstIndex(of:10){let line=Data(pending[..<i]);pending.removeSubrange(...i)
            guard var m=try? Metrics.parse(line) else{continue}
            let speeds=network.update(Self.counters(),at:ProcessInfo.processInfo.systemUptime);m.download=speeds.0;m.upload=speeds.1
            m.thermalState=ProcessInfo.processInfo.thermalState.rawValue
            m.temperatureDisplayMood=thermalMood.update(temperature:m.cpuTemp,system:m.thermalState,at:ProcessInfo.processInfo.systemUptime)
            m.history=Array((snapshot.history+[m.power ?? 0]).suffix(60));snapshot=m;onUpdate?(m)
        }
    }
    static func counters()->[String:Counter]{
        var head:UnsafeMutablePointer<ifaddrs>?;guard getifaddrs(&head)==0 else{return[:]};defer{freeifaddrs(head)}
        var p=head,result:[String:Counter]=[:]
        while let item=p {defer{p=item.pointee.ifa_next};let a=item.pointee;let name=String(cString:a.ifa_name)
            guard name.hasPrefix("en"),a.ifa_flags & UInt32(IFF_UP|IFF_RUNNING)==UInt32(IFF_UP|IFF_RUNNING),a.ifa_addr?.pointee.sa_family==UInt8(AF_LINK),let data=a.ifa_data else{continue}
            let d=data.assumingMemoryBound(to:if_data.self).pointee;result[name]=Counter(incoming:UInt64(d.ifi_ibytes),outgoing:UInt64(d.ifi_obytes))
        };return result
    }
    private func stopProcess(){pipe?.fileHandleForReading.readabilityHandler=nil;if process?.isRunning==true{process?.terminate()};process=nil;pipe=nil}
    func stop(){running=false;timer?.invalidate();timer=nil;stopProcess()}
}
