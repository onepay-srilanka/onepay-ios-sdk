import Foundation
import Security

/// Encrypts card details and FriMi phone numbers for the Onepay services.
///
/// The card service expects the JSON
/// `{"month":"12","year":"39","nameOnCard":"JOHN DOE","number":"…","securityCode":"123"}`
/// encrypted with its RSA public key and base64 encoded. The service (Go
/// `rsa.DecryptOAEP(sha1.New(), …)`) uses OAEP with SHA-1 and MGF1-SHA-1; any
/// other hash fails to decrypt. Only the ciphertext ever leaves the device.
public enum CardEncryption {
    public enum Failure: Error, Equatable {
        case invalidPublicKey
        case tooLong
        case encryptionFailed
    }

    /// The base64 ciphertext of `card`.
    public static func encryptCard(_ card: CardDetails, publicKeyPEM: String) throws -> String {
        let json: JSON = .object([
            ("month", .string(String(format: "%02d", card.expiryMonth))),
            ("year", .string(String(format: "%02d", card.expiryYear % 100))),
            ("nameOnCard", .string(cleanName(card.holderName))),
            ("number", .string(card.number)),
            ("securityCode", .string(card.cvv)),
        ])
        return try encrypt(Data(json.encoded.utf8), publicKeyPEM: publicKeyPEM)
    }

    /// The FriMi service decrypts with the same scheme and then parses JSON,
    /// so the plaintext is the quoted string `"0772121315"`; bare digits would
    /// be read as a number and fail.
    public static func encryptPhoneNumber(_ phone: String, publicKeyPEM: String) throws -> String {
        try encrypt(Data(JSON.string(phone).encoded.utf8), publicKeyPEM: publicKeyPEM)
    }

    /// Upper-case, single spaces, at most 45 characters (the OAEP block is
    /// small: 214 bytes for a 2048-bit key with SHA-1).
    static func cleanName(_ name: String?) -> String {
        let words = (name ?? "").split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").uppercased().prefix(45))
    }

    static func encrypt(_ plain: Data, publicKeyPEM: String) throws -> String {
        let key = try publicKey(fromPEM: publicKeyPEM)
        let algorithm = SecKeyAlgorithm.rsaEncryptionOAEPSHA1
        guard SecKeyIsAlgorithmSupported(key, .encrypt, algorithm) else { throw Failure.encryptionFailed }
        // OAEP-SHA1 fits k - 2*20 - 2 bytes.
        let maxLength = SecKeyGetBlockSize(key) - 42
        guard plain.count <= maxLength else { throw Failure.tooLong }
        var error: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(key, algorithm, plain as CFData, &error) as Data? else {
            throw Failure.encryptionFailed
        }
        return cipher.base64EncodedString()
    }

    /// Parses an X.509 `SubjectPublicKeyInfo` PEM (`BEGIN PUBLIC KEY`).
    /// `SecKeyCreateWithData` wants the inner PKCS#1 `RSAPublicKey`, so the
    /// SPKI wrapper is removed first.
    static func publicKey(fromPEM pem: String) throws -> SecKey {
        let body = pem
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .filter { !$0.isWhitespace }
        guard let der = Data(base64Encoded: body), let pkcs1 = pkcs1(fromSPKI: [UInt8](der)) else {
            throw Failure.invalidPublicKey
        }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(Data(pkcs1) as CFData, attributes as CFDictionary, &error) else {
            throw Failure.invalidPublicKey
        }
        return key
    }

    /// `SEQUENCE { SEQUENCE algorithm, BIT STRING { 0x00, RSAPublicKey } }`
    /// → the `RSAPublicKey` bytes.
    static func pkcs1(fromSPKI der: [UInt8]) -> [UInt8]? {
        var reader = DERReader(bytes: der)
        guard let spki = reader.read(tag: 0x30) else { return nil }
        var inner = DERReader(bytes: spki)
        guard inner.read(tag: 0x30) != nil, let bits = inner.read(tag: 0x03), bits.first == 0x00 else {
            return nil
        }
        let key = Array(bits.dropFirst())
        // Must itself be a SEQUENCE (modulus, exponent).
        var check = DERReader(bytes: key)
        return check.read(tag: 0x30) != nil ? key : nil
    }
}

/// Reads definite-length DER elements.
struct DERReader {
    let bytes: [UInt8]
    var offset = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    /// The contents of the next element when it has `tag`.
    mutating func read(tag: UInt8) -> [UInt8]? {
        guard offset < bytes.count, bytes[offset] == tag else { return nil }
        var i = offset + 1
        guard i < bytes.count else { return nil }
        var length = Int(bytes[i])
        i += 1
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count > 0, count <= 4, i + count <= bytes.count else { return nil }
            length = 0
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[i])
                i += 1
            }
        }
        guard i + length <= bytes.count else { return nil }
        offset = i + length
        return Array(bytes[i..<(i + length)])
    }
}
