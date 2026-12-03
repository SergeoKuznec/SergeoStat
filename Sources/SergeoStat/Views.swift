import SwiftUI
import AppKit

let muted=Color(white:0.66)
func statusColor(_ level:Int) -> Color { level==2 ? Color(red:1,green:0.36,blue:0.32) : level==1 ? Color(red:1,green:0.72,blue:0.28) : Color(white:0.85) }
struct NotchShape: Shape {
    var radius:CGFloat=12
    func path(in r:CGRect) -> Path { var p=Path();p.move(to:CGPoint(x:0,y:0));p.addLine(to:CGPoint(x:r.maxX,y:0));p.addLine(to:CGPoint(x:r.maxX,y:r.maxY-radius));p.addQuadCurve(to:CGPoint(x:r.maxX-radius,y:r.maxY),control:CGPoint(x:r.maxX,y:r.maxY));p.addLine(to:CGPoint(x:radius,y:r.maxY));p.addQuadCurve(to:CGPoint(x:0,y:r.maxY-radius),control:CGPoint(x:0,y:r.maxY));p.closeSubpath();return p }
}
struct CompactView: View {
    let sample: Sample
    var notchWidth: CGFloat = 0
    var height: CGFloat = 28
    // Extra room while the bar puffs up in a critical state: width per side, height at the bottom.
    var swell: CGSize = .zero

    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
    private static let earPadding: CGFloat = 9
    private static let offenderLimit: CGFloat = 90

    private static func textWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
    }

    private var offender: ProcessSample? {
        guard sample.alert > 0 else { return nil }
        return sample.processes.max {
            sample.pressure >= 2 ? $0.memory < $1.memory : $0.cpu < $1.cpu
        }
    }
    private var cpuText: String { "CPU \(percent(sample.cpu))" }
    private var gpuText: String { "GPU \(percent(sample.gpu))" }
    private var ramUsage: String { usedOfTotal(sample.used, sample.total) }
    private var ramText: String { "RAM \(ramUsage)" }
    // Minimum widths keep the widget from jittering as the digits change.
    private var cpuWidth: CGFloat { max(Self.textWidth(cpuText), Self.textWidth("CPU 100%")) }
    private var gpuWidth: CGFloat { max(Self.textWidth(gpuText), Self.textWidth("GPU 100%")) }
    private var ramWidth: CGFloat { max(Self.textWidth(ramText), Self.textWidth("RAM \(usedOfTotal(sample.total, sample.total))")) }
    private func offenderWidth(_ process: ProcessSample) -> CGFloat { min(Self.offenderLimit, Self.textWidth(process.name)) }

    // Both ears share one width so the bar stays centred on the notch, in line with the panel below.
    // The offender sits in the right ear, next to the shorter text, to keep that shared width small.
    var earWidth: CGFloat {
        let left = cpuWidth + 8 + gpuWidth
        let right = ramWidth + (offender.map { 4 + offenderWidth($0) } ?? 0)
        return 2 * Self.earPadding + max(left, right)
    }

    private func offenderText(_ process: ProcessSample) -> some View {
        Text(process.name).truncationMode(.tail).frame(width: offenderWidth(process))
    }

    var body: some View {
        HStack(spacing: notchWidth > 0 ? 0 : 8) {
            if notchWidth > 0 {
                HStack(spacing: 4) {
                    Text(cpuText).frame(width: cpuWidth)
                    Text(gpuText).frame(width: gpuWidth).padding(.leading, 4)
                }
                .frame(width: earWidth)
                Color.clear.frame(width: notchWidth)
                HStack(spacing: 4) {
                    Text(ramText).frame(width: ramWidth)
                    if let offender { offenderText(offender) }
                }
                .frame(width: earWidth)
            } else {
                Text(cpuText).frame(width: cpuWidth)
                Text("·").foregroundStyle(muted)
                Text(gpuText).frame(width: gpuWidth)
                Text("·").foregroundStyle(muted)
                Text(ramText).frame(width: ramWidth)
                if let offender { offenderText(offender) }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundStyle(statusColor(sample.alert))
        .padding(.horizontal, (notchWidth > 0 ? 0 : 12) + swell.width)
        .frame(height: height + swell.height)
        .background(NotchShape().fill(.black))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("CPU \(percent(sample.cpu)), GPU \(percent(sample.gpu)), RAM used \(ramUsage)")
    }
}
struct Sparkline: View {
    let values:[Double?];let color:Color
    var body:some View {
        GeometryReader { g in
            Path { p in for line in 0...2 { let y=g.size.height*CGFloat(line)/2;p.move(to:CGPoint(x:0,y:y));p.addLine(to:CGPoint(x:g.size.width,y:y)) } }.stroke(.white.opacity(0.08),lineWidth:0.5)
            Path { p in var started=false;for (i,v) in values.enumerated() { guard let v else { started=false;continue };let point=CGPoint(x:g.size.width*CGFloat(i)/CGFloat(max(values.count-1,1)),y:g.size.height*(1-CGFloat(min(100,max(0,v)))/100));if started { p.addLine(to:point) } else { p.move(to:point);started=true } } }.stroke(color,style:StrokeStyle(lineWidth:1.6,lineJoin:.round))
        }.frame(height:35).accessibilityHidden(true)
    }
}
enum PanelLayout: String, CaseIterable {
    case vertical, wide
    private static let key = "panelLayout"
    static var current: PanelLayout {
        get { UserDefaults.standard.string(forKey: key).flatMap(PanelLayout.init) ?? .vertical }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { self == .wide ? "Wide" : "Vertical" }
}
struct ExpandedView: View {
    static let wideWidth: CGFloat = 1100
    let sample:Sample;let history:[HistoryPoint];let pinned:Bool;let wide:Bool;let wideFits:Bool;let togglePin:()->Void;let toggleLayout:()->Void
    private let topCPU:[ProcessSample];private let topMemory:[ProcessSample]
    init(sample:Sample,history:[HistoryPoint],pinned:Bool=false,wide:Bool=false,wideFits:Bool=true,togglePin:@escaping ()->Void={},toggleLayout:@escaping ()->Void={}) {
        self.sample=sample;self.history=history;self.pinned=pinned;self.wide=wide;self.wideFits=wideFits;self.togglePin=togglePin;self.toggleLayout=toggleLayout
        topCPU=Array(sample.processes.sorted { $0.cpu>$1.cpu }.prefix(5))
        topMemory=Array(sample.processes.sorted { $0.memory>$1.memory }.prefix(5))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            header
            if wide { wideContent } else { verticalContent }
        }.padding(20).frame(width:wide ? Self.wideWidth:440).foregroundStyle(Color(white:0.91)).background(Color(white:0.055)).clipShape(RoundedRectangle(cornerRadius:20)).overlay { RoundedRectangle(cornerRadius:20).strokeBorder(.white.opacity(0.08),lineWidth:1).allowsHitTesting(false) }.environment(\.colorScheme,.dark)
    }
    @ViewBuilder private var verticalContent:some View {
        HStack(spacing:16) { cpuChart;gpuChart;ramChart }
        historyCaption
        cores
        separator
        memory
        memoryStats
        separator
        processError
        ramList
        cpuList
        gpuList
        hint
        separator
        networkDisk
        loadUptime
        power
    }
    // One column per resource: chart and top list stay level across the columns, details go below.
    private var wideContent:some View {
        VStack(alignment:.leading,spacing:12) {
            processError
            HStack(alignment:.top,spacing:0) {
                column { ramChart;ramList;separator;memory;memoryStats }
                columnSeparator
                column { cpuChart;cpuList;separator;cores;loadUptime }
                columnSeparator
                column { gpuChart;gpuList;separator;networkDisk;power }
            }.fixedSize(horizontal:false,vertical:true)
            HStack { hint;Spacer();Text("History · 2 minutes").font(.system(size:9)).foregroundStyle(muted) }
        }
    }
    private func column<Content:View>(@ViewBuilder _ content:()->Content) -> some View { VStack(alignment:.leading,spacing:12,content:content).frame(maxWidth:.infinity,alignment:.topLeading) }
    private var columnSeparator:some View { Rectangle().fill(.white.opacity(0.08)).frame(width:1).padding(.horizontal,12) }
    private var separator:some View { Divider().overlay(.white.opacity(0.08)) }
    private var header:some View {
        HStack(spacing:12) {
            HStack(spacing:8) { Text("SergeoStat").font(.system(size:16,weight:.semibold));Text("SYSTEM").font(.system(size:9,weight:.medium)).tracking(1.3).foregroundStyle(muted) }
            Spacer()
            Button(action:toggleLayout) { Image(systemName:wide ? "rectangle.portrait":"rectangle.split.3x1").frame(width:20,height:16).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(!wideFits).opacity(wideFits ? 1:0.35).help(!wideFits ? "The wide layout does not fit on this screen" : wide ? "Vertical layout":"Wide layout").accessibilityLabel(wide ? "Switch to vertical layout":"Switch to wide layout")
            Button(action:togglePin) { Image(systemName:pinned ? "pin.fill":"pin") }.buttonStyle(.plain).help(pinned ? "Unpin":"Pin").accessibilityLabel(pinned ? "Unpin panel":"Pin panel")
        }
    }
    private var cpuChart:some View { chart("CPU",percent(sample.cpu),history.map { $0.cpu },Color(red:0.45,green:0.78,blue:1)) }
    private var gpuChart:some View { chart("GPU",percent(sample.gpu),history.map { $0.gpu },Color(red:0.7,green:0.61,blue:1)) }
    private var ramChart:some View { chart("RAM",sample.total>0 ? percent(Double(sample.used)/Double(sample.total)*100):"—",history.map { $0.ram },Color(red:0.4,green:0.85,blue:0.68)) }
    private var historyCaption:some View { HStack { Text("History · 2 minutes");Spacer();Text("100% = all cores") }.font(.system(size:9)).foregroundStyle(muted) }
    private var cores:some View { VStack(alignment:.leading,spacing:6) { HStack { label("PER-CORE LOAD");Spacer();Text("\(sample.cores.count) cores").font(.system(size:10)).foregroundStyle(muted) };HStack(alignment:.bottom,spacing:3) { ForEach(Array(sample.cores.enumerated()),id:\.offset) { i,v in VStack(spacing:3) { GeometryReader { g in RoundedRectangle(cornerRadius:2).fill(.white.opacity(0.08));RoundedRectangle(cornerRadius:2).fill(Color(red:0.45,green:0.78,blue:1)).frame(height:max(2,g.size.height*v/100)).frame(maxHeight:.infinity,alignment:.bottom) }.frame(height:28);Text("\(i+1)").font(.system(size:7)).lineLimit(1).fixedSize().frame(maxWidth:.infinity).foregroundStyle(muted) }.accessibilityLabel("Core \(i+1): \(percent(v))") } } } }
    @ViewBuilder private var memory:some View {
        HStack { label("RAM");Spacer();Text("\(bytes(sample.used)) / \(bytes(sample.total))").monospacedDigit().foregroundStyle(.white) }.font(.system(size:11))
        GeometryReader { g in HStack(spacing:1) { ramPart(sample.apps,g.size.width,Color(red:0.45,green:0.78,blue:1));ramPart(sample.wired,g.size.width,Color(red:0.7,green:0.61,blue:1));ramPart(sample.compressed,g.size.width,Color(red:0.4,green:0.85,blue:0.68));ramPart(sample.free,g.size.width,.white.opacity(0.15)) } }.frame(height:5).clipShape(Capsule())
        HStack { memoryDetail("Apps",sample.apps);Spacer();memoryDetail("Wired",sample.wired);Spacer();memoryDetail("Compressed",sample.compressed);Spacer();memoryDetail("Free",sample.free) }
    }
    private var memoryStats:some View { HStack { detail("Swap",bytes(sample.swap));Spacer();detail("Pressure",sample.pressureName);Spacer();detail("Thermal",sample.thermalName,statusColor(sample.alert)) } }
    @ViewBuilder private var processError:some View { if let error=sample.processError { Text(error).font(.system(size:10)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true) } }
    private var ramList:some View { processList("TOP BY RAM","RAM") { ForEach(topMemory) { p in processRow(p.name,p.pid,(p.memoryApproximate ? "≈":"")+bytes(p.memory)) } } }
    private var cpuList:some View { processList("TOP BY CPU","CPU") { ForEach(topCPU) { p in processRow(p.name,p.pid,percent(p.cpu)) } } }
    private var gpuList:some View {
        processList("TOP BY GPU","GPU") {
            if sample.gpuState == .unavailable { placeholder("—") }
            else if sample.gpuState == .measuring { placeholder("measuring…") }
            else if sample.topGPU.isEmpty { placeholder("no activity") }
            else { ForEach(sample.topGPU) { p in processRow(p.name,p.pid,p.gpu<1 ? "<1%":percent(p.gpu)) } }
        }
    }
    private var hint:some View { Text("Process CPU: 100% = one core · GPU: share of time per interval · click a row for Activity Monitor").font(.system(size:9)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true) }
    private var networkDisk:some View { HStack { detail("Network ↓ / ↑","\(rate(sample.received)) / \(rate(sample.sent))");Spacer();detail("Disk · free",bytes(sample.diskFree)) } }
    private var loadUptime:some View { HStack { detail("Load average",sample.load.map { String(format:"%.2f",$0) }.joined(separator:" · "));Spacer();detail("Uptime",uptime(sample.uptime)) } }
    private var power:some View { HStack { if let battery=sample.battery { detail(sample.power ?? "Power","\(battery)%") } else { Text("Power: no battery").font(.system(size:10)).foregroundStyle(muted) };Spacer();Text(sample.date,style:.time).font(.system(size:10,design:.monospaced)).foregroundStyle(muted) } }
    private func chart(_ name:String,_ value:String,_ values:[Double?],_ color:Color) -> some View { VStack(alignment:.leading,spacing:5) { HStack { Text(name).font(.system(size:10,weight:.medium)).foregroundStyle(muted);Spacer();Text(value).font(.system(size:17,weight:.medium,design:.rounded)).monospacedDigit() };Sparkline(values:values,color:color) }.frame(maxWidth:.infinity) }
    // The rows keep the height of a full list, so the panel does not jump while a list fills up.
    private func processList<Rows:View>(_ title:String,_ column:String,@ViewBuilder rows:()->Rows) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                label(title)
                Spacer()
                Text(column).frame(width:72,alignment:.trailing)
            }
            .font(.system(size:9))
            .foregroundStyle(muted)
            .padding(.bottom,3)
            VStack(alignment:.leading,spacing:0,content:rows).frame(minHeight:5*Self.rowHeight,alignment:.top)
        }
    }
    private static let rowHeight:CGFloat=22
    private func placeholder(_ text:String) -> some View { Text(text).font(.system(size:11)).foregroundStyle(muted).frame(height:Self.rowHeight) }
    private func processRow(_ name:String,_ pid:Int32,_ value:String) -> some View {
        Button {
            NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Utilities/Activity Monitor.app"))
        } label: {
            HStack(spacing:8) {
                Text(name).lineLimit(1)
                Text("\(pid)").font(.system(size:9,design:.monospaced)).foregroundStyle(muted).fixedSize()
                Spacer(minLength:0)
                Text(value).monospacedDigit().frame(width:72,alignment:.trailing)
            }
            .font(.system(size:11))
            .frame(height:Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Activity Monitor · PID \(pid)")
    }
    private func label(_ text:String) -> some View { Text(text).font(.system(size:9,weight:.semibold)).tracking(1).foregroundStyle(muted) }
    private func ramPart(_ size:UInt64,_ width:CGFloat,_ color:Color) -> some View { color.frame(width:sample.total>0 ? max(0,(width-3)*Double(size)/Double(sample.total)):0) }
    private func memoryDetail(_ name:String,_ value:UInt64) -> some View { VStack(alignment:.leading,spacing:3) { Text(name).font(.system(size:9)).foregroundStyle(muted);Text(bytes(value)).font(.system(size:11)).monospacedDigit() } }
    private func detail(_ name:String,_ value:String,_ color:Color = .white) -> some View { VStack(alignment:.leading,spacing:3) { Text(name).font(.system(size:9)).foregroundStyle(muted);Text(value).font(.system(size:11)).foregroundStyle(color).monospacedDigit() } }
}
func rate(_ v:Double) -> String { v >= 1_048_576 ? String(format:"%.1f MB/s",v/1_048_576):String(format:"%.0f KB/s",v/1024) }
func uptime(_ v:Double) -> String { let h=Int(v)/3600;return h>=24 ? "\(h/24) d \(h%24) h":"\(h) h \(Int(v)/60%60) min" }
