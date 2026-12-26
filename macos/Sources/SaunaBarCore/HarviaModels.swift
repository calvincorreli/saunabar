import Foundation

public enum TemperatureUnit: String, CaseIterable, Codable, Sendable {
    case fahrenheit
    case celsius

    public var symbol: String {
        switch self {
        case .fahrenheit: return "°F"
        case .celsius: return "°C"
        }
    }

    public func displayValue(fromCelsius c: Double) -> Int {
        switch self {
        case .fahrenheit: return Int((c * 9.0 / 5.0 + 32.0).rounded())
        case .celsius: return Int(c.rounded())
        }
    }

    public func toCelsius(fromDisplay value: Double) -> Int {
        switch self {
        case .fahrenheit: return Int(((value - 32.0) * 5.0 / 9.0).rounded())
        case .celsius: return Int(value.rounded())
        }
    }

    public func format(celsius: Double) -> String {
        "\(displayValue(fromCelsius: celsius))\(symbol)"
    }

    public var presetsCelsius: [Int] {
        // 74°C (~165°F), 82°C (~180°F), 90°C (~194°F UL max)
        [74, 82, 90]
    }
}

/// Decoded Xenio `statusCodes` bitmask (community-verified across CX110/CX170 WiFi).
public struct HarviaStatusBits: Sendable, Equatable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init?(parsing value: Any?) {
        if let i = value as? Int {
            self.rawValue = i
        } else if let s = value as? String, let i = Int(s) {
            self.rawValue = i
        } else {
            return nil
        }
    }

    public var doorOpen: Bool { (rawValue & (1 << 1)) != 0 }
    public var remoteAllowed: Bool { (rawValue & (1 << 3)) != 0 }
    public var targetReached: Bool { (rawValue & (1 << 5)) != 0 }
    public var heatDemand: Bool { (rawValue & (1 << 8)) != 0 }
    public var lightOn: Bool { (rawValue & (1 << 11)) != 0 }
    public var sessionActive: Bool { (rawValue & (1 << 17)) != 0 }
    public var stopped: Bool { (rawValue & (1 << 18)) != 0 }

    public var hexDescription: String {
        String(format: "0x%X", rawValue)
    }
}

public struct HarviaEndpoints: Sendable, Equatable {
    public let usersGraphQL: String
    public let deviceGraphQL: String
    public let eventsGraphQL: String
    public let dataGraphQL: String
    public let userPoolId: String
    public let clientId: String

    public func graphQLURL(for service: String) -> String {
        switch service {
        case "users": return usersGraphQL
        case "device": return deviceGraphQL
        case "events": return eventsGraphQL
        case "data": return dataGraphQL
        default: return deviceGraphQL
        }
    }

    public func websocketInfo(for service: String) -> (wssURL: String, host: String)? {
        let httpURL = graphQLURL(for: service)
        guard let url = URL(string: httpURL), let host = url.host else { return nil }
        let realtimeHost = host.replacingOccurrences(of: ".appsync-api.", with: ".appsync-realtime-api.")
        return ("wss://\(realtimeHost)/graphql", host)
    }
}

public struct HarviaUserDetails: Sendable, Equatable {
    public let email: String
    public let organizationId: String
    public let givenName: String?
    public let familyName: String?
}

public struct SaunaDevice: Identifiable, Sendable, Equatable {
    public let id: String
    public var displayName: String

    public var active: Bool = false
    public var heatOn: Bool = false
    public var lightsOn: Bool = false
    public var fanOn: Bool = false
    public var hasFan: Bool = false

    /// All temperatures stored internally in °C (Harvia's native API unit).
    public var currentTempC: Double?
    public var targetTempC: Int = 80
    public var humidity: Int?

    /// Remaining run time in minutes (reported while active).
    public var remainingTimeMinutes: Int = 0
    public var onTimeMinutes: Int = 60

    public var statusBits: HarviaStatusBits?
    public var doorOpen: Bool?
    public var wifiRSSI: Int?
    public var firmwareVersion: String?
    public var lastUpdated: Date?

    public init(id: String, displayName: String? = nil) {
        self.id = id
        self.displayName = displayName ?? "My Sauna"
    }

    public var remoteStartAllowed: Bool? {
        statusBits?.remoteAllowed
    }

    public var isHeating: Bool {
        guard active else { return false }
        if let bits = statusBits {
            if bits.targetReached { return false }
            if bits.heatDemand { return true }
        }
        return heatOn
    }

    public var isTargetReached: Bool {
        guard active else { return false }
        if let bits = statusBits, bits.targetReached { return true }
        if let current = currentTempC, current >= Double(targetTempC) { return true }
        return false
    }

    /// Explains why remote turn-on may be blocked by Xenio UL safety rules, if known.
    public var startBlockReason: String? {
        if doorOpen == true {
            return "Sauna door is open — close the door and re-arm remote start on the wall panel."
        }
        if remoteStartAllowed == false {
            return "Remote start isn't armed — press the remote button on the wall panel."
        }
        return nil
    }

    /// Merges fields from `getDeviceState.reported` or `onStateUpdated.reported`.
    public mutating func applyState(_ dict: [String: Any]) {
        if let name = dict["displayName"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayName = name
        }
        if let activeVal = dict["active"] {
            active = Self.toBool(activeVal)
        }
        if let lightVal = dict["light"] {
            if let nested = lightVal as? [String: Any], let on = nested["on"] {
                lightsOn = Self.toBool(on)
            } else {
                lightsOn = Self.toBool(lightVal)
            }
        }
        if let fanVal = dict["fan"] {
            hasFan = true
            if let nested = fanVal as? [String: Any], let on = nested["on"] {
                fanOn = Self.toBool(on)
            } else {
                fanOn = Self.toBool(fanVal)
            }
        }
        if let target = Self.toInt(dict["targetTemp"]) {
            targetTempC = target
        }
        if let onTime = Self.toInt(dict["onTime"]) {
            onTimeMinutes = onTime
        }
        if let bits = HarviaStatusBits(parsing: dict["statusCodes"]) {
            statusBits = bits
            doorOpen = bits.doorOpen
        }
        if let door = dict["doorOpen"] {
            doorOpen = Self.toBool(door)
        }
        if let fw = dict["fwVersion"] as? String ?? dict["swVersion"] as? String {
            firmwareVersion = fw
        }
        lastUpdated = Date()
    }

    /// Merges fields from `getLatestData.data` or `onDataUpdates.item.data`.
    public mutating func applyTelemetry(_ dict: [String: Any]) {
        if let temp = Self.toDouble(dict["temperature"]) {
            currentTempC = temp
        }
        if let hum = Self.toInt(dict["humidity"]) {
            humidity = hum
        }
        if let heat = dict["heatOn"] {
            heatOn = Self.toBool(heat)
        }
        if let rem = Self.toInt(dict["remainingTime"]) {
            remainingTimeMinutes = rem
        } else if let autoOff = Self.toInt(dict["autoOffTime"]) {
            remainingTimeMinutes = autoOff
        }
        if let target = Self.toInt(dict["targetTemp"]) {
            targetTempC = target
        }
        if let rssi = Self.toInt(dict["wifiRSSI"]) {
            wifiRSSI = rssi
        }
        if let door = dict["doorOpen"] {
            doorOpen = Self.toBool(door)
        }
        if let light = dict["lightOn"] {
            lightsOn = Self.toBool(light)
        }
        if let fan = dict["fanOn"] {
            hasFan = true
            fanOn = Self.toBool(fan)
        }
        lastUpdated = Date()
    }

    public static func toBool(_ value: Any) -> Bool {
        if let b = value as? Bool { return b }
        if let i = value as? Int { return i != 0 }
        if let d = value as? Double { return d != 0 }
        if let s = value as? String {
            let lower = s.lowercased()
            return lower == "1" || lower == "true" || lower == "on"
        }
        return false
    }

    public static func toInt(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d.rounded()) }
        if let s = value as? String { return Int(s) }
        return nil
    }

    public static func toDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String { return Double(s) }
        return nil
    }
}
