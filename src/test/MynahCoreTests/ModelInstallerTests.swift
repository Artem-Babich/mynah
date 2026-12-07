// SPDX-License-Identifier: GPL-3.0-or-later
// User story: when I choose a tinyasr model, Mynah downloads its files once and keeps them in
// Application Support. A file that arrives damaged or tampered with is never used or kept, so a
// bad download can be retried instead of breaking recognition. Files already on disk are not
// downloaded again. (R48)

import CryptoKit
import Foundation
import Testing
@testable import MynahCore

@Suite("Speech models: installing downloaded files")
struct ModelInstallerTests {
    /// `printf 'tinyasr model bytes\n' | gzip -n`
    private let gz = Data([
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0x2b, 0xc9, 0xcc, 0xab, 0x4c, 0x2c, 0x2e, 0x52,
        0xc8, 0xcd, 0x4f, 0x49, 0xcd, 0x51, 0x48, 0xaa, 0x2c, 0x49, 0x2d, 0xe6, 0x02, 0x00, 0xf1, 0x1e, 0x0e, 0xf4,
        0x14, 0x00, 0x00, 0x00,
    ])
    private let unpacked = Data("tinyasr model bytes\n".utf8)

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mynah-models-\(UUID().uuidString)")
    }

    private func file(_ name: String, for data: Data) -> ModelFile {
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return ModelFile(name: name, url: URL(string: "https://example.com/\(name).gz")!, sha256: hex,
                         compressedBytes: data.count)
    }

    @Test("a verified download is unpacked and stored under the file's name")
    func installs() throws {
        let dir = tempDir()
        try ModelInstaller.install(gz, as: file("en-ru-uk.tzf", for: gz), into: dir)
        #expect(try Data(contentsOf: dir.appendingPathComponent("en-ru-uk.tzf")) == unpacked)
    }

    @Test("a download whose SHA-256 does not match is rejected and nothing is written")
    func checksumMismatch() {
        let dir = tempDir()
        let expected = file("en-ru-uk.tzf", for: Data("something else".utf8))
        #expect(throws: ModelInstaller.InstallError.checksumMismatch) {
            try ModelInstaller.install(gz, as: expected, into: dir)
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("en-ru-uk.tzf").path))
    }

    @Test("a damaged archive is rejected and nothing is written, even if its checksum was listed")
    func damagedArchive() {
        let dir = tempDir()
        var broken = gz
        broken[broken.count - 3] ^= 0xff  // stored length no longer matches the content
        #expect(throws: ModelInstaller.InstallError.badArchive) {
            try ModelInstaller.install(broken, as: file("en-ru-uk.tzf", for: broken), into: dir)
        }
        #expect(throws: ModelInstaller.InstallError.badArchive) {
            try ModelInstaller.install(Data("not gzip".utf8), as: file("x.tzf", for: Data("not gzip".utf8)), into: dir)
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("en-ru-uk.tzf").path))
    }

    @Test("only files that are not on disk yet are downloaded; Parakeet needs none from Mynah")
    func missingFiles() throws {
        let dir = tempDir()
        let model = SpeechModel.tinyasrEnRuUk
        #expect(ModelInstaller.missingFiles(of: model, in: dir).map(\.name) == ["en-ru-uk.tzf", "silero_vad.onnx"])

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("vad".utf8).write(to: dir.appendingPathComponent("silero_vad.onnx"))
        #expect(ModelInstaller.missingFiles(of: model, in: dir).map(\.name) == ["en-ru-uk.tzf"])
        #expect(ModelInstaller.missingFiles(of: .tinyasrBgSrHrBsSlMk, in: dir).map(\.name) == ["bg-sr-hr-bs-sl-mk.tzf"])

        try Data("asr".utf8).write(to: dir.appendingPathComponent("en-ru-uk.tzf"))
        #expect(ModelInstaller.missingFiles(of: model, in: dir).isEmpty)
        #expect(ModelInstaller.missingFiles(of: .parakeetV3, in: dir).isEmpty)
    }
}
