# SaunaBar

Control your **Harvia Xenio WiFi** sauna (MyHarvia cloud) directly from your **macOS menu bar** or your **Omarchy Linux top bar**.

![SaunaBar preview](preview.png)

## Features

- **Live bar readout:** Flame icon plus live temperature while heating (°F or °C).
- **One-click 1Password sign-in:** Works with the 1Password CLI (`op`) — plus a dedicated sign-in window on macOS that works with 1Password Autofill (`⌘\`).
- **Full heater control:** Start/stop heating, adjust target temperature (slider, steppers, or quick presets), and toggle cabin light (and fan if wired).
- **Real-time status & safety awareness:** Displays door-open and remote-start-armed status from the Xenio panel, plus remaining session time on North American UL 875 models.
- **Desktop notifications:** Optional alerts when your sauna reaches target temperature and 10 minutes before auto-shutoff — with a one-click **"Start Another Hour"** action button.
- **Built-in self-updater (macOS):** Automatically checks GitHub Releases daily (or manually from Settings) and updates & relaunches in one click.
- **Zero third-party dependencies:**
  - **macOS (`macos/`):** Pure SwiftUI (`MenuBarExtra`), `CryptoKit`, `URLSessionWebSocketTask`, and macOS Keychain.
  - **Omarchy (`omarchy/`):** Native Quickshell QML (`qs.Ui`) + pure Python 3 standard library (`saunabar-api.py`), with credentials stored locally with `0600` permissions in `~/.config/saunabar/credentials.json`.

---

## Omarchy Installation

### Install

```bash
omarchy-plugin-add https://github.com/calvincorreli/saunabar.git --enable
```

### External Dependencies (Omarchy)

- **Required:** `python3` (standard library only — no `pip` packages needed)
- **Optional:**
  - `op` ([1Password CLI](https://developer.1password.com/docs/cli/)) for one-click 1Password sign-in
  - `notify-send` (`libnotify`) for ready / auto-shutoff desktop notifications

### Usage (Omarchy)

- **Left-click** the flame icon on the Omarchy bar to open the SaunaBar panel.
- **Right-click** the flame icon to refresh immediately.
- **Sign in** with 1Password (one click) or enter your MyHarvia email and password.
- Use the **Settings** gear inside the panel to switch °F/°C, toggle desktop notifications, inspect Xenio diagnostics, or sign out.

### Removal (Omarchy)

```bash
omarchy-plugin-disable io.github.calvincorreli.saunabar
omarchy-plugin-remove io.github.calvincorreli.saunabar
rm -rf ~/.config/saunabar
```

---

## macOS Installation

Requires **macOS 14 (Sonoma)** or newer and a Harvia **Xenio WiFi** panel (`CX170`, `CX110`, etc.).

### Build & install from source (recommended)

```bash
git clone https://github.com/calvincorreli/saunabar.git
cd saunabar/macos
./scripts/bundle.sh --install
open /Applications/SaunaBar.app
```

### Or download a prebuilt release

1. Download `SaunaBar-*-macOS-arm64.zip` from [GitHub Releases](https://github.com/calvincorreli/saunabar/releases).
2. Unzip and drag `SaunaBar.app` to `/Applications`.
3. Clear the quarantine attribute once (the release build is ad-hoc signed):
   ```bash
   xattr -dr com.apple.quarantine /Applications/SaunaBar.app
   open /Applications/SaunaBar.app
   ```

---

## Running Tests

```bash
# macOS (Swift)
cd macos && swift test

# Omarchy (Python)
cd omarchy && python3 -m unittest discover -s tests -v
```

## License

[MIT](LICENSE)
