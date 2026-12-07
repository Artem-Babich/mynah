// SPDX-License-Identifier: GPL-3.0-or-later
// Check a Sparkle EdDSA signature against a public key, the way an installed Mynah does (R55):
//   swift scripts/check-ed-signature.swift <SUPublicEDKey> <file> <signature>
// release.sh runs it with the key from resources/Info.plist, so a release signed with any other
// private key fails before it is published.
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4,
      let keyData = Data(base64Encoded: args[1]),
      let signature = Data(base64Encoded: args[3]),
      let file = FileManager.default.contents(atPath: args[2]) else {
    FileHandle.standardError.write(Data("usage: check-ed-signature.swift <public-key> <file> <signature>\n".utf8))
    exit(2)
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
guard key.isValidSignature(signature, for: file) else {
    FileHandle.standardError.write(Data("EdDSA signature does not match SUPublicEDKey\n".utf8))
    exit(1)
}
print("EdDSA signature matches SUPublicEDKey")
