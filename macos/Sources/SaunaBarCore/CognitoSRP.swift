import CryptoKit
import Foundation

public struct CognitoTokens: Codable, Sendable, Equatable {
    public let idToken: String
    public let accessToken: String
    public let refreshToken: String?

    public init(idToken: String, accessToken: String, refreshToken: String?) {
        self.idToken = idToken
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

public enum CognitoError: LocalizedError, Sendable {
    case invalidCredentials(String)
    case challengeUnsupported(String)
    case networkError(String)
    case invalidResponse(String)
    case cryptoError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials(let msg): return msg
        case .challengeUnsupported(let name): return "Unsupported sign-in challenge: \(name)"
        case .networkError(let msg): return msg
        case .invalidResponse(let msg): return "Unexpected auth response: \(msg)"
        case .cryptoError(let msg): return "Crypto error: \(msg)"
        }
    }
}

/// Pure-Swift AWS Cognito SRP-6a authentication client matching `pycognito` / `amazon-cognito-identity-js`.
public final class CognitoSRPClient: Sendable {
    public static let nHex =
        "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1" +
        "29024E088A67CC74020BBEA63B139B22514A08798E3404DD" +
        "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245" +
        "E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED" +
        "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D" +
        "C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F" +
        "83655D23DCA3AD961C62F356208552BB9ED529077096966D" +
        "670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B" +
        "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9" +
        "DE2BCBF6955817183995497CEA956AE515D2261898FA0510" +
        "15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64" +
        "ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7" +
        "ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6B" +
        "F12FFA06D98A0864D87602733EC86A64521F2B18177B200C" +
        "BBE117577A615D6C770988C0BAD946E208E24FA074E5AB31" +
        "43DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF"
    public static let gHex = "2"
    private static let infoBits = Data("Caldera Derived Key".utf8)

    public let region: String
    public let userPoolId: String
    public let clientId: String
    private let session: URLSession

    public init(region: String, userPoolId: String, clientId: String, session: URLSession = .shared) {
        self.region = region
        self.userPoolId = userPoolId
        self.clientId = clientId
        self.session = session
    }

    private var endpointURL: URL {
        URL(string: "https://cognito-idp.\(region).amazonaws.com/")!
    }

    private var poolName: String {
        if let idx = userPoolId.firstIndex(of: "_") {
            return String(userPoolId[userPoolId.index(after: idx)...])
        }
        return userPoolId
    }

    // MARK: - Public Auth API

    public func authenticate(username: String, password: String) async throws -> CognitoTokens {
        let bigN = BigUInt(hex: Self.nHex)!
        let valG = BigUInt(hex: Self.gHex)!
        let smallA = Self.randomSmallA(modulus: bigN)
        let largeA = valG.powMod(smallA, modulus: bigN)

        guard !(largeA % bigN).isZero else {
            throw CognitoError.cryptoError("SRP safety check failed for A")
        }

        // Step 1: InitiateAuth (USER_SRP_AUTH)
        let initBody: [String: Any] = [
            "AuthFlow": "USER_SRP_AUTH",
            "ClientId": clientId,
            "AuthParameters": [
                "USERNAME": username,
                "SRP_A": largeA.hexString,
            ],
        ]

        let initJSON = try await postCognito(target: "AWSCognitoIdentityProviderService.InitiateAuth", body: initBody)

        guard let challengeName = initJSON["ChallengeName"] as? String else {
            throw CognitoError.invalidResponse("Missing ChallengeName")
        }
        guard challengeName == "PASSWORD_VERIFIER" else {
            throw CognitoError.challengeUnsupported(challengeName)
        }
        guard let params = initJSON["ChallengeParameters"] as? [String: String],
              let userIdForSRP = params["USER_ID_FOR_SRP"],
              let saltHex = params["SALT"],
              let srpBHex = params["SRP_B"],
              let secretBlockB64 = params["SECRET_BLOCK"]
        else {
            throw CognitoError.invalidResponse("Missing PASSWORD_VERIFIER challenge parameters")
        }

        let internalUsername = params["USERNAME"] ?? username
        let timestamp = Self.cognitoTimestamp(Date())

        let signature = try Self.computePasswordClaimSignature(
            poolName: poolName,
            userIdForSRP: userIdForSRP,
            password: password,
            smallA: smallA,
            largeA: largeA,
            srpBHex: srpBHex,
            saltHex: saltHex,
            secretBlockB64: secretBlockB64,
            timestamp: timestamp
        )

        // Step 2: RespondToAuthChallenge
        var respondBody: [String: Any] = [
            "ClientId": clientId,
            "ChallengeName": "PASSWORD_VERIFIER",
            "ChallengeResponses": [
                "USERNAME": internalUsername,
                "TIMESTAMP": timestamp,
                "PASSWORD_CLAIM_SECRET_BLOCK": secretBlockB64,
                "PASSWORD_CLAIM_SIGNATURE": signature,
            ],
        ]
        if let sessionToken = initJSON["Session"] as? String {
            respondBody["Session"] = sessionToken
        }

        let respondJSON = try await postCognito(
            target: "AWSCognitoIdentityProviderService.RespondToAuthChallenge",
            body: respondBody
        )

        return try parseTokens(from: respondJSON, fallbackRefreshToken: nil)
    }

    public func refreshTokens(refreshToken: String) async throws -> CognitoTokens {
        let body: [String: Any] = [
            "AuthFlow": "REFRESH_TOKEN_AUTH",
            "ClientId": clientId,
            "AuthParameters": [
                "REFRESH_TOKEN": refreshToken,
            ],
        ]
        let json = try await postCognito(target: "AWSCognitoIdentityProviderService.InitiateAuth", body: body)
        return try parseTokens(from: json, fallbackRefreshToken: refreshToken)
    }

    // MARK: - SRP Core Math (exposed internally for unit tests)

    public static func computePasswordClaimSignature(
        poolName: String,
        userIdForSRP: String,
        password: String,
        smallA: BigUInt,
        largeA: BigUInt,
        srpBHex: String,
        saltHex: String,
        secretBlockB64: String,
        timestamp: String
    ) throws -> String {
        guard let bigN = BigUInt(hex: nHex),
              let valG = BigUInt(hex: gHex),
              let serverB = BigUInt(hex: srpBHex)
        else {
            throw CognitoError.cryptoError("Invalid SRP hex parameter")
        }
        guard let secretBlock = Data(base64Encoded: secretBlockB64) else {
            throw CognitoError.cryptoError("Invalid SECRET_BLOCK base64")
        }

        let valK = BigUInt(hex: hexHash("00" + nHex + "0" + gHex))!
        let u = BigUInt(hex: hexHash(padHex(largeA) + padHex(serverB)))!
        guard !u.isZero else {
            throw CognitoError.cryptoError("SRP u cannot be zero")
        }

        let userPassHash = sha256Hex(Data("\(poolName)\(userIdForSRP):\(password)".utf8))
        let x = BigUInt(hex: hexHash(padHex(saltHex) + userPassHash))!

        let gPowX = valG.powMod(x, modulus: bigN)
        let kGx = (valK * gPowX) % bigN
        let bModN = serverB % bigN
        let sBase: BigUInt = bModN >= kGx ? (bModN - kGx) : (bigN - (kGx - bModN))
        let exponent = smallA + (u * x)
        let sVal = sBase.powMod(exponent, modulus: bigN)

        let hkdfKey = computeHKDF(
            ikm: hexToData(padHex(sVal)),
            salt: hexToData(padHex(u.hexString))
        )

        var msg = Data()
        msg.append(Data(poolName.utf8))
        msg.append(Data(userIdForSRP.utf8))
        msg.append(secretBlock)
        msg.append(Data(timestamp.utf8))

        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: hkdfKey))
        return Data(mac).base64EncodedString()
    }

    public static func padHex(_ value: BigUInt) -> String {
        padHex(value.hexString)
    }

    public static func padHex(_ hexString: String) -> String {
        var str = hexString
        if str.count % 2 == 1 {
            str = "0" + str
        } else if let first = str.first, "89ABCDEFabcdef".contains(first) {
            str = "00" + str
        }
        return str
    }

    public static func cognitoTimestamp(_ date: Date) -> String {
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let comps = cal.dateComponents([.weekday, .month, .day, .hour, .minute, .second, .year], from: date)
        let wd = weekdays[(comps.weekday ?? 1) - 1]
        let mo = months[(comps.month ?? 1) - 1]
        let day = comps.day ?? 1
        let hh = String(format: "%02d", comps.hour ?? 0)
        let mm = String(format: "%02d", comps.minute ?? 0)
        let ss = String(format: "%02d", comps.second ?? 0)
        let yyyy = comps.year ?? 1970
        return "\(wd) \(mo) \(day) \(hh):\(mm):\(ss) UTC \(yyyy)"
    }

    private static func randomSmallA(modulus: BigUInt) -> BigUInt {
        var bytes = [UInt8](repeating: 0, count: 128)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return BigUInt(bigEndianBytes: bytes) % modulus
    }

    private static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hexHash(_ hexString: String) -> String {
        sha256Hex(hexToData(hexString))
    }

    private static func hexToData(_ hex: String) -> Data {
        var clean = hex
        if clean.count % 2 == 1 {
            clean = "0" + clean
        }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            if let byte = UInt8(clean[idx..<next], radix: 16) {
                data.append(byte)
            }
            idx = next
        }
        return data
    }

    private static func computeHKDF(ikm: Data, salt: Data) -> Data {
        let prk = Data(HMAC<SHA256>.authenticationCode(for: ikm, using: SymmetricKey(data: salt)))
        var info = infoBits
        info.append(0x01)
        let okm = Data(HMAC<SHA256>.authenticationCode(for: info, using: SymmetricKey(data: prk)))
        return okm.prefix(16)
    }

    // MARK: - HTTP Transport

    private func postCognito(target: String, body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: endpointURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-amz-json-1.1", forHTTPHeaderField: "Content-Type")
        req.setValue(target, forHTTPHeaderField: "X-Amz-Target")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw CognitoError.networkError("Could not reach MyHarvia login server: \(error.localizedDescription)")
        }

        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errType = (json["__type"] as? String ?? "").components(separatedBy: "#").last ?? ""
            let message = (json["message"] as? String) ?? (json["Message"] as? String) ?? "HTTP \(http.statusCode)"
            switch errType {
            case "NotAuthorizedException", "UserNotFoundException", "UserNotConfirmedException", "PasswordResetRequiredException":
                throw CognitoError.invalidCredentials(message)
            default:
                throw CognitoError.networkError("\(errType.isEmpty ? "Auth error" : errType): \(message)")
            }
        }

        return json
    }

    private func parseTokens(from json: [String: Any], fallbackRefreshToken: String?) throws -> CognitoTokens {
        guard let result = json["AuthenticationResult"] as? [String: Any],
              let idToken = result["IdToken"] as? String,
              let accessToken = result["AccessToken"] as? String
        else {
            if let challenge = json["ChallengeName"] as? String {
                throw CognitoError.challengeUnsupported(challenge)
            }
            throw CognitoError.invalidResponse("Missing AuthenticationResult")
        }
        return CognitoTokens(
            idToken: idToken,
            accessToken: accessToken,
            refreshToken: (result["RefreshToken"] as? String) ?? fallbackRefreshToken
        )
    }
}

// MARK: - JWT Expiration Helper

public enum JWTInspector {
    public static func expirationDate(of token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 {
            b64.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = json["exp"] as? TimeInterval
        else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }

    public static func isExpiringSoon(_ token: String, margin: TimeInterval = 120) -> Bool {
        guard let exp = expirationDate(of: token) else { return true }
        return exp.timeIntervalSinceNow < margin
    }
}
