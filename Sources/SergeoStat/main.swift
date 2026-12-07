// SergeoStat. Contact: kuznecovs@rpinfra.lv
import ServiceManagement
import AppKit
import SwiftUI

func liveSample() -> Sample {
    let collector=Collector();_ = collector.collect();_ = collector.processes(allowTopMemory: true);Thread.sleep(forTimeInterval:1.5)
    var s=collector.collect();s.processes=collector.processes(allowTopMemory: true);s.processError=collector.processError;collector.gpuSampler.apply(to:&s);return s
}
@MainActor func snapshots(_ directory:String) throws {
    let dir=URL(fileURLWithPath:directory,isDirectory:true);try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    SpeedTest.shared.forget()
    var s=Sample();s.cpu=28;s.gpu=19;s.total=48*1_073_741_824;s.apps=18*1_073_741_824;s.wired=5*1_073_741_824;s.compressed=4*1_073_741_824;s.free=21*1_073_741_824;s.used=s.apps+s.wired+s.compressed;s.swap=536_870_912;s.pressure=1;s.cores=(0..<18).map { Double(12+($0*17)%67) };s.received=2_700_000;s.sent=184_000;s.diskFree=384*1_073_741_824;s.diskTotal=926*1_073_741_824;s.load=[2.18,2.61,2.43];s.uptime=191_400;s.battery=78;s.power="AC power";s.powerIn=62;s.adapterWatts=96;s.powerUse=14
    let names=["WindowServer","Xcode","Safari","kernel_task","SergeoStat","Finder","mds_stores","Terminal"]
    s.processes=names.enumerated().map { ProcessSample(pid:Int32(100+$0.offset*47),name:$0.element,cpu:Double(82-$0.offset*10),memory:UInt64(1600-$0.offset*170)*1_048_576) }
    s.gpuState = .ready;s.topGPU=[("WindowServer",14.2),("Safari",6.1),("Xcode",2.4),("SergeoStat",0.6),("Finder",0.2)].enumerated().map { GPUProcessSample(pid:Int32(100+$0.offset*47),name:$0.element.0,gpu:$0.element.1) }
    let history: [HistoryPoint] = (0...60).map { i in
        let t=Double(i)
        let gpu:Double? = i<10 ? nil : 19+sin(t*0.22)*12
        return HistoryPoint(date:Date().addingTimeInterval((t-60)*2),cpu:28+sin(t*0.3)*15,gpu:gpu,ram:55+sin(t*0.08)*4)
    }
    func save<V:View>(_ name:String,_ view:V) throws {
        let renderer=ImageRenderer(content:view.environment(\.colorScheme,.dark));renderer.scale=2
        guard let image=renderer.cgImage else { throw NSError(domain:"SergeoStat",code:1,userInfo:[NSLocalizedDescriptionKey:"Could not render \(name)"]) }
        let bitmap=NSBitmapImageRep(cgImage:image);guard let data=bitmap.representation(using:.png,properties:[:]) else { throw NSError(domain:"SergeoStat",code:2) };try data.write(to:dir.appendingPathComponent(name+".png"))
    }
    try save("compact-normal",CompactView(sample:s));try save("notch-normal",CompactView(sample:s,notchWidth:190,height:32));try save("expanded",ExpandedView(sample:s,history:history));try save("expanded-wide",ExpandedView(sample:s,history:history,wide:true))
    try save("compact-flared",CompactView(sample:s,style:.flared));try save("notch-flared",CompactView(sample:s,notchWidth:190,height:32,style:.flared))
    s.alert=2;s.cpu=94;s.thermal=2;s.pressure=4
    try save("compact-alert",CompactView(sample:s,showOffender:true));try save("notch-alert",CompactView(sample:s,notchWidth:190,height:32,showOffender:true));try save("expanded-alert",ExpandedView(sample:s,history:history,pinned:true))
    s.gpu=nil;s.battery=nil;s.powerIn=nil;s.powerUse=nil;s.adapterWatts=nil;s.gpuState = .unavailable;s.topGPU=[];try save("expanded-unavailable",ExpandedView(sample:s,history:history.map { HistoryPoint(date:$0.date,cpu:$0.cpu,gpu:nil,ram:$0.ram) }))
    print("Saved 10 PNGs to \(dir.path)")
}
MainActor.assumeIsolated {
let arguments=CommandLine.arguments
if arguments.contains("--enable-login") || arguments.contains("--login-status") {
    if arguments.contains("--enable-login") && SMAppService.mainApp.status != .enabled {
        do { try SMAppService.mainApp.register() } catch { fputs("\(error.localizedDescription)\n",stderr);exit(1) }
    }
    let names:[SMAppService.Status:String]=[.notRegistered:"disabled",.enabled:"enabled",.requiresApproval:"waiting for approval in System Settings",.notFound:"app not found"]
    print("Launch at login: \(names[SMAppService.mainApp.status] ?? "unknown")")
} else if arguments.contains("--dump") {
    let s=liveSample();let dump=Dump(sample:s,topCPU:Array(s.processes.sorted{$0.cpu>$1.cpu}.prefix(8)),topMemory:Array(s.processes.sorted{$0.memory>$1.memory}.prefix(8)),topGPU:s.topGPU,cpuConvention:"Total CPU: 100% = all cores. Process CPU: 100% = one core. Process memory: phys_footprint, or MEM from top if not permitted, otherwise approximate RSS.",unavailable:[s.gpu==nil ? "GPU":nil,s.gpuState == .unavailable ? "Per-process GPU":nil,s.battery==nil ? "Battery":nil,s.pressure==0 ? "Memory pressure":nil,s.processError != nil ? "Processes: \(s.processError!)":nil].compactMap{$0})
    let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];encoder.dateEncodingStrategy = .iso8601
    do { let data=try encoder.encode(dump);FileHandle.standardOutput.write(data);print() } catch { fputs("\(error)\n",stderr);exit(1) }
} else if let i=arguments.firstIndex(of:"--snapshot") {
    guard arguments.indices.contains(i+1) else { fputs("Usage: SergeoStat --snapshot <dir>\n",stderr);exit(2) }
    do { try snapshots(arguments[i+1]) } catch { fputs("\(error)\n",stderr);exit(1) }
} else if arguments.count>1 && arguments.dropFirst() != ["--demo-shake"] { fputs("Usage: SergeoStat [--dump | --snapshot <dir> | --enable-login | --login-status | --demo-shake]\n",stderr);exit(2)
} else {
    let app=NSApplication.shared;let delegate=AppDelegate();app.delegate=delegate;app.setActivationPolicy(.accessory);app.run()
}

}
