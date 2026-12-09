import AppKit

// The bar slides up out of sight while a remote desktop or a virtual machine is in front: its window has the
// controls of its own machine at the top, and the bar would cover some of them. It comes back when you leave.
enum TuckAway {
    private static let onKey = "tuckAway"
    private static let appsKey = "tuckAwayApps"
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: onKey) }
    }
    // Remote desktop viewers and virtual machines; more can be added from the menu.
    static let known: Set<String> = [
        "com.microsoft.rdc.macos", "com.microsoft.rdc.mac", "com.microsoft.rdc.osx.beta",
        "com.apple.ScreenSharing", "com.parallels.desktop.console", "com.parallels.client",
        "com.vmware.fusion", "org.utmapp.UTM", "org.virtualbox.app.VirtualBoxVM",
        "com.teamviewer.TeamViewer", "com.anydesk.anydesk", "com.citrix.receiver.icaviewer.mac",
        "com.p5sys.jump.mac.viewer", "com.philandro.anydesk", "com.splashtop.sos.business"
    ]
    static var added: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: appsKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: appsKey) }
    }
    static func matches(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return known.contains(bundleID) || added.contains(bundleID)
    }
    static func toggle(_ bundleID: String) {
        var set = added
        if set.contains(bundleID) { set.remove(bundleID) } else { set.insert(bundleID) }
        added = set
    }
}
