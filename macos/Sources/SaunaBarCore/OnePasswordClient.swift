import Foundation

public struct OnePasswordItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let vaultId: String?
    public let vaultName: String?
    public let title: String
    public let usernameHint: String?
    public let urls: [String]

    public init(
        id: String,
        vaultId: String?,
        vaultName: String?,
        title: String,
        usernameHint: String?,
        urls: [String]
    ) {
        self.id = id
        self.vaultId = vaultId
        self.vaultName = vaultName
        self.title = title
        self.usernameHint = usernameHint
        self.urls = urls
    }
}

public enum OnePasswordError: LocalizedError, Sendable {
    case cliNotInstalled
    case notIntegrated(String)
    case commandFailed(String)
    case missingCredentials(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotInstalled:
            return "1Password CLI (`op`) isn't installed. Use the Sign-In window with 1Password Autofill (⌘\\)."
        case .notIntegrated(let details):
            return "1Password CLI isn't connected (\(details)). Enable Settings → Developer → Integrate with 1Password CLI in 1Password, or use Autofill (⌘\\)."
        case .commandFailed(let msg):
            return msg
        case .missingCredentials(let title):
            return "Couldn't find both a username/email and password on \"\(title)\" in 1Password."
        }
    }
}

/// Integrates with the local 1Password CLI (`op`) using 1Password desktop app biometric auth.
public enum OnePasswordClient {
    private static let candidatePaths = [
        "/opt/homebrew/bin/op",
        "/usr/local/bin/op",
        "/usr/bin/op",
    ]

    public static var executablePath: String? {
        candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static var isAvailable: Bool {
        executablePath != nil
    }

    /// Searches 1Password Login items matching Harvia / MyHarvia (falling back to Sauna).
    public static func findHarviaItems() async throws -> [OnePasswordItem] {
        let data = try await runOP(["item", "list", "--categories", "Login", "--format", "json"])
        let allItems = try parseItemListJSON(data)
        return filterHarviaItems(allItems)
    }

    /// Reads username/email and password for a specific 1Password item.
    public static func fetchCredentials(for item: OnePasswordItem) async throws -> (email: String, password: String) {
        var args = ["item", "get", item.id, "--reveal", "--format", "json"]
        if let vaultId = item.vaultId, !vaultId.isEmpty {
            args.append(contentsOf: ["--vault", vaultId])
        }
        let data = try await runOP(args)
        return try parseCredentialsJSON(data, itemTitle: item.title)
    }

    // MARK: - Pure Parsers (unit tested)

    public static func parseItemListJSON(_ data: Data) throws -> [OnePasswordItem] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw OnePasswordError.commandFailed("Unexpected response from 1Password CLI.")
        }
        return array.compactMap { dict in
            guard let id = dict["id"] as? String,
                  let title = dict["title"] as? String
            else { return nil }
            let vault = dict["vault"] as? [String: Any]
            let vaultId = vault?["id"] as? String
            let vaultName = vault?["name"] as? String
            let hint = dict["additional_information"] as? String
            let urlObjs = (dict["urls"] as? [[String: Any]]) ?? []
            let urls = urlObjs.compactMap { $0["href"] as? String }
            return OnePasswordItem(
                id: id,
                vaultId: vaultId,
                vaultName: vaultName,
                title: title,
                usernameHint: hint,
                urls: urls
            )
        }
    }

    public static func filterHarviaItems(_ items: [OnePasswordItem]) -> [OnePasswordItem] {
        let harviaMatches = items.filter { item in
            let haystack = ([item.title, item.usernameHint ?? ""] + item.urls)
                .joined(separator: " ")
                .lowercased()
            return haystack.contains("harvia")
        }
        if !harviaMatches.isEmpty {
            return harviaMatches.sorted { lhs, rhs in
                let lScore = lhs.title.lowercased().contains("myharvia") ? 0 : 1
                let rScore = rhs.title.lowercased().contains("myharvia") ? 0 : 1
                if lScore != rScore { return lScore < rScore }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
        return items.filter { item in
            let haystack = ([item.title] + item.urls).joined(separator: " ").lowercased()
            return haystack.contains("sauna")
        }
    }

    public static func parseCredentialsJSON(_ data: Data, itemTitle: String) throws -> (email: String, password: String) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fields = obj["fields"] as? [[String: Any]]
        else {
            throw OnePasswordError.missingCredentials(itemTitle)
        }

        var email: String?
        var password: String?

        // First pass: standard 1Password purposes
        for field in fields {
            guard let value = field["value"] as? String, !value.isEmpty else { continue }
            let purpose = (field["purpose"] as? String ?? "").uppercased()
            if purpose == "USERNAME" && email == nil {
                email = value
            } else if purpose == "PASSWORD" && password == nil {
                password = value
            }
        }

        // Fallback pass: label/id/type heuristics
        for field in fields {
            guard let value = field["value"] as? String, !value.isEmpty else { continue }
            let id = (field["id"] as? String ?? "").lowercased()
            let label = (field["label"] as? String ?? "").lowercased()
            let type = (field["type"] as? String ?? "").uppercased()
            if email == nil && (id == "username" || label.contains("email") || label.contains("user") || type == "EMAIL") {
                email = value
            } else if password == nil && (id == "password" || label.contains("password") || type == "CONCEALED") {
                password = value
            }
        }

        guard let finalEmail = email, let finalPassword = password else {
            throw OnePasswordError.missingCredentials(itemTitle)
        }
        return (finalEmail, finalPassword)
    }

    // MARK: - Process Runner

    private static func runOP(_ arguments: [String]) async throws -> Data {
        guard let opPath = executablePath else {
            throw OnePasswordError.cliNotInstalled
        }

        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: opPath)
            process.arguments = arguments

            var env = ProcessInfo.processInfo.environment
            let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            env["PATH"] = extraPaths + (env["PATH"].map { ":\($0)" } ?? "")
            process.environment = env

            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            process.standardInput = FileHandle.nullDevice

            try process.run()
            let outData = stdout.fileHandleForReading.readDataToEndOfFile()
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                let errText = String(data: errData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit code \(process.terminationStatus)"
                let lower = errText.lowercased()
                if lower.contains("not currently signed in")
                    || lower.contains("cannot connect")
                    || lower.contains("app integration")
                    || lower.contains("authorization")
                    || lower.contains("biometric")
                {
                    throw OnePasswordError.notIntegrated(errText)
                }
                throw OnePasswordError.commandFailed(errText)
            }
            return outData
        }.value
    }
}
