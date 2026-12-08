import AppKit
import CryptoKit

struct Update: Equatable {
    let version: String
    let archive: URL
    let signature: URL
}

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

// Asks GitHub for the latest release and installs it over the running copy. The app has no Apple Developer ID,
// so an archive is accepted only with a signature made by the project's own key (tools/release-sign.swift).
enum Updater {
    static let publicKey = "ntOACYCRPa4MhZyFmVsBXvhjs9qXxCms47BYCxI6gm4="
    static let feed = URL(string: "https://api.github.com/repos/SergeoKuznec/SergeoStat/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/SergeoKuznec/SergeoStat/releases/latest")!
    private static let identifier = "io.github.sergeokuznec.sergeostat"

    static var currentVersion: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }

    private static let automaticKey = "autoUpdateCheck"
    static var checksAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: automaticKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: automaticKey) }
    }
    private static let silentKey = "autoUpdateInstall"
    static var installsAutomatically: Bool {
        get { UserDefaults.standard.bool(forKey: silentKey) }
        set { UserDefaults.standard.set(newValue, forKey: silentKey) }
    }
    // The version already announced in a dialog; the menu keeps offering it afterwards.
    private static let announcedKey = "updateAnnounced"
    static var announced: String? {
        get { UserDefaults.standard.string(forKey: announcedKey) }
        set { UserDefaults.standard.set(newValue, forKey: announcedKey) }
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? nil : parts.compactMap { $0 }
    }

    static func isNewer(_ version: String, than other: String) -> Bool {
        guard var a = numbers(version), var b = numbers(other) else { return false }
        let length = max(a.count, b.count)
        a += Array(repeating: 0, count: length - a.count)
        b += Array(repeating: 0, count: length - b.count)
        return b.lexicographicallyPrecedes(a)
    }

    // Nil: the answer holds no release that this copy could install.
    static func release(from data: Data) -> Update? {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String
            let assets: [Asset]
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else { return nil }
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        let name = "SergeoStat-\(version)-arm64.zip"
        func asset(_ name: String) -> URL? {
            release.assets.first { $0.name == name && $0.browser_download_url.scheme == "https" }?.browser_download_url
        }
        guard numbers(version) != nil, let archive = asset(name), let signature = asset(name + ".sig") else { return nil }
        return Update(version: version, archive: archive, signature: signature)
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("SergeoStat", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw UpdateError("GitHub answered with status \(status).")
        }
        return data
    }

    // The newer release, or nil when this copy is up to date.
    static func latest() async throws -> Update? {
        let data = try await fetch(feed)
        guard let current = currentVersion, let update = release(from: data), isNewer(update.version, than: current) else { return nil }
        return update
    }

    static func isSigned(_ data: Data, signature: Data) -> Bool {
        guard let raw = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let text = String(data: signature, encoding: .utf8),
              let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(bytes, for: data)
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        // A tool that hangs must not leave the app saying "Updating…" for good.
        guard finished.wait(timeout: .now() + 120) == .success else {
            process.terminate()
            throw UpdateError("Unpacking the download took too long.")
        }
        guard process.terminationStatus == 0 else { throw UpdateError("The downloaded app did not pass its checks.") }
    }

    // Downloads, verifies and puts the new app where `bundle` is. The old one stays untouched on any failure.
    // `wanted` is asked once more just before the swap: the download takes long enough for a change of mind.
    static func install(_ update: Update, over bundle: URL, wanted: @MainActor () -> Bool = { true }) async throws {
        let files = FileManager.default
        guard bundle.pathExtension == "app", !bundle.path.contains("/AppTranslocation/"),
              files.isWritableFile(atPath: bundle.deletingLastPathComponent().path) else {
            throw UpdateError("This copy cannot replace itself. Move SergeoStat to the Applications folder and open it again.")
        }
        // A folder on the same volume as the app, so the swap is a single move.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        defer { try? files.removeItem(at: work) }

        let archive = try await fetch(update.archive)
        let signature = try await fetch(update.signature)
        guard isSigned(archive, signature: signature) else { throw UpdateError("The signature of the download is wrong.") }
        let zip = work.appendingPathComponent("update.zip"), unpacked = work.appendingPathComponent("unpacked")
        try archive.write(to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])

        let app = unpacked.appendingPathComponent("SergeoStat.app")
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        // The version inside must match, so an old signed archive cannot pass for a new release.
        guard info?["CFBundleIdentifier"] as? String == identifier,
              info?["CFBundleShortVersionString"] as? String == update.version else {
            throw UpdateError("The download is not SergeoStat \(update.version).")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard await wanted() else { throw CancellationError() }
        _ = try files.replaceItemAt(bundle, withItemAt: app)
    }

    // Opens the app again once this process has gone.
    static func openAfterQuit(_ bundle: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Process id and path are arguments, never part of the script text.
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                             "sh", String(ProcessInfo.processInfo.processIdentifier), bundle.path]
        try process.run()
    }
}
