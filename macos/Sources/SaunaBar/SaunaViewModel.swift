import AppKit
import Foundation
import Observation
import SaunaBarCore
import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class SaunaViewModel {
    // MARK: - Persisted Preferences
    var temperatureUnit: TemperatureUnit {
        didSet {
            UserDefaults.standard.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit)
        }
    }

    var notifyWhenReady: Bool {
        didSet {
            UserDefaults.standard.set(notifyWhenReady, forKey: Keys.notifyWhenReady)
            if notifyWhenReady { NotificationManager.shared.requestAuthorizationIfNeeded() }
        }
    }

    var notifyTenMinutesLeft: Bool {
        didSet {
            UserDefaults.standard.set(notifyTenMinutesLeft, forKey: Keys.notifyTenMinutesLeft)
            if notifyTenMinutesLeft { NotificationManager.shared.requestAuthorizationIfNeeded() }
        }
    }

    var showLightControl: Bool {
        didSet {
            UserDefaults.standard.set(showLightControl, forKey: Keys.showLightControl)
        }
    }

    var showFanControl: Bool {
        didSet {
            UserDefaults.standard.set(showFanControl, forKey: Keys.showFanControl)
        }
    }

    // MARK: - Auth & Navigation State
    var isSignedIn: Bool = false
    var signedInEmail: String = ""
    var isSigningIn: Bool = false
    var isLoadingOnePassword: Bool = false
    var onePasswordMatches: [OnePasswordItem] = []
    var authError: String?
    var showingSettings: Bool = false

    var onePasswordAvailable: Bool {
        OnePasswordClient.isAvailable
    }

    // MARK: - Device & Live Connection State
    var devices: [SaunaDevice] = []
    var selectedDeviceID: String?
    var isRefreshing: Bool = false
    var isSendingCommand: Bool = false
    var isPushConnected: Bool = false
    var statusBannerError: String?

    var launchAtLogin: Bool = false

    // MARK: - Menu Bar Flame Animation
    var flameFrameIndex: Int = 0

    // MARK: - Self-Update State
    var availableUpdate: AppRelease?
    var isCheckingForUpdates: Bool = false
    var isInstallingUpdate: Bool = false
    var updateStatusMessage: String?

    var currentAppVersion: String {
        AppUpdater.currentAppVersion()
    }

    // MARK: - Internals
    private let api = HarviaAPIClient()
    private var wsManager: HarviaWebSocketManager?
    private var pollTask: Task<Void, Never>?
    private var updateCheckTask: Task<Void, Never>?
    private var flameAnimTask: Task<Void, Never>?
    private var targetTempDebounceTask: Task<Void, Never>?

    // Per-session notification latching so we notify once per heating cycle
    private var notifiedReadyForSession: Set<String> = []
    private var notifiedTenMinForSession: Set<String> = []
    private var lastActiveState: [String: Bool] = [:]
    private var manuallyStoppedDevices: Set<String> = []
    private var heatUpEstimator = HeatUpEstimator()

    private enum Keys {
        static let temperatureUnit = "SaunaBar.temperatureUnit"
        static let notifyWhenReady = "SaunaBar.notifyWhenReady"
        static let notifyTenMinutesLeft = "SaunaBar.notifyTenMinutesLeft"
        static let showLightControl = "SaunaBar.showLightControl"
        static let showFanControl = "SaunaBar.showFanControl"
        static let selectedDeviceID = "SaunaBar.selectedDeviceID"
        static let heatUpSamples = "SaunaBar.heatUpSamples"
    }

    init() {
        let savedUnit = UserDefaults.standard.string(forKey: Keys.temperatureUnit)
        self.temperatureUnit = TemperatureUnit(rawValue: savedUnit ?? "") ?? .fahrenheit

        if UserDefaults.standard.object(forKey: Keys.notifyWhenReady) != nil {
            self.notifyWhenReady = UserDefaults.standard.bool(forKey: Keys.notifyWhenReady)
        } else {
            self.notifyWhenReady = true
        }

        if UserDefaults.standard.object(forKey: Keys.notifyTenMinutesLeft) != nil {
            self.notifyTenMinutesLeft = UserDefaults.standard.bool(forKey: Keys.notifyTenMinutesLeft)
        } else {
            self.notifyTenMinutesLeft = true
        }

        if UserDefaults.standard.object(forKey: Keys.showLightControl) != nil {
            self.showLightControl = UserDefaults.standard.bool(forKey: Keys.showLightControl)
        } else {
            self.showLightControl = true
        }

        if UserDefaults.standard.object(forKey: Keys.showFanControl) != nil {
            self.showFanControl = UserDefaults.standard.bool(forKey: Keys.showFanControl)
        } else {
            self.showFanControl = true
        }

        self.selectedDeviceID = UserDefaults.standard.string(forKey: Keys.selectedDeviceID)
        self.launchAtLogin = Self.readLaunchAtLoginStatus()

        if let saved = UserDefaults.standard.data(forKey: Keys.heatUpSamples),
           let decoded = try? JSONDecoder().decode([String: [TempSample]].self, from: saved)
        {
            self.heatUpEstimator = HeatUpEstimator(samplesByDevice: decoded)
        }

        NotificationManager.shared.configure()
        NotificationManager.shared.onRestartRequested = { [weak self] deviceId in
            await self?.restartCycle(deviceId: deviceId)
        }

        Task {
            await restoreSessionIfPossible()
        }

        startBackgroundUpdateChecks()
    }

    var currentDevice: SaunaDevice? {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) {
            return match
        }
        return devices.first
    }

    func heatUpEstimate(for device: SaunaDevice) -> HeatUpEstimate? {
        heatUpEstimator.estimate(
            deviceId: device.id,
            currentTempC: device.currentTempC,
            targetTempC: device.targetTempC,
            active: device.active,
            isTargetReached: device.isTargetReached
        )
    }

    private func recordHeatUpSample(for device: SaunaDevice) {
        heatUpEstimator.record(
            deviceId: device.id,
            tempC: device.currentTempC,
            active: device.active
        )
        if let encoded = try? JSONEncoder().encode(heatUpEstimator.samplesByDevice) {
            UserDefaults.standard.set(encoded, forKey: Keys.heatUpSamples)
        }
    }

    var isSaunaActive: Bool {
        isSignedIn && currentDevice?.active == true
    }

    var menuBarTempText: String? {
        guard isSignedIn, let device = currentDevice, device.active, let tempC = device.currentTempC else {
            return nil
        }
        return temperatureUnit.format(celsius: tempC)
    }

    var menuBarFlameImage: NSImage {
        if isSaunaActive {
            return MenuBarFlameRenderer.activeFrames[flameFrameIndex % MenuBarFlameRenderer.frameCount]
        }
        return MenuBarFlameRenderer.inactiveImage
    }

    private func syncFlameAnimation() {
        if isSaunaActive {
            guard flameAnimTask == nil else { return }
            flameAnimTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { break }
                    guard let self, self.isSaunaActive else { break }
                    self.flameFrameIndex = (self.flameFrameIndex + 1) % MenuBarFlameRenderer.frameCount
                }
                await MainActor.run { [weak self] in
                    self?.flameAnimTask = nil
                }
            }
        } else {
            flameAnimTask?.cancel()
            flameAnimTask = nil
            flameFrameIndex = 0
        }
    }

    // MARK: - Auth Lifecycle

    func restoreSessionIfPossible() async {
        guard let creds = KeychainStore.load() else { return }
        await signIn(email: creds.email, password: creds.password, existingRefreshToken: creds.refreshToken)
    }

    func signIn(email: String, password: String, existingRefreshToken: String? = nil) async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            authError = "Enter your MyHarvia email and password."
            return
        }

        isSigningIn = true
        authError = nil
        statusBannerError = nil

        do {
            let tokens = try await api.signIn(
                email: trimmedEmail,
                password: password,
                refreshToken: existingRefreshToken
            )
            let updatedCreds = StoredCredentials(
                email: trimmedEmail,
                password: password,
                refreshToken: tokens.refreshToken ?? existingRefreshToken
            )
            try? KeychainStore.save(updatedCreds)

            isSignedIn = true
            signedInEmail = trimmedEmail
            showingSettings = false
            isSigningIn = false

            if notifyWhenReady || notifyTenMinutesLeft {
                NotificationManager.shared.requestAuthorizationIfNeeded()
            }

            await refreshAll()
            await startLiveUpdates()
        } catch {
            isSigningIn = false
            authError = error.localizedDescription
        }
    }

    func signInWithOnePassword() async {
        isLoadingOnePassword = true
        authError = nil
        onePasswordMatches = []

        do {
            let matches = try await OnePasswordClient.findHarviaItems()
            if matches.isEmpty {
                isLoadingOnePassword = false
                authError = "No Harvia or Sauna login found in 1Password. Use the Sign-In window with 1Password Autofill (⌘\\)."
                return
            }
            if matches.count == 1, let item = matches.first {
                await selectOnePasswordItem(item)
                return
            }
            isLoadingOnePassword = false
            onePasswordMatches = matches
        } catch {
            isLoadingOnePassword = false
            authError = error.localizedDescription
        }
    }

    func selectOnePasswordItem(_ item: OnePasswordItem) async {
        isLoadingOnePassword = true
        authError = nil

        do {
            let creds = try await OnePasswordClient.fetchCredentials(for: item)
            onePasswordMatches = []
            isLoadingOnePassword = false
            await signIn(email: creds.email, password: creds.password)
        } catch {
            isLoadingOnePassword = false
            authError = error.localizedDescription
        }
    }

    func signOut() async {
        pollTask?.cancel()
        pollTask = nil
        await wsManager?.stop()
        wsManager = nil
        await api.signOut()
        KeychainStore.clear()

        isSignedIn = false
        signedInEmail = ""
        isPushConnected = false
        devices = []
        syncFlameAnimation()
        statusBannerError = nil
        authError = nil
        showingSettings = false
        notifiedReadyForSession.removeAll()
        notifiedTenMinForSession.removeAll()
    }

    // MARK: - Data Sync & Live WebSockets

    func refreshAll() async {
        guard isSignedIn else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let ids = try await api.getDeviceIDs()
            if ids.isEmpty {
                devices = []
                statusBannerError = "No saunas found on this MyHarvia account."
                return
            }

            var updatedDevices: [SaunaDevice] = []
            for id in ids {
                var dev = devices.first(where: { $0.id == id }) ?? SaunaDevice(id: id)
                async let stateTask = api.getDeviceState(deviceId: id)
                async let telemetryTask = api.getLatestTelemetry(deviceId: id)

                let state = (try? await stateTask) ?? [:]
                let telemetry = (try? await telemetryTask) ?? [:]

                if !state.isEmpty { dev.applyState(state) }
                if !telemetry.isEmpty { dev.applyTelemetry(telemetry) }
                updatedDevices.append(dev)
            }

            devices = updatedDevices
            if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
                selectedDeviceID = devices.first?.id
                UserDefaults.standard.set(selectedDeviceID, forKey: Keys.selectedDeviceID)
            }
            statusBannerError = nil

            // Persist any rotated refresh token
            if let refresh = await api.currentRefreshToken(), var saved = KeychainStore.load(), saved.refreshToken != refresh {
                saved.refreshToken = refresh
                try? KeychainStore.save(saved)
            }

            for dev in devices {
                recordHeatUpSample(for: dev)
                evaluateNotifications(for: dev)
            }
            syncFlameAnimation()
        } catch {
            statusBannerError = error.localizedDescription
        }
    }

    func selectDevice(_ id: String) {
        selectedDeviceID = id
        UserDefaults.standard.set(id, forKey: Keys.selectedDeviceID)
        syncFlameAnimation()
    }

    private func startLiveUpdates() async {
        await wsManager?.stop()
        pollTask?.cancel()

        do {
            let user = try await api.getUserDetails()
            let manager = HarviaWebSocketManager(api: api) { [weak self] event in
                await self?.handlePushEvent(event)
            }
            self.wsManager = manager
            await manager.start(user: user)
        } catch {
            // Polling fallback will still keep data fresh
        }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // Poll every 60s when push isn't connected, or every 5 min as a safety net when push is live
                let connected = await MainActor.run { self?.isPushConnected ?? false }
                let interval: Duration = connected ? .seconds(300) : .seconds(60)
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                await self?.refreshAll()
            }
        }
    }

    private func handlePushEvent(_ event: HarviaPushEvent) {
        switch event {
        case .connectionChanged(let connected):
            isPushConnected = connected

        case .stateUpdated(let deviceId, let reportedJSON):
            guard let data = reportedJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }

            let targetID = deviceId ?? (dict["deviceId"] as? String) ?? (devices.count == 1 ? devices[0].id : nil)
            guard let targetID, let idx = devices.firstIndex(where: { $0.id == targetID }) else { return }

            devices[idx].applyState(dict)
            recordHeatUpSample(for: devices[idx])
            evaluateNotifications(for: devices[idx])
            syncFlameAnimation()

        case .dataUpdated(let deviceId, let dataJSON, let timestamp):
            guard let data = dataJSON.data(using: .utf8),
                  var dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }
            if let timestamp { dict["timestamp"] = timestamp }

            guard let idx = devices.firstIndex(where: { $0.id == deviceId }) else { return }
            devices[idx].applyTelemetry(dict)
            recordHeatUpSample(for: devices[idx])
            evaluateNotifications(for: devices[idx])
        }
    }

    // MARK: - Commands (Optimistic UI)

    func togglePower() async {
        guard let device = currentDevice else { return }
        let newState = !device.active

        if newState, let reason = device.startBlockReason {
            statusBannerError = reason
            return
        }

        if !newState {
            manuallyStoppedDevices.insert(device.id)
        } else {
            manuallyStoppedDevices.remove(device.id)
        }

        await sendMutation(
            deviceId: device.id,
            payload: ["active": newState ? 1 : 0],
            optimisticUpdate: { dev in
                dev.active = newState
                if !newState {
                    dev.heatOn = false
                    dev.remainingTimeMinutes = 0
                }
            }
        )
    }

    /// Manually triggered one-click restart (from notification action or popover button)
    /// to start a fresh 60-minute cycle while actively using the sauna.
    func restartCycle(deviceId: String? = nil) async {
        let targetId = deviceId ?? currentDevice?.id
        guard let targetId, let device = devices.first(where: { $0.id == targetId }) else { return }

        if let reason = device.startBlockReason {
            statusBannerError = reason
            NotificationManager.shared.send(
                title: "Couldn't Restart \(device.displayName)",
                body: reason,
                identifier: "saunabar.restart-error.\(device.id)"
            )
            return
        }

        isSendingCommand = true
        statusBannerError = nil
        manuallyStoppedDevices.insert(device.id)
        defer {
            isSendingCommand = false
            manuallyStoppedDevices.remove(device.id)
        }

        do {
            if device.active {
                try await api.requestStateChange(deviceId: device.id, payload: ["active": 0])
                try? await Task.sleep(for: .milliseconds(1500))
            }
            try await api.requestStateChange(deviceId: device.id, payload: ["active": 1])

            notifiedTenMinForSession.remove(device.id)
            if let idx = devices.firstIndex(where: { $0.id == device.id }) {
                devices[idx].active = true
                devices[idx].remainingTimeMinutes = 60
            }
            lastActiveState[device.id] = true
            await refreshAll()
        } catch {
            statusBannerError = error.localizedDescription
            NotificationManager.shared.send(
                title: "Couldn't Restart \(device.displayName)",
                body: error.localizedDescription,
                identifier: "saunabar.restart-error.\(device.id)"
            )
        }
    }

    func setTargetTemperature(celsius: Int, debounced: Bool = false) {
        guard let device = currentDevice else { return }
        let clamped = max(40, min(90, celsius))

        if let idx = devices.firstIndex(where: { $0.id == device.id }) {
            devices[idx].targetTempC = clamped
        }

        targetTempDebounceTask?.cancel()
        targetTempDebounceTask = Task { [weak self] in
            if debounced {
                try? await Task.sleep(for: .milliseconds(450))
            }
            guard !Task.isCancelled else { return }
            await self?.sendMutation(
                deviceId: device.id,
                payload: ["targetTemp": clamped],
                optimisticUpdate: { $0.targetTempC = clamped }
            )
        }
    }

    func stepTargetTemperature(deltaDisplayDegrees: Int) {
        guard let device = currentDevice else { return }
        let currentDisplay = temperatureUnit.displayValue(fromCelsius: Double(device.targetTempC))
        let nextDisplay = currentDisplay + deltaDisplayDegrees
        var nextC = temperatureUnit.toCelsius(fromDisplay: Double(nextDisplay))
        // Ensure stepper always moves at least 1°C when stepping in °F
        if nextC == device.targetTempC {
            nextC = device.targetTempC + (deltaDisplayDegrees > 0 ? 1 : -1)
        }
        setTargetTemperature(celsius: nextC, debounced: false)
    }

    func toggleLight() async {
        guard let device = currentDevice else { return }
        let next = !device.lightsOn
        await sendMutation(
            deviceId: device.id,
            payload: ["light": next ? 1 : 0],
            optimisticUpdate: { $0.lightsOn = next }
        )
    }

    func toggleFan() async {
        guard let device = currentDevice else { return }
        let next = !device.fanOn
        await sendMutation(
            deviceId: device.id,
            payload: ["fan": next ? 1 : 0],
            optimisticUpdate: { $0.fanOn = next }
        )
    }

    private func sendMutation(
        deviceId: String,
        payload: [String: Any],
        optimisticUpdate: (inout SaunaDevice) -> Void
    ) async {
        guard let idx = devices.firstIndex(where: { $0.id == deviceId }) else { return }
        let snapshot = devices[idx]
        optimisticUpdate(&devices[idx])
        syncFlameAnimation()

        isSendingCommand = true
        statusBannerError = nil
        defer { isSendingCommand = false }

        do {
            try await api.requestStateChange(deviceId: deviceId, payload: payload)
        } catch {
            // Roll back optimistic state on failure
            if let currentIdx = devices.firstIndex(where: { $0.id == deviceId }) {
                devices[currentIdx] = snapshot
            }
            syncFlameAnimation()
            statusBannerError = error.localizedDescription
        }
    }

    // MARK: - Notifications

    private func evaluateNotifications(for device: SaunaDevice) {
        let wasActive = lastActiveState[device.id] ?? false
        lastActiveState[device.id] = device.active

        if !device.active {
            notifiedReadyForSession.remove(device.id)
            notifiedTenMinForSession.remove(device.id)

            if wasActive && notifyTenMinutesLeft && !manuallyStoppedDevices.contains(device.id) {
                NotificationManager.shared.send(
                    title: "\(device.displayName) Timer Ended",
                    body: "The 60-minute cycle finished. Click \"Start Another Hour\" if you're still in the sauna.",
                    identifier: "saunabar.shutoff.\(device.id)",
                    categoryIdentifier: NotificationManager.timerCategoryID,
                    userInfo: ["deviceId": device.id]
                )
            }
            manuallyStoppedDevices.remove(device.id)
            return
        }

        if notifyWhenReady && device.isTargetReached && !notifiedReadyForSession.contains(device.id) {
            notifiedReadyForSession.insert(device.id)
            let tempStr = device.currentTempC.map { temperatureUnit.format(celsius: $0) }
                ?? temperatureUnit.format(celsius: Double(device.targetTempC))
            NotificationManager.shared.send(
                title: "\(device.displayName) is Ready",
                body: "Reached target temperature (\(tempStr)). Time to sauna!",
                identifier: "saunabar.ready.\(device.id)"
            )
        }

        if notifyTenMinutesLeft
            && device.remainingTimeMinutes > 0
            && device.remainingTimeMinutes <= 10
            && !notifiedTenMinForSession.contains(device.id)
        {
            notifiedTenMinForSession.insert(device.id)
            NotificationManager.shared.send(
                title: "\(device.displayName) — \(device.remainingTimeMinutes) min left",
                body: "Auto-shutoff in \(device.remainingTimeMinutes) min. Click \"Start Another Hour\" to reset the timer.",
                identifier: "saunabar.timer.\(device.id)",
                categoryIdentifier: NotificationManager.timerCategoryID,
                userInfo: ["deviceId": device.id]
            )
        }
    }

    // MARK: - Self-Update (GitHub Releases)

    private func startBackgroundUpdateChecks() {
        updateCheckTask?.cancel()
        updateCheckTask = Task { [weak self] in
            // Wait a few seconds after launch so startup stays instant
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                await self?.checkForUpdates(manual: false)
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    func checkForUpdates(manual: Bool) async {
        guard !isCheckingForUpdates && !isInstallingUpdate else { return }
        isCheckingForUpdates = true
        if manual { updateStatusMessage = nil }
        defer { isCheckingForUpdates = false }

        do {
            let update = try await AppUpdater.checkForUpdate(currentVersion: currentAppVersion)
            availableUpdate = update
            if manual {
                if let update {
                    updateStatusMessage = "Version \(update.version) is ready to install."
                } else {
                    updateStatusMessage = "You're up to date (v\(currentAppVersion))."
                }
            }
        } catch {
            if manual {
                updateStatusMessage = error.localizedDescription
            }
        }
    }

    func installAvailableUpdate() async {
        guard let release = availableUpdate, !isInstallingUpdate else { return }
        isInstallingUpdate = true
        updateStatusMessage = "Downloading v\(release.version)…"

        do {
            try await AppUpdater.downloadAndInstall(release)
            updateStatusMessage = "Restarting…"
            // Terminate so the detached updater script swaps SaunaBar.app and relaunches it
            NSApp.terminate(nil)
        } catch {
            isInstallingUpdate = false
            updateStatusMessage = error.localizedDescription
            statusBannerError = error.localizedDescription
        }
    }

    // MARK: - Launch at Login

    func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            statusBannerError = "Launch at Login requires running SaunaBar.app."
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = Self.readLaunchAtLoginStatus()
        } catch {
            statusBannerError = "Could not update Launch at Login: \(error.localizedDescription)"
            launchAtLogin = Self.readLaunchAtLoginStatus()
        }
    }

    private static func readLaunchAtLoginStatus() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }
}
