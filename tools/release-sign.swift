// Signs release archives so that installed copies accept them. The private key stays in this Mac's keychain.
//   swift tools/release-sign.swift keygen           creates the key once and prints the public half
//   swift tools/release-sign.swift sign <zip>       writes <zip>.sig
//   swift tools/release-sign.swift verify <zip>     checks <zip>.sig against the key in the app
import CryptoKit
import Foundation

let service = "sergeostat-update-signing"

func fail(_ message: String) -> Never { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1) }

func security(_ arguments: [String], input: String? = nil) -> (status: Int32, output: String) {
    let process = Process(), out = Pipe(), into = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = arguments
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    process.standardInput = into
    do { try process.run() } catch { fail("\(error)") }
    if let input { into.fileHandleForWriting.write(Data(input.utf8)) }
    try? into.fileHandleForWriting.close()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

func storedKey() -> Curve25519.Signing.PrivateKey? {
    let found = security(["find-generic-password", "-s", service, "-w"])
    guard found.status == 0, let raw = Data(base64Encoded: found.output) else { return nil }
    return try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "keygen":
    if storedKey() == nil {
        let key = Curve25519.Signing.PrivateKey()
        // Passed on standard input, so the key never shows in the process list.
        _ = security(["-i"], input: "add-generic-password -s \(service) -a SergeoStat -w \(key.rawRepresentation.base64EncodedString())\n")
    }
    guard let key = storedKey() else { fail("Could not store the key in the keychain.") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard arguments.count == 2, let data = FileManager.default.contents(atPath: arguments[1]) else { fail("Usage: sign <zip>") }
    guard let key = storedKey() else { fail("No signing key in the keychain.") }
    do {
        try Data(key.signature(for: data).base64EncodedString().utf8).write(to: URL(fileURLWithPath: arguments[1] + ".sig"))
    } catch { fail("\(error)") }
    print("Signed \(arguments[1])")
case "verify":
    guard arguments.count == 2, let data = FileManager.default.contents(atPath: arguments[1]),
          let text = try? String(contentsOfFile: arguments[1] + ".sig", encoding: .utf8),
          let signature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let source = try? String(contentsOfFile: "Sources/SergeoStat/Updater.swift", encoding: .utf8),
          let match = source.firstMatch(of: #/publicKey = "([^"]+)"/#),
          let raw = Data(base64Encoded: String(match.1)),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { fail("Run from the project folder: verify <zip>") }
    guard key.isValidSignature(signature, for: data) else { fail("Signature does NOT match the key in the app.") }
    print("Signature matches the key in the app.")
default:
    fail("Usage: swift tools/release-sign.swift keygen | sign <zip> | verify <zip>")
}
