import CryptoKit
import Foundation

// Both the release Mac and CI verify the same bytes. Only the release Mac signs.
struct FeedError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func file(_ path: String) -> URL { URL(fileURLWithPath: path) }

struct Feed {
    let key: Curve25519.Signing.PublicKey
    let identifier: String
    let version: String
    let build: Int
    let minimum: String

    init(plist: String) throws {
        let info =
            try PropertyListSerialization.propertyList(from: Data(contentsOf: file(plist)), format: nil)
            as? [String: Any]
        guard let identifier = info?["CFBundleIdentifier"] as? String,
            let version = info?["CFBundleShortVersionString"] as? String,
            version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
            let number = info?["CFBundleVersion"] as? String, let build = Int(number), build > 0,
            let minimum = info?["LSMinimumSystemVersion"] as? String,
            let encoded = info?["SUPublicEDKey"] as? String, let bytes = Data(base64Encoded: encoded)
        else { throw FeedError("Missing or invalid bundle metadata and signing key.") }
        self.identifier = identifier
        self.version = version
        self.build = build
        self.minimum = minimum
        key = try Curve25519.Signing.PublicKey(rawRepresentation: bytes)
    }

    var archiveURL: String {
        "https://github.com/Alexander6060/Branchy/releases/download/v\(version)/Branchy-macOS-universal.zip"
    }

    func validateArchive(_ path: String, signature: String) throws -> Int {
        let data = try Data(contentsOf: file(path), options: .mappedIfSafe)
        guard let sig = Data(base64Encoded: signature), key.isValidSignature(sig, for: data) else {
            throw FeedError("The archive signature does not match the public key in Info.plist.")
        }
        return data.count
    }

    func write(to path: String, archive: String, signature: String, notes: String) throws {
        let size = try validateArchive(archive, signature: signature)
        let text = try String(contentsOf: file(notes), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw FeedError("Supply release notes.") }
        let description = XMLElement(name: "description", stringValue: text)
        description.addAttribute(XMLNode.attribute(withName: "sparkle:format", stringValue: "plain-text") as! XMLNode)
        let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <title>Branchy</title>
                <sparkle:bundleIdentifier>\(identifier)</sparkle:bundleIdentifier>
                <item>
                  <title>Branchy \(version)</title>
                  <sparkle:version>\(build)</sparkle:version>
                  <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
                  <sparkle:minimumSystemVersion>\(minimum)</sparkle:minimumSystemVersion>
                  \(description.xmlString)
                  <enclosure url="\(archiveURL)" length="\(size)" type="application/octet-stream" sparkle:edSignature="\(signature)" />
                </item>
              </channel>
            </rss>
            """
        try xml.write(to: file(path), atomically: true, encoding: .utf8)
    }

    // Sparkle appends this trailer after the signed XML. Authenticate before parsing.
    func read(_ path: String) throws -> XMLElement {
        let data = try Data(contentsOf: file(path))
        let marker = Data("<!-- sparkle-signatures:\n".utf8)
        guard let trailer = data.range(of: marker, options: .backwards),
            let block = String(data: data[trailer.upperBound...], encoding: .utf8),
            let first = block.split(separator: "\n").first, first.hasPrefix("edSignature: "),
            let signature = Data(base64Encoded: String(first.dropFirst("edSignature: ".count))),
            block == "\(first)\nlength: \(trailer.lowerBound)\n-->\n",
            key.isValidSignature(signature, for: data[..<trailer.lowerBound])
        else { throw FeedError("Invalid feed signature in \(path).") }

        let xml = try XMLDocument(data: data[..<trailer.lowerBound], options: .nodeLoadExternalEntitiesNever)
        guard let rss = xml.rootElement(), rss.name == "rss",
            let channel = rss.elements(forName: "channel").first,
            channel.elements(forName: "sparkle:bundleIdentifier").first?.stringValue == identifier
        else { throw FeedError("Unexpected appcast or application identifier.") }
        return channel
    }

    func verify(_ path: String, archive: String, tag: String, previous: String) throws {
        let items = try read(path).elements(forName: "item")
        guard tag == "v" + version, items.count == 1, let item = items.first,
            item.elements(forName: "sparkle:version").first?.stringValue == String(build),
            item.elements(forName: "sparkle:shortVersionString").first?.stringValue == version,
            item.elements(forName: "sparkle:minimumSystemVersion").first?.stringValue == minimum,
            let enclosure = item.elements(forName: "enclosure").first,
            enclosure.attribute(forName: "url")?.stringValue == archiveURL,
            let signature = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
            let length = enclosure.attribute(forName: "length")?.stringValue,
            try validateArchive(archive, signature: signature) == Int(length)
        else { throw FeedError("Release, feed and archive must identify the same build.") }
        let published = try read(previous).elements(forName: "item")
        for entry in published {
            guard let number = entry.elements(forName: "sparkle:version").first?.stringValue,
                let prior = Int(number), build > prior
            else { throw FeedError("The build number must increase with each release.") }
        }
    }
}

do {
    let args = CommandLine.arguments
    guard args.count >= 4 else { throw FeedError("Specify an action, Info.plist and feed path.") }
    let feed = try Feed(plist: args[2])
    switch (args[1], args.count) {
    case ("check", 4):
        _ = try feed.read(args[3])
    case ("create", 7):
        try feed.write(to: args[3], archive: args[4], signature: args[5], notes: args[6])
    case ("verify", 7):
        try feed.verify(args[3], archive: args[4], tag: args[5], previous: args[6])
    default:
        throw FeedError("Expected check, create or verify with the required arguments.")
    }
} catch {
    FileHandle.standardError.write(Data("Update feed error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
