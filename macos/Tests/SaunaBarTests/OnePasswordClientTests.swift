import XCTest
@testable import SaunaBarCore

final class OnePasswordClientTests: XCTestCase {
    func testParseAndFilterHarviaItems() throws {
        let json = """
        [
          {
            "id": "item-1",
            "title": "GitHub",
            "vault": {"id": "v1", "name": "Personal"},
            "additional_information": "me@example.com",
            "urls": [{"href": "https://github.com"}]
          },
          {
            "id": "item-2",
            "title": "Harvia Store",
            "vault": {"id": "v1", "name": "Personal"},
            "additional_information": "me@example.com",
            "urls": [{"href": "https://harvia.com"}]
          },
          {
            "id": "item-3",
            "title": "MyHarvia",
            "vault": {"id": "v2", "name": "Home"},
            "additional_information": "sauna@example.com",
            "urls": [{"href": "https://myharvia.com"}]
          }
        ]
        """.data(using: .utf8)!

        let all = try OnePasswordClient.parseItemListJSON(json)
        XCTAssertEqual(all.count, 3)

        let matches = OnePasswordClient.filterHarviaItems(all)
        XCTAssertEqual(matches.map(\.id), ["item-3", "item-2"])
        XCTAssertEqual(matches.first?.vaultName, "Home")
        XCTAssertEqual(matches.first?.usernameHint, "sauna@example.com")
    }

    func testParseCredentialsFromItemJSON() throws {
        let json = """
        {
          "id": "item-3",
          "title": "MyHarvia",
          "fields": [
            {"id": "username", "purpose": "USERNAME", "label": "Email", "value": "calvin@example.com"},
            {"id": "password", "purpose": "PASSWORD", "label": "Password", "value": "super-secret-123"}
          ]
        }
        """.data(using: .utf8)!

        let creds = try OnePasswordClient.parseCredentialsJSON(json, itemTitle: "MyHarvia")
        XCTAssertEqual(creds.email, "calvin@example.com")
        XCTAssertEqual(creds.password, "super-secret-123")
    }

    func testParseCredentialsFallbackWithoutPurpose() throws {
        let json = """
        {
          "id": "item-4",
          "title": "Sauna",
          "fields": [
            {"id": "email_field", "label": "Email Address", "type": "EMAIL", "value": "test@example.com"},
            {"id": "secret_field", "label": "Passcode", "type": "CONCEALED", "value": "pw-999"}
          ]
        }
        """.data(using: .utf8)!

        let creds = try OnePasswordClient.parseCredentialsJSON(json, itemTitle: "Sauna")
        XCTAssertEqual(creds.email, "test@example.com")
        XCTAssertEqual(creds.password, "pw-999")
    }
}
