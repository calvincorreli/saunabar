import AppKit
import SaunaBarCore
import SwiftUI

struct PopoverView: View {
    @Bindable var vm: SaunaViewModel
    @Environment(\.openWindow) private var openWindow
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            if !vm.isSignedIn {
                SignInView(vm: vm)
            } else if vm.showingSettings {
                SettingsView(vm: vm)
            } else {
                DashboardView(vm: vm)
            }
        }
        .frame(width: 390)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { measuredHeight = geo.size.height }
                    .onChange(of: geo.size.height) { _, newHeight in
                        measuredHeight = newHeight
                    }
            }
        )
        .background(PopoverWindowResizer(targetHeight: measuredHeight))
        .onAppear {
            if !vm.isSignedIn {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .onChange(of: vm.onePasswordMatches) { _, matches in
            if !matches.isEmpty {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "sign-in")
            }
        }
    }
}

/// Keeps the `MenuBarExtra(.window)` backing `NSPanel` tightly sized to the active view's
/// height and anchored flush to the top edge under the menu bar, eliminating ghost margins
/// when switching between Dashboard and Settings.
private struct PopoverWindowResizer: NSViewRepresentable {
    let targetHeight: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { resizeWindow(for: view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { resizeWindow(for: nsView) }
    }

    private func resizeWindow(for view: NSView) {
        guard targetHeight > 40, let window = view.window else { return }
        let clampedHeight = ceil(targetHeight)
        let oldFrame = window.frame
        let contentHeight = window.contentLayoutRect.height
        let chromeDelta = oldFrame.height - contentHeight
        let newWindowHeight = clampedHeight + max(0, chromeDelta)
        guard abs(oldFrame.height - newWindowHeight) > 1 else { return }
        let newFrame = NSRect(
            x: oldFrame.origin.x,
            y: oldFrame.maxY - newWindowHeight,
            width: oldFrame.width,
            height: newWindowHeight
        )
        window.setFrame(newFrame, display: true, animate: false)
    }
}

// MARK: - Sign In View

private struct SignInView: View {
    @Bindable var vm: SaunaViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.18))
                        .frame(width: 72, height: 72)
                        .blur(radius: 10)

                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.60, blue: 0.16),
                                    Color(red: 0.88, green: 0.27, blue: 0.14),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 54, height: 54)
                        .shadow(color: Color.orange.opacity(0.32), radius: 12, y: 5)

                    Image(systemName: "flame.fill")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 5) {
                    Text("Welcome to SaunaBar.")
                        .font(.system(size: 22, weight: .bold, design: .rounded))

                    Text("Sign in with your MyHarvia account to warm up your sauna from the menu bar.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 10) {
                if vm.onePasswordAvailable {
                    Button {
                        Task { await vm.signInWithOnePassword() }
                    } label: {
                        HStack(spacing: 8) {
                            if vm.isLoadingOnePassword || vm.isSigningIn {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "key.fill")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text(
                                vm.isLoadingOnePassword
                                    ? "Waiting for 1Password…"
                                    : (vm.isSigningIn ? "Signing you in…" : "Sign in with 1Password")
                            )
                            .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(red: 0.05, green: 0.48, blue: 0.94))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isLoadingOnePassword || vm.isSigningIn)
                    .opacity(vm.isLoadingOnePassword || vm.isSigningIn ? 0.65 : 1)
                }

                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "sign-in")
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "envelope.fill")
                            .font(.system(size: 13, weight: .medium))
                        Text("Sign in with email & password")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Opens a spacious sign-in window that works with 1Password Autofill (⌘\\)")
            }

            if let error = vm.authError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 13))
                        .padding(.top, 1)
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(11)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
            }

            HStack {
                Text("Saved in your Mac's Keychain")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
    }
}

// MARK: - Main Dashboard

private struct DashboardView: View {
    @Bindable var vm: SaunaViewModel

    var body: some View {
        VStack(spacing: 16) {
            headerBar

            if let update = vm.availableUpdate {
                updateBanner(for: update)
            }

            if let error = vm.statusBannerError {
                errorBanner(error)
            }

            if let device = vm.currentDevice {
                heroCard(for: device)
                safetyBannerIfNeeded(for: device)
                powerButton(for: device)
                targetTempCard(for: device)
                accessoriesRow(for: device)
            } else if vm.isRefreshing {
                ProgressView("Loading sauna…")
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                emptyState
            }

            Divider()
            footerBar
        }
        .padding(20)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            if vm.devices.count > 1 {
                Menu {
                    ForEach(vm.devices) { dev in
                        Button {
                            vm.selectDevice(dev.id)
                        } label: {
                            HStack {
                                Text(dev.displayName)
                                if dev.id == vm.currentDevice?.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(vm.currentDevice?.displayName ?? "My Sauna")
                            .font(.headline)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } else {
                Text(vm.currentDevice?.displayName ?? "My Sauna")
                    .font(.headline)
                    .lineLimit(1)
            }

            // Live WebSocket indicator
            HStack(spacing: 4) {
                Circle()
                    .fill(vm.isPushConnected ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(vm.isPushConnected ? "Live" : "Sync")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .help(vm.isPushConnected ? "Real-time updates active" : "Polling cloud every minute")

            Spacer()

            Button {
                Task { await vm.refreshAll() }
            } label: {
                Group {
                    if vm.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .medium))
                    }
                }
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .foregroundStyle(.secondary)
            .disabled(vm.isRefreshing)
            .help("Refresh now")

            Button {
                vm.showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .foregroundStyle(.secondary)
            .help("Settings")
        }
    }

    private func heroCard(for device: SaunaDevice) -> some View {
        let accent: Color = {
            if !device.active { return .secondary }
            return device.isTargetReached ? .green : .orange
        }()

        return VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CURRENT")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.6)

                    if let tempC = device.currentTempC {
                        Text(vm.temperatureUnit.format(celsius: tempC))
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(device.active ? .primary : .secondary)
                    } else {
                        Text("--\(vm.temperatureUnit.symbol)")
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    statusPill(for: device, accent: accent)

                    if device.active && device.remainingTimeMinutes > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "timer")
                                .font(.caption2)
                            Text("\(device.remainingTimeMinutes) min left")
                                .font(.caption)
                                .monospacedDigit()
                        }
                        .foregroundStyle(device.remainingTimeMinutes <= 10 ? .orange : .secondary)
                    } else if let humidity = device.humidity, humidity > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "humidity")
                                .font(.caption2)
                            Text("\(humidity)%")
                                .font(.caption)
                                .monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if device.active, let currentC = device.currentTempC {
                let progress = max(0, min(1, (currentC - 20.0) / max(1.0, Double(device.targetTempC) - 20.0)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(6, geo.size.width * progress))
                    }
                }
                .frame(height: 5)

                if !device.isTargetReached {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        if let eta = vm.heatUpEstimate(for: device) {
                            let timeStr = eta.readyAt.formatted(date: .omitted, time: .shortened)
                            Text(verbatim: "Ready ~\(timeStr) (\(eta.minutesRemaining) min)")
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.primary.opacity(0.88))
                            Spacer()
                            Text(eta.formattedRate(unit: vm.temperatureUnit))
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Estimating ready time…")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(device.active ? accent.opacity(0.09) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(device.active ? accent.opacity(0.25) : Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private func statusPill(for device: SaunaDevice, accent: Color) -> some View {
        let label: String
        let icon: String
        if device.active {
            if device.isTargetReached {
                label = "Ready"
                icon = "checkmark.circle.fill"
            } else {
                label = "Heating"
                icon = "flame.fill"
            }
        } else if device.doorOpen == true {
            label = "Door Open"
            icon = "door.left.hand.open"
        } else if device.remoteStartAllowed == false {
            label = "Not Armed"
            icon = "lock.fill"
        } else {
            label = "Off"
            icon = "power"
        }

        return HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(accent.opacity(0.15)))
        .foregroundStyle(accent)
    }

    @ViewBuilder
    private func safetyBannerIfNeeded(for device: SaunaDevice) -> some View {
        if !device.active, let reason = device.startBlockReason {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: device.doorOpen == true ? "door.left.hand.open" : "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.orange.opacity(0.1))
            )
        }
    }

    private func powerButton(for device: SaunaDevice) -> some View {
        let blocked = !device.active && device.startBlockReason != nil
        let isOff = !device.active
        let showRestart = device.active && device.remainingTimeMinutes > 0 && device.remainingTimeMinutes <= 15
        return VStack(spacing: 8) {
            Button {
                Task { await vm.togglePower() }
            } label: {
                HStack(spacing: 8) {
                    if vm.isSendingCommand {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: device.active ? "power" : "flame.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(device.active ? "Turn Off Sauna" : "Start Heating")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isOff
                                ? LinearGradient(
                                    colors: [
                                        Color(red: 0.98, green: 0.54, blue: 0.14),
                                        Color(red: 0.90, green: 0.36, blue: 0.12),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                : LinearGradient(
                                    colors: [Color.red.opacity(0.9), Color.red.opacity(0.78)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(vm.isSendingCommand || blocked)
            .opacity((vm.isSendingCommand || blocked) ? 0.45 : 1)

            if showRestart {
                Button {
                    Task { await vm.restartCycle(deviceId: device.id) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Start Another Hour")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(vm.isSendingCommand)
            }
        }
    }

    private func targetTempCard(for device: SaunaDevice) -> some View {
        let binding = Binding<Double>(
            get: { Double(device.targetTempC) },
            set: { newC in
                vm.setTargetTemperature(celsius: Int(newC.rounded()), debounced: true)
            }
        )

        return VStack(spacing: 12) {
            HStack {
                Text("Target Temperature")
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        vm.stepTargetTemperature(deltaDisplayDegrees: -1)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    Text(vm.temperatureUnit.format(celsius: Double(device.targetTempC)))
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(minWidth: 52)

                    Button {
                        vm.stepTargetTemperature(deltaDisplayDegrees: 1)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Slider(value: binding, in: 40...90, step: 1)
                .tint(.orange)

            HStack(spacing: 8) {
                ForEach(vm.temperatureUnit.presetsCelsius, id: \.self) { presetC in
                    let isSelected = abs(device.targetTempC - presetC) <= 1
                    Button {
                        vm.setTargetTemperature(celsius: presetC, debounced: false)
                    } label: {
                        Text(vm.temperatureUnit.format(celsius: Double(presetC)))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? .orange : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isSelected ? Color.orange.opacity(0.16) : Color.primary.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(isSelected ? Color.orange.opacity(0.45) : Color.clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    @ViewBuilder
    private func accessoriesRow(for device: SaunaDevice) -> some View {
        let showLight = vm.showLightControl
        let showFan = vm.showFanControl && device.hasFan
        if showLight || showFan {
            HStack(spacing: 8) {
                if showLight {
                    accessoryButton(
                        title: "Light",
                        icon: device.lightsOn ? "lightbulb.fill" : "lightbulb",
                        isOn: device.lightsOn,
                        tint: .yellow
                    ) {
                        Task { await vm.toggleLight() }
                    }
                }

                if showFan {
                    accessoryButton(
                        title: "Fan",
                        icon: "fan.fill",
                        isOn: device.fanOn,
                        tint: .cyan
                    ) {
                        Task { await vm.toggleFan() }
                    }
                }
            }
        }
    }

    private func accessoryButton(
        title: String,
        icon: String,
        isOn: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(isOn ? tint : .secondary)
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                Text(isOn ? "On" : "Off")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? .primary : .secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isOn ? tint.opacity(0.14) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isOn ? tint.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func updateBanner(for release: AppRelease) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.blue)

            VStack(alignment: .leading, spacing: 1) {
                Text("SaunaBar v\(release.version) is out")
                    .font(.system(size: 13, weight: .semibold))
                Text(vm.isInstallingUpdate ? "Downloading & installing…" : "One click to update and relaunch")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                Task { await vm.installAvailableUpdate() }
            } label: {
                if vm.isInstallingUpdate {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 54)
                } else {
                    Text("Update")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.blue))
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(vm.isInstallingUpdate)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.blue.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.blue.opacity(0.28), lineWidth: 1)
        )
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                vm.statusBannerError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.red.opacity(0.1))
        )
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "flame")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No sauna connected yet")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Refresh") {
                Task { await vm.refreshAll() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, minHeight: 110)
    }

    private var footerBar: some View {
        HStack {
            if let updated = vm.currentDevice?.lastUpdated {
                Text("Updated \(updated, style: .relative) ago")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Text(vm.signedInEmail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            Button(vm.temperatureUnit == .fahrenheit ? "°F" : "°C") {
                vm.temperatureUnit = (vm.temperatureUnit == .fahrenheit) ? .celsius : .fahrenheit
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .help("Switch temperature unit")

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
