import Foundation

public struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ string: String) {
        var cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        // Strip prerelease / build metadata (e.g. -beta.1, +build)
        if let dash = cleaned.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            cleaned = String(cleaned[..<dash])
        }
        let parts = cleaned.split(separator: ".")
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        let nums = parts.compactMap { Int($0) }
        guard nums.count == parts.count else { return nil }
        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

public struct AppRelease: Sendable, Equatable {
    public let version: String
    public let tagName: String
    public let downloadURL: URL
    public let htmlURL: URL
    public let releaseNotes: String

    public init(version: String, tagName: String, downloadURL: URL, htmlURL: URL, releaseNotes: String) {
        self.version = version
        self.tagName = tagName
        self.downloadURL = downloadURL
        self.htmlURL = htmlURL
        self.releaseNotes = releaseNotes
    }
}

public enum AppUpdaterError: LocalizedError, Sendable {
    case notBundledApp
    case invalidReleaseData(String)
    case noMacOSAsset
    case downloadFailed(String)
    case extractionFailed(String)
    case verificationFailed(String)
    case destinationNotWritable(String)

    public var errorDescription: String? {
        switch self {
        case .notBundledApp:
            return "Self-update only works when running SaunaBar.app."
        case .invalidReleaseData(let msg):
            return "Could not check GitHub Releases: \(msg)"
        case .noMacOSAsset:
            return "Latest GitHub release does not contain a macOS .zip asset."
        case .downloadFailed(let msg):
            return "Download failed: \(msg)"
        case .extractionFailed(let msg):
            return "Could not unpack update: \(msg)"
        case .verificationFailed(let msg):
            return "Update verification failed: \(msg)"
        case .destinationNotWritable(let path):
            return "Cannot write to \(path). Move SaunaBar.app to /Applications or ~/Applications."
        }
    }
}

/// Zero-dependency GitHub Releases self-updater for SaunaBar.app.
public enum AppUpdater {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/calvincorreli/saunabar/releases/latest")!

    public static func currentAppVersion(bundle: Bundle = .main) -> String {
        (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    public static func parseLatestRelease(data: Data) throws -> AppRelease {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = json["tag_name"] as? String
        else {
            throw AppUpdaterError.invalidReleaseData("Missing tag_name")
        }

        let normalized = SemanticVersion(tagName)?.description ?? tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let htmlURLString = (json["html_url"] as? String) ?? "https://github.com/calvincorreli/saunabar/releases"
        let htmlURL = URL(string: htmlURLString) ?? URL(string: "https://github.com/calvincorreli/saunabar/releases")!
        let notes = (json["body"] as? String) ?? ""

        let assets = (json["assets"] as? [[String: Any]]) ?? []
        let macAsset = assets.first { asset in
            let name = (asset["name"] as? String ?? "").lowercased()
            return name.hasSuffix(".zip") && (name.contains("macos") || name.contains("saunabar"))
        } ?? assets.first { asset in
            (asset["name"] as? String ?? "").lowercased().hasSuffix(".zip")
        }

        guard let urlStr = macAsset?["browser_download_url"] as? String,
              let downloadURL = URL(string: urlStr)
        else {
            throw AppUpdaterError.noMacOSAsset
        }

        return AppRelease(
            version: normalized,
            tagName: tagName,
            downloadURL: downloadURL,
            htmlURL: htmlURL,
            releaseNotes: notes
        )
    }

    /// Returns the latest release if it is strictly newer than `currentVersion`, otherwise `nil`.
    public static func checkForUpdate(
        currentVersion: String = currentAppVersion(),
        session: URLSession = .shared
    ) async throws -> AppRelease? {
        var req = URLRequest(url: latestReleaseURL)
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SaunaBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AppUpdaterError.invalidReleaseData("GitHub returned HTTP \(http.statusCode)")
        }

        let latest = try parseLatestRelease(data: data)
        if let cur = SemanticVersion(currentVersion), let next = SemanticVersion(latest.version) {
            return next > cur ? latest : nil
        }
        return latest.version != currentVersion ? latest : nil
    }

    /// Downloads the release zip, verifies the extracted `SaunaBar.app`, and schedules
    /// an atomic swap + relaunch helper once the current process exits.
    public static func downloadAndInstall(
        _ release: AppRelease,
        currentBundleURL: URL = Bundle.main.bundleURL,
        session: URLSession = .shared
    ) async throws {
        guard currentBundleURL.pathExtension == "app" else {
            throw AppUpdaterError.notBundledApp
        }

        let parentDir = currentBundleURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw AppUpdaterError.destinationNotWritable(parentDir.path)
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SaunaBarUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let zipURL = workDir.appendingPathComponent("update.zip")
        let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        do {
            var req = URLRequest(url: release.downloadURL)
            req.timeoutInterval = 120
            req.setValue("SaunaBar-Updater", forHTTPHeaderField: "User-Agent")

            let (downloadedTempURL, response) = try await session.download(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AppUpdaterError.downloadFailed("HTTP \(http.statusCode)")
            }
            if FileManager.default.fileExists(atPath: zipURL.path) {
                try FileManager.default.removeItem(at: zipURL)
            }
            try FileManager.default.moveItem(at: downloadedTempURL, to: zipURL)

            // Unpack via ditto (preserves macOS bundle metadata & symlinks)
            try await runTool("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDir.path])

            // Locate extracted SaunaBar.app
            let extractedApp = extractDir.appendingPathComponent("SaunaBar.app", isDirectory: true)
            let executable = extractedApp.appendingPathComponent("Contents/MacOS/SaunaBar")
            guard FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw AppUpdaterError.verificationFailed("SaunaBar.app binary missing in downloaded archive.")
            }

            // Verify ad-hoc / Developer ID code signature is intact
            try await runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", extractedApp.path])

            // Launch detached swap-and-relaunch script (all paths passed as positional args, zero interpolation)
            let helperScript = """
            pid="$1"
            src="$2"
            dst="$3"
            work="$4"
            while kill -0 "$pid" 2>/dev/null; do
              sleep 0.2
            done
            xattr -dr com.apple.quarantine "$src" 2>/dev/null || true
            backup="${dst}.backup.$$"
            mv "$dst" "$backup" || exit 1
            if mv "$src" "$dst"; then
              rm -rf "$backup" "$work"
              open "$dst"
            else
              mv "$backup" "$dst" 2>/dev/null || true
              rm -rf "$work"
              exit 1
            fi
            """

            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = [
                "-c", helperScript, "saunabar-updater",
                String(ProcessInfo.processInfo.processIdentifier),
                extractedApp.path,
                currentBundleURL.path,
                workDir.path,
            ]
            helper.standardInput = FileHandle.nullDevice
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            try helper.run()
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            throw error
        }
    }

    private static func runTool(_ path: String, arguments: [String]) async throws {
        try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = arguments
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = FileHandle.nullDevice
            try proc.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? "exit code \(proc.terminationStatus)"
                if path.contains("codesign") {
                    throw AppUpdaterError.verificationFailed(msg)
                }
                throw AppUpdaterError.extractionFailed(msg)
            }
        }.value
    }
}
