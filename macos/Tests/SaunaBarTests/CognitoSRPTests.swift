import Foundation
import XCTest
@testable import SaunaBarCore

final class CognitoSRPTests: XCTestCase {
    func testBigUIntBasicArithmeticAndPowMod() {
        let a = BigUInt(hex: "1234567890abcdef1234567890abcdef")!
        let b = BigUInt(hex: "fedcba0987654321fedcba0987654321")!
        let n = BigUInt(hex: CognitoSRPClient.nHex)!

        XCTAssertEqual((a + b) - b, a)
        XCTAssertEqual((a * BigUInt(2)), a + a)

        let g = BigUInt(2)
        let smallA = BigUInt(hex: String(repeating: "1234567890abcdef", count: 8))!
        let bigA = g.powMod(smallA, modulus: n)

        let expectedBigA =
            "43d2d516d47d976aed28d722e636337f19dcd764ca3ecc02195bc14e49f7b760" +
            "21d70bc9cf3ca9e410150925e3fac6fcf8ecf61a5ae5ab9e4210b74a32134a4b" +
            "27a88f7c5f29391cc8a69cf350b35b90d7e1becfe9e4aa4dc706b63347a6d8fb" +
            "8162e7e748d6717f113d7daa2529595e74977f29d9fcb131c9933cc2043ff895" +
            "43f809370af983426510191b6f55a0973ed43eca4963894fffe97d6befdfbaf4" +
            "fb1d2513d727cfadea3296049b37361a350dcfb3f4bbceecd8a93830017d73c9" +
            "fe8bdc08423e9c44ca9d7e3d107bc9bf65668ff94dde69eb093f09dd196da22e" +
            "6481ce375374d3e5c417f78c7c8a9834b29b8a52eeb4909c240a521cc4431f05" +
            "a1a135557f04b7e1cf1be42b73ded161afaf4b0e707d7af7781dd0f1ff4e5111" +
            "b654fb2049034846513f39c0ab2e36ce348e2f80bafb0855bdea9a8d3ce24003" +
            "a18c65c490498c73af880bef05ecaebd21530ae154d30256f6e07e2114e4177e" +
            "a553e90779d2e252b8a622b3dac8f5697f0648f44fec144af69bff0f0d6f72a4"
        XCTAssertEqual(bigA.hexString, expectedBigA)
    }

    func testPadHexRules() {
        XCTAssertEqual(CognitoSRPClient.padHex("2"), "02")
        XCTAssertEqual(CognitoSRPClient.padHex("80"), "0080")
        XCTAssertEqual(CognitoSRPClient.padHex("7f"), "7f")
        XCTAssertEqual(CognitoSRPClient.padHex("0a1b"), "0a1b")
        XCTAssertEqual(CognitoSRPClient.padHex("f12"), "0f12")
    }

    func testPasswordClaimSignatureMatchesPycognitoVector() throws {
        let n = BigUInt(hex: CognitoSRPClient.nHex)!
        let g = BigUInt(2)
        let smallA = BigUInt(hex: String(repeating: "1234567890abcdef", count: 8))!
        let largeA = g.powMod(smallA, modulus: n)
        let serverB = g.powMod(BigUInt(hex: String(repeating: "fedcba0987654321", count: 8))!, modulus: n)

        let signature = try CognitoSRPClient.computePasswordClaimSignature(
            poolName: "OWbD3BONU",
            userIdForSRP: "test-user-uuid",
            password: "MySecretPassword!123",
            smallA: smallA,
            largeA: largeA,
            srpBHex: serverB.hexString,
            saltHex: "0a1b2c3d4e5f60718293a4b5c6d7e8f9",
            secretBlockB64: "dGVzdC1zZWNyZXQtYmxvY2stYnl0ZXMtMTIzNA==",
            timestamp: "Fri Dec 25 21:45:00 UTC 2026"
        )

        XCTAssertEqual(signature, "gwAxW510R6RF7fxV8TmFrX8fndH3Vg+y7UUpN3ueT5Q=")
    }

    func testCognitoTimestampFormat() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 5
        comps.hour = 9
        comps.minute = 4
        comps.second = 3
        comps.timeZone = TimeZone(identifier: "UTC")
        let date = Calendar(identifier: .gregorian).date(from: comps)!
        // Note: single-digit day must NOT be zero-padded (matches AWS Cognito / pycognito)
        XCTAssertEqual(CognitoSRPClient.cognitoTimestamp(date), "Sat Dec 5 09:04:03 UTC 2026")
    }
}
