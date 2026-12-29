import Foundation

public struct TempSample: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let tempC: Double

    public init(timestamp: Date, tempC: Double) {
        self.timestamp = timestamp
        self.tempC = tempC
    }
}

public struct HeatUpEstimate: Sendable, Equatable {
    public let minutesRemaining: Int
    public let readyAt: Date
    public let rateCPerMin: Double

    public init(minutesRemaining: Int, readyAt: Date, rateCPerMin: Double) {
        self.minutesRemaining = minutesRemaining
        self.readyAt = readyAt
        self.rateCPerMin = rateCPerMin
    }

    public func formattedRate(unit: TemperatureUnit) -> String {
        let rate = unit == .fahrenheit ? (rateCPerMin * 9.0 / 5.0) : rateCPerMin
        return String(format: "+%.1f%@/min", rate, unit.symbol)
    }
}

/// Sliding-window linear-regression heat-up estimator.
/// Smooths out integer °C sensor quantization and avoids wild ETA jumps.
public struct HeatUpEstimator: Sendable {
    public static let windowSeconds: TimeInterval = 15 * 60
    public static let minSpanSeconds: TimeInterval = 60
    public static let minRiseC: Double = 0.5
    public static let minRateCPerMin: Double = 0.15
    public static let maxEstimatedMinutes: Double = 180
    public static let minSampleSpacingSeconds: TimeInterval = 15

    public private(set) var samplesByDevice: [String: [TempSample]]

    public init(samplesByDevice: [String: [TempSample]] = [:]) {
        self.samplesByDevice = samplesByDevice
    }

    public mutating func record(deviceId: String, tempC: Double?, active: Bool, now: Date = Date()) {
        if !active {
            samplesByDevice[deviceId] = nil
            return
        }
        guard let tempC, tempC.isFinite else { return }

        var samples = samplesByDevice[deviceId] ?? []
        let cutoff = now.addingTimeInterval(-Self.windowSeconds)
        samples.removeAll { $0.timestamp < cutoff || $0.timestamp > now }

        if let last = samples.last {
            let dt = now.timeIntervalSince(last.timestamp)
            if dt >= Self.minSampleSpacingSeconds || abs(tempC - last.tempC) >= 0.1 {
                samples.append(TempSample(timestamp: now, tempC: tempC))
            }
        } else {
            samples.append(TempSample(timestamp: now, tempC: tempC))
        }

        if samples.count > 60 {
            samples.removeFirst(samples.count - 60)
        }
        samplesByDevice[deviceId] = samples
    }

    public mutating func clear(deviceId: String) {
        samplesByDevice[deviceId] = nil
    }

    public func estimate(
        deviceId: String,
        currentTempC: Double?,
        targetTempC: Int,
        active: Bool,
        isTargetReached: Bool,
        now: Date = Date()
    ) -> HeatUpEstimate? {
        guard active, !isTargetReached, let currentTempC else { return nil }
        let remainingC = Double(targetTempC) - currentTempC
        guard remainingC > 0 else { return nil }

        let cutoff = now.addingTimeInterval(-Self.windowSeconds)
        let samples = (samplesByDevice[deviceId] ?? []).filter { $0.timestamp >= cutoff && $0.timestamp <= now }
        guard samples.count >= 2, let first = samples.first, let last = samples.last else { return nil }

        let spanSec = last.timestamp.timeIntervalSince(first.timestamp)
        guard spanSec >= Self.minSpanSeconds else { return nil }

        let netRise = last.tempC - first.tempC
        guard netRise >= Self.minRiseC else { return nil }

        // Ordinary least-squares regression: temp = a + slope * minutes
        let t0 = first.timestamp.timeIntervalSince1970
        let xs = samples.map { ($0.timestamp.timeIntervalSince1970 - t0) / 60.0 }
        let ys = samples.map(\.tempC)
        let n = Double(samples.count)
        let meanX = xs.reduce(0, +) / n
        let meanY = ys.reduce(0, +) / n

        var num: Double = 0
        var den: Double = 0
        for i in 0..<samples.count {
            let dx = xs[i] - meanX
            num += dx * (ys[i] - meanY)
            den += dx * dx
        }
        guard den > 0 else { return nil }

        let slopeCPerMin = num / den
        guard slopeCPerMin >= Self.minRateCPerMin else { return nil }

        let minutes = remainingC / slopeCPerMin
        guard minutes.isFinite, minutes <= Self.maxEstimatedMinutes else { return nil }

        let roundedMin = max(1, Int(minutes.rounded()))
        let readyAt = now.addingTimeInterval(Double(roundedMin) * 60.0)
        return HeatUpEstimate(minutesRemaining: roundedMin, readyAt: readyAt, rateCPerMin: slopeCPerMin)
    }
}
