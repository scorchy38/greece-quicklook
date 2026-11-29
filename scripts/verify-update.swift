// Checks an update's EdDSA signature against the public key embedded in the app being shipped.
//     swift scripts/verify-update.swift <SUPublicEDKey> <signature> <path/to/Greece.dmg>
import CryptoKit
import Foundation

guard CommandLine.arguments.count == 4,
      let keyData = Data(base64Encoded: CommandLine.arguments[1]),
      let signature = Data(base64Encoded: CommandLine.arguments[2]) else {
    fputs("usage: verify-update.swift PUBLIC-KEY SIGNATURE FILE\n", stderr)
    exit(2)
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
let payload = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]), options: .mappedIfSafe)
guard key.isValidSignature(signature, for: payload) else {
    fputs("The update's signature doesn't match the public key embedded in the app.\n", stderr)
    exit(1)
}
