// SPDX-License-Identifier: GPL-3.0-or-later
// User story: once installed, Mynah keeps itself up to date. At launch and then every hour (0.8.0; was: once a day) it looks for a new
// version on its own, and when there is one it asks me before installing — unless I turned on
// «Install updates automatically» in Settings (0.8.4; was: never installs silently). I can also
// check right away from the menu-bar menu.
// The feed lives on the latest GitHub Release, and every update is signed, so Mynah only
// installs builds made by its author. Homebrew knows the app updates itself and leaves it alone.
// These specs pin the shipped configuration: Info.plist (read by Sparkle), the appcast template
// (filled in by scripts/release.sh) and the Homebrew cask template. (R54, R55, R56)

import Foundation
import Testing
@testable import MynahCore

@Suite("Updates (Sparkle)")
struct UpdatesTests {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("resources/Info.plist"))
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func resource(_ name: String) throws -> String {
        try String(contentsOf: Self.repo.appendingPathComponent("resources/\(name)"), encoding: .utf8)
    }

    @Test("Mynah checks for updates automatically, every hour (Sparkle's minimum), without asking whether it may")
    func dailyAutomaticCheck() throws {
        let info = try infoPlist()
        #expect(info["SUEnableAutomaticChecks"] as? Bool == true)
        #expect(info["SUScheduledCheckInterval"] as? Int == 3_600)
    }

    @Test("automatic installs can be turned on in Settings (0.8.4), but a fresh install asks before installing")
    func asksUnlessTurnedOn() throws {
        let info = try infoPlist()
        #expect(info["SUAllowsAutomaticUpdates"] as? Bool == true)
        #expect(info["SUAutomaticallyUpdate"] as? Bool != true)
    }

    @Test("the feed is appcast.xml on the latest GitHub Release")
    func feedURL() throws {
        #expect(try infoPlist()["SUFeedURL"] as? String
            == "https://github.com/Artem-Babich/mynah/releases/latest/download/appcast.xml")
    }

    @Test("the app carries the public EdDSA key that every update must be signed with")
    func publicKey() throws {
        let key = try #require(try infoPlist()["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: key)?.count == 32)
    }

    @Test("a filled-in appcast offers the release's DMG (the one the cask installs) with its version, signature, size and minimum macOS")
    func appcastEntry() throws {
        let filled = try resource("appcast.xml.template")
            .replacingOccurrences(of: "__VERSION__", with: "1.2.3")
            .replacingOccurrences(of: "__ED_SIGNATURE__", with: "c2lnbmF0dXJl")
            .replacingOccurrences(of: "__LENGTH__", with: "4242")
            .replacingOccurrences(of: "__PUB_DATE__", with: "Mon, 07 Dec 2026 12:00:00 +0000")
        #expect(!filled.contains("__"), "every placeholder is filled by release.sh")
        let doc = try XMLDocument(xmlString: filled)
        let item = try #require(try doc.nodes(forXPath: "/rss/channel/item").first as? XMLElement)
        let enclosure = try #require(item.elements(forName: "enclosure").first)
        #expect(enclosure.attribute(forName: "url")?.stringValue
            == "https://github.com/Artem-Babich/mynah/releases/download/v1.2.3/Mynah-1.2.3.dmg")
        // The same notarized DMG the Homebrew cask downloads.
        let caskURL = try #require(try resource("mynah.rb.template").split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("url ") })
        #expect(caskURL.replacingOccurrences(of: "#{version}", with: "1.2.3")
            == #"url "https://github.com/Artem-Babich/mynah/releases/download/v1.2.3/Mynah-1.2.3.dmg""#)
        #expect(enclosure.attribute(forName: "sparkle:edSignature")?.stringValue == "c2lnbmF0dXJl")
        #expect(enclosure.attribute(forName: "length")?.stringValue == "4242")
        #expect(item.elements(forName: "sparkle:version").first?.stringValue == "1.2.3")
        #expect(item.elements(forName: "sparkle:shortVersionString").first?.stringValue == "1.2.3")
        #expect(item.elements(forName: "sparkle:minimumSystemVersion").first?.stringValue
            == (try infoPlist()["LSMinimumSystemVersion"] as? String))
    }

    @Test("the Homebrew cask declares that the app updates itself, so brew upgrade leaves it alone")
    func caskAutoUpdates() throws {
        let lines = try resource("mynah.rb.template").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("auto_updates true"))
    }

    @Test("the menu item reads «Check for Updates…» in English and «Проверить обновления…» in Russian")
    func menuLabel() {
        #expect(L.t(.menuCheckForUpdates, .en) == "Check for Updates…")
        #expect(L.t(.menuCheckForUpdates, .ru) == "Проверить обновления…")
    }
}
