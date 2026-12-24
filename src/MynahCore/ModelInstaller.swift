// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import Foundation

/// Checks and stores downloaded model files (R48). The network part lives in MynahEngine.
public enum ModelInstaller {
    public enum InstallError: Error, Equatable, LocalizedError {
        case checksumMismatch, badArchive
        public var errorDescription: String? {
            switch self {
            case .checksumMismatch: return L.t(.errDownloadChecksum)
            case .badArchive: return L.t(.errDownloadArchive)
            }
        }
    }

    /// Files of `model` that are not in `directory` yet.
    public static func missingFiles(of model: SpeechModel, in directory: URL) -> [ModelFile] {
        model.files.filter { !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.name).path) }
    }

    /// Verifies the downloaded .gz against `file.sha256`, unpacks it and writes it atomically,
    /// so a damaged download never leaves a file that would count as installed.
    public static func install(_ downloaded: Data, as file: ModelFile, into directory: URL) throws {
        let hex = SHA256.hash(data: downloaded).map { String(format: "%02x", $0) }.joined()
        guard hex == file.sha256.lowercased() else { throw InstallError.checksumMismatch }
        let content = try gunzip(downloaded)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try content.write(to: directory.appendingPathComponent(file.name), options: .atomic)
    }

    public static func isInstalled(_ file: ModelFile, in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(file.name).path)
    }

    /// Large uncompressed files (the polish model, R58): verifies the downloaded file against `file.sha256`
    /// while reading it in chunks, then moves it into place. The download is deleted either way.
    public static func installFile(at downloaded: URL, as file: ModelFile, into directory: URL) throws {
        defer { try? FileManager.default.removeItem(at: downloaded) }
        let handle = try FileHandle(forReadingFrom: downloaded)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        let hex = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard hex == file.sha256.lowercased() else { throw InstallError.checksumMismatch }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(file.name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: downloaded, to: target)
    }

    /// Single-member gzip (RFC 1952) → raw bytes. Foundation's `.zlib` decoder reads the raw DEFLATE body.
    static func gunzip(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count >= 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw InstallError.badArchive }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0 {  // FEXTRA
            guard i + 2 <= b.count else { throw InstallError.badArchive }
            i += 2 + Int(b[i]) + Int(b[i + 1]) << 8
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {  // FNAME, FCOMMENT: zero-terminated
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 0x02 != 0 { i += 2 }  // FHCRC
        guard i <= b.count - 8 else { throw InstallError.badArchive }
        let body = data.subdata(in: data.startIndex + i ..< data.startIndex + b.count - 8)
        guard let out = try? (body as NSData).decompressed(using: .zlib) as Data else { throw InstallError.badArchive }
        let n = b.count
        let size = UInt32(b[n - 4]) | UInt32(b[n - 3]) << 8 | UInt32(b[n - 2]) << 16 | UInt32(b[n - 1]) << 24
        guard UInt32(truncatingIfNeeded: out.count) == size else { throw InstallError.badArchive }
        return out
    }
}
