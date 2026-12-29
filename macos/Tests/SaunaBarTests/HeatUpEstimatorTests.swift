import XCTest
@testable import SaunaBarCore

final class HeatUpEstimatorTests: XCTestCase {
    func testLinearHeatingEstimate() {
        var estimator = HeatUpEstimator()
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        // Heating steadily at +1.5 °C/min: 40 -> 43 -> 46 -> 49 -> 52 over 8 minutes
        for i in 0...4 {
            let ts = start.addingTimeInterval(Double(i * 120))
            estimator.record(deviceId: "s1", tempC: 40.0 + Double(i) * 3.0, active: true, now: ts)
        }

        let now = start.addingTimeInterval(8 * 60)
        // Target 82°C, current 52°C => 30°C remaining / 1.5°C/min = 20 min
        let est = estimator.estimate(
            deviceId: "s1",
            currentTempC: 52.0,
            targetTempC: 82,
            active: true,
            isTargetReached: false,
            now: now
        )
        XCTAssertNotNil(est)
        XCTAssertEqual(est?.minutesRemaining, 20)
        XCTAssertEqual(est?.readyAt, now.addingTimeInterval(20 * 60))
        XCTAssertEqual(est?.formattedRate(unit: .celsius), "+1.5°C/min")
        XCTAssertEqual(est?.formattedRate(unit: .fahrenheit), "+2.7°F/min")
    }

    func testReturnsNilBeforeEnoughSpanOrWhenInactive() {
        var estimator = HeatUpEstimator()
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        estimator.record(deviceId: "s1", tempC: 40.0, active: true, now: start)
        estimator.record(deviceId: "s1", tempC: 41.0, active: true, now: start.addingTimeInterval(30))

        // Only 30s elapsed (< 60s minimum)
        XCTAssertNil(estimator.estimate(
            deviceId: "s1",
            currentTempC: 41.0,
            targetTempC: 85,
            active: true,
            isTargetReached: false,
            now: start.addingTimeInterval(30)
        ))

        // Turning off clears history
        estimator.record(deviceId: "s1", tempC: 41.0, active: false, now: start.addingTimeInterval(120))
        XCTAssertTrue(estimator.samplesByDevice["s1"] == nil)
    }

    func testReturnsNilWhenCoolingOrStalled() {
        var estimator = HeatUpEstimator()
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        estimator.record(deviceId: "s1", tempC: 60.0, active: true, now: start)
        estimator.record(deviceId: "s1", tempC: 59.0, active: true, now: start.addingTimeInterval(180))

        XCTAssertNil(estimator.estimate(
            deviceId: "s1",
            currentTempC: 59.0,
            targetTempC: 85,
            active: true,
            isTargetReached: false,
            now: start.addingTimeInterval(180)
        ))
    }
}
