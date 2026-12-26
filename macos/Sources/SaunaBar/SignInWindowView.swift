import AppKit
import SaunaBarCore
import SwiftUI

/// Dedicated standard macOS sign-in window titled "MyHarvia — Sign In".
/// Spacious, warm, unhurried design that stays open when 1Password Quick Access
/// or Universal Autofill (⌘\) takes focus.
struct SignInWindowView: View {
    @Bindable var vm: SaunaViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var email: String = ""
    @State private var password: String = ""
    @FocusState private var focusedField: Field?

    private enum Field {
        case email, password
    }

    var body: some View {
        VStack(spacing: 26) {
            // Warm centered welcome header
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.18))
                        .frame(width: 78, height: 78)
                        .blur(radius: 10)

                    RoundedRectangle(cornerRadius: 18, style: .continuous)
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
                        .frame(width: 60, height: 60)
                        .shadow(color: Color.orange.opacity(0.35), radius: 14, y: 6)

                    Image(systemName: "flame.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 6) {
                    Text("Welcome to SaunaBar.")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)

                    Text("Connect your MyHarvia account so you can warm up the sauna right from your menu bar.")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 340)
                }
            }

            // 1Password one-click sign-in
            if vm.onePasswordAvailable {
                VStack(spacing: 12) {
                    Button {
                        Task { await vm.signInWithOnePassword() }
                    } label: {
                        HStack(spacing: 9) {
                            if vm.isLoadingOnePassword {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "key.fill")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            Text(vm.isLoadingOnePassword ? "Waiting for 1Password…" : "Sign in with 1Password")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(red: 0.05, green: 0.48, blue: 0.94))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isLoadingOnePassword || vm.isSigningIn)
                    .opacity(vm.isLoadingOnePassword || vm.isSigningIn ? 0.65 : 1)

                    if !vm.onePasswordMatches.isEmpty {
                        onePasswordPicker
                    }
                }

                HStack(spacing: 12) {
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
                    Text("or autofill (⌘\\) / type your login")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
                }
            }

            // Spacious, friendly email + password fields
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MyHarvia email")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)

                    TextField("you@example.com", text: $email)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .textContentType(.username)
                        .disableAutocorrection(true)
                        .focused($focusedField, equals: .email)
                        .accessibilityLabel("MyHarvia Email")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(
                                    focusedField == .email ? Color.orange.opacity(0.85) : Color.primary.opacity(0.14),
                                    lineWidth: focusedField == .email ? 2 : 1
                                )
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { focusedField = .email }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Password")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)

                    SecureField("Your MyHarvia password", text: $password)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .accessibilityLabel("MyHarvia Password")
                        .onSubmit { submit() }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(
                                    focusedField == .password ? Color.orange.opacity(0.85) : Color.primary.opacity(0.14),
                                    lineWidth: focusedField == .password ? 2 : 1
                                )
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { focusedField = .password }
                }
            }

            if let error = vm.authError {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 14))
                        .padding(.top, 1)
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
            }

            VStack(spacing: 14) {
                Button(action: submit) {
                    HStack(spacing: 8) {
                        if vm.isSigningIn && !vm.isLoadingOnePassword {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(vm.isSigningIn ? "Signing you in…" : "Sign in to MyHarvia")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.98, green: 0.54, blue: 0.14),
                                        Color(red: 0.90, green: 0.36, blue: 0.12),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(vm.isSigningIn || vm.isLoadingOnePassword || email.isEmpty || password.isEmpty)
                .opacity((vm.isSigningIn || vm.isLoadingOnePassword || email.isEmpty || password.isEmpty) ? 0.45 : 1)

                Text("Your login stays right here in your Mac's Keychain — nowhere else.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 34)
        .frame(width: 460)
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            focusedField = .email
        }
        .onChange(of: vm.isSignedIn) { _, signedIn in
            if signedIn {
                dismiss()
            }
        }
    }

    private var onePasswordPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Which 1Password login is your sauna?")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            ForEach(vm.onePasswordMatches) { item in
                Button {
                    Task { await vm.selectOnePasswordItem(item) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "key.horizontal.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.primary)
                            if let hint = item.usernameHint, !hint.isEmpty {
                                Text(hint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let vault = item.vaultName {
                            Text(vault)
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private func submit() {
        Task {
            await vm.signIn(email: email, password: password)
        }
    }
}
