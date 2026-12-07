// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SergeoStat", platforms: [.macOS(.v14)], products: [.executable(name: "SergeoStat", targets: ["SergeoStat"])], targets: [.target(name: "SystemBridge", publicHeadersPath: "include", linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]), .executableTarget(name: "SergeoStat", dependencies: ["SystemBridge"], linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("IOKit"), .linkedFramework("ServiceManagement")])], swiftLanguageModes: [.v5])
