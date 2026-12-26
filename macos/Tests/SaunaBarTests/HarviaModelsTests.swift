import XCTest
@testable import SaunaBarCore

final class HarviaModelsTests: XCTestCase {
    func testStatusBitsDecoding() {
        let bits = HarviaStatusBits(rawValue: (1 << 3) | (1 << 8) | (1 << 11))
        XCTAssertFalse(bits.doorOpen)
        XCTAssertTrue(bits.remoteAllowed)
        XCTAssertFalse(bits.targetReached)
        XCTAssertTrue(bits.heatDemand)
        XCTAssertTrue(bits.lightOn)

        let doorBits = HarviaStatusBits(parsing: "\(1 << 1)")
        XCTAssertEqual(doorBits?.doorOpen, true)
        XCTAssertEqual(doorBits?.remoteAllowed, false)
    }

    func testTemperatureConversions() {
        XCTAssertEqual(TemperatureUnit.fahrenheit.displayValue(fromCelsius: 90), 194)
        XCTAssertEqual(TemperatureUnit.fahrenheit.displayValue(fromCelsius: 80), 176)
        XCTAssertEqual(TemperatureUnit.fahrenheit.toCelsius(fromDisplay: 194), 90)
        XCTAssertEqual(TemperatureUnit.celsius.format(celsius: 82), "82°C")
    }

    func testDeviceStateAndTelemetryMerge() {
        var dev = SaunaDevice(id: "xenio-123")
        dev.applyState([
            "displayName": "Backyard Sauna",
            "active": 1,
            "targetTemp": 85,
            "light": 1,
            "statusCodes": "\((1 << 3) | (1 << 8))",
            "fwVersion": "1.2.3",
        ])
        dev.applyTelemetry([
            "temperature": 72.5,
            "remainingTime": 42,
            "heatOn": true,
            "wifiRSSI": -54,
        ])

        XCTAssertEqual(dev.displayName, "Backyard Sauna")
        XCTAssertTrue(dev.active)
        XCTAssertTrue(dev.lightsOn)
        XCTAssertEqual(dev.targetTempC, 85)
        XCTAssertEqual(dev.currentTempC, 72.5)
        XCTAssertEqual(dev.remainingTimeMinutes, 42)
        XCTAssertTrue(dev.isHeating)
        XCTAssertFalse(dev.isTargetReached)
        XCTAssertNil(dev.startBlockReason)
        XCTAssertEqual(dev.wifiRSSI, -54)
        XCTAssertEqual(dev.firmwareVersion, "1.2.3")
    }

    func testStartBlockReasons() {
        var dev = SaunaDevice(id: "xenio-123")
        dev.applyState(["active": 0, "statusCodes": "0"])
        XCTAssertTrue(dev.startBlockReason?.contains("Remote start") == true)

        dev.applyState(["active": 0, "statusCodes": "\(1 << 1)"])
        XCTAssertTrue(dev.startBlockReason?.contains("door is open") == true)

        dev.applyState(["active": 0, "statusCodes": "\(1 << 3)"])
        XCTAssertNil(dev.startBlockReason)
    }
}
