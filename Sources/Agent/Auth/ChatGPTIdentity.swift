import Foundation
import CryptoKit
import Security

enum ChatGPTIdentity {
    struct KeySet: Decodable, Sendable {
        let keys: [Key]
        struct Key: Decodable, Sendable {
            let kty: String
            let kid: String
            let use: String?
            let alg: String?
            let n: String?
            let e: String?
        }
    }
    struct Claims: Decodable, Sendable {
        let iss: String
        let sub: String
        let aud: Audience
        let azp: String?
        let exp: Double
        let iat: Double
        let nbf: Double?
        let nonce: String?
        let email: String?
        let email_verified: Bool?
        enum Audience: Decodable, Sendable {
            case values([String])
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let value = try? c.decode(String.self) { self = .values([value]) }
                else { self = .values(try c.decode([String].self)) }
            }
            var values: [String] { switch self { case .values(let value): value } }
        }
    }
    private struct Header: Decodable { let alg: String; let kid: String; let crit: [String]? }

    static func verify(_ jwt: String, keys: KeySet, clientID: String, nonce: String?, now: Date) throws -> Claims {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let headerData = decode(parts[0]), let payload = decode(parts[1]),
              let signature = decode(parts[2]),
              let header = try? JSONDecoder().decode(Header.self, from: headerData),
              header.alg == "RS256", header.crit?.isEmpty != false else { throw ChatGPTAuthError.identity }
        let matches = keys.keys.filter { $0.kid == header.kid && $0.kty == "RSA" && ($0.use == nil || $0.use == "sig") && ($0.alg == nil || $0.alg == "RS256") }
        guard matches.count == 1, let modulus = matches[0].n.flatMap(decode), modulus.count >= 256,
              let exponent = matches[0].e.flatMap(decode), !exponent.isEmpty else { throw ChatGPTAuthError.identity }
        let keyData = der(0x30, integer(modulus) + integer(exponent))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(keyData as CFData, attributes, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil),
              let claims = try? JSONDecoder().decode(Claims.self, from: payload),
              claims.iss == "https://auth.openai.com", !claims.sub.isEmpty,
              claims.aud.values.contains(clientID),
              (claims.aud.values.count == 1 || claims.azp == clientID),
              (claims.azp == nil || claims.azp == clientID),
              claims.exp > now.timeIntervalSince1970, claims.iat <= now.timeIntervalSince1970 + 60,
              (claims.nbf ?? 0) <= now.timeIntervalSince1970 + 60,
              nonce == nil || claims.nonce == nonce else { throw ChatGPTAuthError.identity }
        return claims
    }

    static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw ChatGPTAuthError.identity }
        return encode(Data(bytes))
    }
    static func challenge(_ verifier: String) -> String { encode(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func decode(_ value: String) -> Data? {
        guard value.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let base = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: base + String(repeating: "=", count: (4 - base.count % 4) % 4))
    }
    private static func integer(_ bytes: Data) -> Data {
        var value = Data(bytes.drop(while: { $0 == 0 }))
        if value.isEmpty { value = Data([0]) }
        if value[0] & 0x80 != 0 { value.insert(0, at: 0) }
        return der(0x02, value)
    }
    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        var size = body.count, length = [UInt8]()
        repeat { length.insert(UInt8(size & 255), at: 0); size >>= 8 } while size > 0
        return Data([tag] + (body.count < 128 ? [UInt8(body.count)] : [0x80 | UInt8(length.count)] + length)) + body
    }
}
