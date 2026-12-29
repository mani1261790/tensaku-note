// Usage: swift scripts/verify-update.swift <old or installed app> <new local ZIP>
import CryptoKit
import Foundation

func require(_ condition:Bool, _ message:String) throws {
    if !condition { throw NSError(domain:"UpdateCheck",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
}

try require(CommandLine.arguments.count == 3, "Pass an app bundle and the published ZIP.")
let host = Bundle(url:URL(fileURLWithPath:CommandLine.arguments[1]))
let local = URL(fileURLWithPath:CommandLine.arguments[2])
guard let feed = host?.object(forInfoDictionaryKey:"SUFeedURL") as? String,
      let url = URL(string:feed),url.scheme == "https",
      let encodedKey = host?.object(forInfoDictionaryKey:"SUPublicEDKey") as? String,
      let keyData = Data(base64Encoded:encodedKey) else { fatalError("Missing appcast URL or public key") }
let xml = try XMLDocument(data:Data(contentsOf:url))
guard let item = try xml.nodes(forXPath:"/rss/channel/item[1]").first as? XMLElement,
      let enclosure = item.elements(forName:"enclosure").first,
      let location = enclosure.attribute(forName:"url")?.stringValue,
      let download = URL(string:location),download.scheme == "https",
      let length = enclosure.attribute(forName:"length")?.stringValue,
      let encoded = enclosure.attributes?.first(where:{ $0.localName == "edSignature" })?.stringValue,
      let signature = Data(base64Encoded:encoded) else { fatalError("Missing signed enclosure") }
let archive = try Data(contentsOf:download)
let key = try Curve25519.Signing.PublicKey(rawRepresentation:keyData)
try require(download.lastPathComponent == local.lastPathComponent,"Unexpected asset filename")
try require(archive.count == Int(length),"Wrong enclosure length")
try require(key.isValidSignature(signature,for:archive),"Update signature did not match host public key")
try require(archive == Data(contentsOf:local),"Remote archive differs from local archive")
print("PASS: signed update matches local archive at",location)

// Inspect the signed download without leaving a second application in the project.
func checkDownloadedApp(_ data: Data) throws {
    let files = FileManager.default
    let work = files.temporaryDirectory.appendingPathComponent("Tensaku-\(UUID().uuidString).noindex")
    try files.createDirectory(at:work,withIntermediateDirectories:false)
    defer {
        do { try files.removeItem(at:work) }
        catch { fputs("Could not remove \(work.path): \(error)\n",stderr) }
    }
    func run(_ tool:String, _ arguments:[String]) throws {
        let process=Process()
        process.executableURL=URL(fileURLWithPath:tool)
        process.arguments=arguments
        try process.run()
        process.waitUntilExit()
        try require(process.terminationStatus == 0,"\(tool) failed")
    }
    let zip=work.appendingPathComponent("download.zip")
    let app=work.appendingPathComponent("添削ノート.app")
    try data.write(to:zip)
    try run("/usr/bin/ditto",["-x","-k",zip.path,work.path])
    // Gatekeeper may register the copy it just assessed. Remove that path only.
    let registry="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    defer {
        if files.isExecutableFile(atPath:registry) {
            try? run(registry,["-u",app.path])
        }
    }
    try run("/usr/bin/codesign",["--verify","--deep","--strict",app.path])
    try run("/usr/sbin/spctl",["--assess","--type","execute",app.path])
    try run("/usr/bin/xcrun",["stapler","validate",app.path])
    try require(Bundle(url:app)?.bundleIdentifier == "io.github.mani1261790.TensakuNote","Unexpected bundle identifier")
}
try checkDownloadedApp(archive)
print("PASS: downloaded app signature, Gatekeeper and stapled ticket")
