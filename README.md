# OmaNetHub — Omarchy Network Hub

Unified Network, Tailscale, and Firewall management plugin for [Omarchy](https://omarchy.org/).

Combines Wi-Fi controls, DNS/band management, signal & latency diagnostics, Tailscale peer browsing with Taildrop file sharing, and UFW firewall management — in a single bar widget.

## Screenshots

| Network | Tailnet | Firewall |
|---|---|---|
| ![Network Tab](assets/network_tab.png) | ![Tailnet Tab](assets/tailnet_tab.png) | ![Firewall Tab](assets/firewall_tab.png) |

<details>
<summary>View individual tabs</summary>

### Network Tab
![Network Tab](assets/network_tab.png)

### Tailnet Tab
![Tailnet Tab](assets/tailnet_tab.png)

### Firewall Tab
![Firewall Tab](assets/firewall_tab.png)

</details>

## Features

### Network
- Wi-Fi radio toggle, restart, and QR code (via `omarchy.wifiqr`)
- Live connection state from Quickshell's native `Networking` service (NetworkManager over D-Bus, signal-driven — no polling flicker)
- One unified network list: active network first, then saved networks by signal, then nearby networks; saved networks carry a `Saved` badge and out-of-range ones are hidden
- In-place credential management for saved networks: update the password (rewrites the PSK on every matching profile) or forget the profile (with confirmation); a failed connection that looks like an auth error opens the password field automatically
- Wi-Fi discovery when offline: nearby networks with signal, security, and saved-state badges, auto-connect to known networks, inline password entry with error reporting, rescan and disconnect actions
- Connected SSID, interface, frequency/band, signal strength, bitrate, and latency (router + internet ping via `omarchy-network-status`), laid out in two columns to save vertical space
- Local IP / gateway display with one-click copy to clipboard (`wl-copy`)
- Wi-Fi band steering: Auto / 2.4 GHz / 5 GHz (via `omarchy-network-band`)
- DNS provider presets: DHCP, Cloudflare, Google, Mullvad, Custom (via `omarchy-dns`)
- Data usage in two clearly labelled metrics: **session** totals since boot (interface counters, matches `btop`) and **today** totals from `vnstat` (survives reboots)
- Speed test summon (via `omarchy.speedtest`)

### Tailnet (Tailscale)
- Status card for this device: hostname, Tailscale IP, OS icon, online indicator, toggle (`tailscale up` / `down`)
- Peer list from `tailscale status --json` with OS icons, IP, DNS name, online state
- Exit node management: active exit node with one-click disconnect, available exit nodes switchable from peer cards
- Copy actions: IPv4, hostname, or DNS name per peer
- Taildrop file sharing:
  - Per-peer send button (opens file picker if no files pre-selected)
  - Drag & drop files onto the bar icon or anywhere in the panel
  - Auto-send when only one online peer exists, otherwise peer picker
- Admin console shortcut (`https://login.tailscale.com/admin/machines`)

### Firewall (UFW)
- UFW status card: active/inactive, rule count, enable/disable toggle
- Allowed incoming rules list (parsed from `/etc/ufw/user.rules`) with per-rule close action
- Open a port: port number + TCP/UDP chip, with quick presets (22, 80, 3000, 5173, 8080)
- Uses passwordless `sudo -n` when configured, falling back to `pkexec` (Omarchy Polkit)
- View verbose status in floating terminal

### Performance & Localization
- Lazy-loaded tabs, dialogs, and inline password fields plus a virtualized Wi-Fi `ListView` for instant panel opens
- Parallel status probes in `status.sh` when open and a minimal `--light` check while closed
- Live translation support via `Commons.Translations` (`i18n/en.json`)

### Input safety
- The Wi-Fi password and firewall port fields are custom QML inputs; they do not instantiate Qt's native text input, which reads clipboard text automatically when the clipboard changes
- Paste is explicit and byte-bounded: `bin/clipboard-paste` streams `wl-paste` through `head -c` under `timeout`, so at most 4 KiB and 2 seconds reach the shell
- `Ctrl+V`, `Shift+Insert`, `Ctrl+Shift+V`, and middle-click (primary selection) all use the same bounded path; supports click/drag selection, `Ctrl+Left`/`Right`, `Ctrl+Backspace`/`Delete`, and `Ctrl+C`/`Ctrl+X` on non-password fields

### Folio (Files) Integration (Optional)
- **Send via Taildrop** right-click Share submenu for Folio (Omarchy's default file manager). Right-click any file(s) → Share → Send via Taildrop → choose any online peer (including Android/iOS mobile devices).
- Explicit installation & removal scripts provided in `bin/`:
  - **Install**: `~/.config/omarchy/plugins/yashwanth.link/bin/install-folio-plugin`
  - **Uninstall**: `~/.config/omarchy/plugins/yashwanth.link/bin/uninstall-folio-plugin`

## Installation

```bash
omarchy plugin add https://github.com/yashwk/OmaNetHub.git
```

The plugin is installed to `~/.config/omarchy/plugins/yashwanth.link/` as a git checkout.

Then enable it (defaults to the `right` bar section via `manifest.json`):

```bash
omarchy plugin enable yashwanth.link
# or enable via Omarchy menu → Setup → Plugins
```

To update later:

```bash
omarchy plugin update yashwanth.link
# or update all
omarchy plugin update
```

### Manual install

1. Clone to `~/.config/omarchy/plugins/yashwanth.link/`:
   ```bash
   git clone https://github.com/yashwk/OmaNetHub.git ~/.config/omarchy/plugins/yashwanth.link
   ```
2. `omarchy plugin enable yashwanth.link`
3. `omarchy restart shell`

## Usage

### Bar icon & keyboard navigation
The widget shows signal/network state (`󰤨` / `󰤥` / `󰤟` / `󰈀` for wired, `󰤮` when offline) in the bar. Click to open the three-tab panel (Network / Tailnet / Firewall). The tab bar shows badges: signal %, peer count, or UFW rule count.

- `1` / `2` / `3` or `Left` / `Right`: switch between Network, Tailnet, and Firewall tabs
- `r`: refresh status immediately
- `Tab` / `Shift+Tab`: switch to neighboring bar panels
- `Esc`: clear an active drop selection or close the panel

### Drag & Drop (Taildrop)
- Drag file(s) over the **bar icon** — the panel auto-opens to Tailnet with a drop target.
- Drop files onto a **peer row** inside the panel to send directly to that peer.
- Drop files onto the **panel overlay** — if one online peer, sends immediately; if multiple, pick the target device; choose Cancel to abort.

Behind the scenes, sends use `tailscale file cp` via `bin/taildrop-direct-send` and `bin/taildrop-menu-send` (with `omarchy-file-select` / `omarchy-menu-select` helpers).

### Folio Context Menu
To install or remove the "Send via Taildrop" Share submenu plugin in Folio (Omarchy's default Files app):

- Install:
  ```bash
  ~/.config/omarchy/plugins/yashwanth.link/bin/install-folio-plugin
  ```
  Then press `F5` in Folio (or reopen Folio) to activate it.
- Remove:
  ```bash
  ~/.config/omarchy/plugins/yashwanth.link/bin/uninstall-folio-plugin
  ```

## Requirements

- Omarchy shell (`omarchy-shell` / Quickshell) — `omarchy plugin` and `omarchy-shell shell summon` helpers
- `tailscale` CLI (for Tailnet tab; optional otherwise) — `tailscale status --json`
- `jq` (parsing `tailscale` JSON in `status.sh`)
- `wl-copy` (clipboard copy) and `wl-paste` (bounded clipboard paste)
- `nmcli` / NetworkManager (network state, optional helpers: `omarchy-network-status`, `omarchy-network-band`, `omarchy-dns`, `omarchy-wifiqr`, `omarchy.speedtest`)
- `vnstat` (optional; adds the "today" data usage total and daily cap alerts, session totals come from `/sys/class/net` either way)
- `ufw` (optional, Firewall tab)
- `xdg-open` (admin console link)
- Folio (optional, for the Share → Send via Taildrop plugin)

All dependencies are soft — tabs degrade gracefully when tools are missing.

## Configuration

No extra config required. The widget defaults to `right` (`barWidget.defaultSection`) and persists as `yashwanth.link` in `~/.config/omarchy/shell.json` once enabled.

To customize position:

```bash
omarchy bar move yashwanth.link --section center
```

## Tests

```bash
node --test test/model.test.js
omarchy plugin validate .
```
## License

MIT — see [LICENSE](LICENSE) 

---
