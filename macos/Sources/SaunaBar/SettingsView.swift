import AppKit
import SaunaBarCore
import SwiftUI

struct SettingsView: View {
    @Bindable var vm: SaunaViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                Button {
                    vm.showingSettings = false
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 14, weight: .medium))
                    }
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .foregroundStyle(.orange)

                Spacer()
                Text("Settings")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    // Preferences card — big, spacious rows with switches
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Temperature unit")
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                    Picker("", selection: $vm.temperatureUnit) {
                        Text("°F").tag(TemperatureUnit.fahrenheit)
                        Text("°C").tag(TemperatureUnit.celsius)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.large)
                    .frame(width: 112)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider().padding(.leading, 16)

                switchRow(
                    title: "Notify when ready",
                    subtitle: "Alert when the sauna reaches target temp",
                    isOn: $vm.notifyWhenReady
                )

                Divider().padding(.leading, 16)

                switchRow(
                    title: "10-minute warning",
                    subtitle: "Alert before the 1-hour auto-shutoff",
                    isOn: $vm.notifyTenMinutesLeft
                )

                Divider().padding(.leading, 16)

                switchRow(
                    title: "Show light control",
                    subtitle: "Display cabin light toggle on the dashboard",
                    isOn: $vm.showLightControl
                )

                Divider().padding(.leading, 16)

                switchRow(
                    title: "Show fan control",
                    subtitle: "Display ventilation fan toggle when available",
                    isOn: $vm.showFanControl
                )

                Divider().padding(.leading, 16)

                switchRow(
                    title: "Launch at login",
                    subtitle: "Keep SaunaBar in your menu bar automatically",
                    isOn: Binding(
                        get: { vm.launchAtLogin },
                        set: { vm.setLaunchAtLogin($0) }
                    )
                )
            }
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )

            // Updates card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Updates")
                            .font(.system(size: 14, weight: .medium))
                        Text(vm.updateStatusMessage ?? "SaunaBar v\(vm.currentAppVersion)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let update = vm.availableUpdate {
                        Button {
                            Task { await vm.installAvailableUpdate() }
                        } label: {
                            HStack(spacing: 5) {
                                if vm.isInstallingUpdate {
                                    ProgressView().controlSize(.small)
                                }
                                Text(vm.isInstallingUpdate ? "Updating…" : "Update to v\(update.version)")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .disabled(vm.isInstallingUpdate)
                    } else {
                        Button {
                            Task { await vm.checkForUpdates(manual: true) }
                        } label: {
                            HStack(spacing: 5) {
                                if vm.isCheckingForUpdates {
                                    ProgressView().controlSize(.small)
                                }
                                Text(vm.isCheckingForUpdates ? "Checking…" : "Check Now")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(vm.isCheckingForUpdates)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )

            // Diagnostics card
            if let device = vm.currentDevice {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sauna Diagnostics")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 7) {
                        diagRow("Device ID", device.id)
                        if let fw = device.firmwareVersion {
                            diagRow("Firmware", fw)
                        }
                        if let rssi = device.wifiRSSI {
                            diagRow("Wi-Fi Signal", "\(rssi) dBm")
                        }
                        if let bits = device.statusBits {
                            diagRow("Status Bits", bits.hexDescription)
                            diagRow("Remote Armed", bits.remoteAllowed ? "Yes" : "No")
                            diagRow("Door Contact", bits.doorOpen ? "Open" : "Closed")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                }
            }

            // Account footer
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MyHarvia Account")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(vm.signedInEmail)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                }
                Spacer()
                Button("Sign Out", role: .destructive) {
                    Task { await vm.signOut() }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .padding(.horizontal, 4)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
            .frame(height: 480)
        }
    }

    private func switchRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(.orange)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
