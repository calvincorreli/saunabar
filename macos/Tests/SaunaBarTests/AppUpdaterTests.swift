import XCTest
@testable import SaunaBarCore

final class AppUpdaterTests: XCTestCase {
    func testSemanticVersionOrdering() {
        XCTAssertTrue(SemanticVersion("1.3.0")! > SemanticVersion("1.2.0")!)
        XCTAssertTrue(SemanticVersion("v1.10.0")! > SemanticVersion("v1.2.0")!)
        XCTAssertTrue(SemanticVersion("2.0.0")! > SemanticVersion("1.9.9")!)
        XCTAssertEqual(SemanticVersion("v1.2.0"), SemanticVersion("1.2.0"))
        XCTAssertEqual(SemanticVersion("1.2"), SemanticVersion("1.2.0"))
        XCTAssertEqual(SemanticVersion("v1.3.0-beta.1"), SemanticVersion("1.3.0"))
        XCTAssertNil(SemanticVersion("not-a-version"))
    }

    func testParseLatestReleasePicksMacOSZip() throws {
        let json = """
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/calvincorreli/saunabar/releases/tag/v1.3.0",
          "body": "Built-in self updater",
          "assets": [
            {
              "name": "checksums.txt",
              "browser_download_url": "https://github.com/calvincorreli/saunabar/releases/download/v1.3.0/checksums.txt"
            },
            {
              "name": "SaunaBar-1.3.0-macOS-arm64.zip",
              "browser_download_url": "https://github.com/calvincorreli/saunabar/releases/download/v1.3.0/SaunaBar-1.3.0-macOS-arm64.zip"
            }
          ]
        }
        """.data(using: .utf8)!

        let release = try AppUpdater.parseLatestRelease(data: json)
        XCTAssertEqual(release.version, "1.3.0")
        XCTAssertEqual(release.tagName, "v1.3.0")
        XCTAssertEqual(
            release.downloadURL.absoluteString,
            "https://github.com/calvincorreli/saunabar/releases/download/v1.3.0/SaunaBar-1.3.0-macOS-arm64.zip"
        )
        XCTAssertEqual(release.releaseNotes, "Built-in self updater")
    }

    func testParseLatestReleaseThrowsWhenZipMissing() {
        let json = """
        {
          "tag_name": "v1.3.0",
          "assets": []
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try AppUpdater.parseLatestRelease(data: json))
    }
}
