# OmaNetHub — Omarchy Network Hub

Unified Network, Tailscale, and Firewall management plugin for [Omarchy](https://omarchy.org/).

Combines Wi-Fi controls (including Enterprise 802.1X and hidden networks), captive portal sign-in, DNS/band management, live throughput & latency diagnostics, daily data cap tracking, Tailscale peer/account/Mullvad management with Taildrop file sharing, and UFW firewall management — in a single bar widget.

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
- Live connection and connectivity state from Quickshell's native `Networking` service (NetworkManager over D-Bus)
- Captive portal detection with urgent bar icon highlight and one-click **Open Captive Portal** action (`omarchy-network-captive-portal`)
- Unified Wi-Fi list in a virtualized `ListView`: active network first, then saved networks by signal, then nearby networks
- In-place credential management: show/hide password toggle, Enterprise 802.1X identity field, password update, profile forget with confirmation, and hidden SSID connect form
- Connected SSID, interface, frequency/band, signal strength, live Rx/Tx transfer speed, and latency (router + internet ping via `omarchy-network-status`)
- Local IP / gateway display with one-click copy to clipboard (`wl-copy`)
- Wi-Fi band steering: Auto / 2.4 GHz / 5 GHz (via `omarchy-network-band`)
- DNS provider presets: DHCP, Cloudflare, Google (or AliDNS in `cn` region), Mullvad, Custom (via `omarchy-dns`), plus active resolver IP readout
- Data usage & daily cap: session totals since boot (`/sys/class/net`), today totals (`vnstat`), and an in-panel **Daily Cap** selector (`Off`, `1 GB`, `5 GB`, `10 GB`, or custom GB)
- Speed test summon (via `omarchy.speedtest`)

### Tailnet (Tailscale)
- Status card for this device: hostname, Tailscale IP, OS icon, online / `NeedsLogin` status with **Sign In** action, and toggle
- Multi-account profile switcher (`tailscale switch --list`)
- Searchable, virtualized peer list with OS icons, IP, DNS name, and online state
- Quick actions on online desktop peers: **Browse SFTP** in Folio, **Tailscale SSH** in terminal, **Copy** (IPv4, Hostname, DNS Name), and **Send Taildrop**
- Exit node management: active exit node disconnect, tailnet peer exit nodes, and collapsible searchable **Mullvad Exit Nodes** picker
- Bidirectional Taildrop file sharing:
  - Send per-peer, or drag & drop onto the bar icon, peer row, or panel overlay
  - Receive queued Taildrop files to `~/Downloads/Taildrop`
- Admin console shortcut (`https://login.tailscale.com/admin/machines`)

### Firewall (UFW)
- UFW status card: active/inactive, rule count, default incoming policy, and enable/disable toggle
- Allowed/limited incoming rules list (parsed from `/etc/ufw/user.rules`) with per-rule close action
- Open a port: port number, `TCP`/`UDP`, `Allow`/`Limit` mode, quick source presets (`Any` / `Tailnet 100.64.0.0/10` / custom CIDR), optional comment, and port presets (`22`, `80`, `3000`, `5173`, `8080`)
- Uses passwordless `sudo -n` when configured, falling back to `pkexec` (Omarchy Polkit)
- View verbose status in floating terminal

### Performance & Localization
- Lazy-loaded tabs, dialogs, hidden-SSID form, Mullvad picker, and inline password prompts for instant panel opens
- Parallel status probes in `status.sh` when open and a minimal `--light` check while closed
- Live translation support via `Commons.Translations` (`en`, `da`, `de`, `es`, `fr`, `hi`, `ja`, `pt-BR`, `zh-CN`)

### Input safety
- The Wi-Fi password, search, and firewall fields are custom QML inputs (`BoundedTextField.qml`); they do not instantiate Qt's native text input, which reads clipboard text automatically on clipboard changes
- Paste is explicit and byte-bounded: `bin/clipboard-paste` streams `wl-paste` through `head -c` under `timeout` (at most 4 KiB and 2 seconds)
- `Ctrl+V`, `Shift+Insert`, `Ctrl+Shift+V`, and middle-click (primary selection) all use the bounded path; supports click/drag selection, `Ctrl+Left`/`Right`, `Ctrl+Backspace`/`Delete`, and `Ctrl+C`/`Ctrl+X` on unmasked fields

### Folio (Files) Integration (Optional)
- **Send via Taildrop** right-click Share submenu for Folio (Omarchy's default file manager), including Android/iOS mobile devices
- Explicit installation & removal scripts in `bin/`:
  - **Install**: `~/.config/omarchy/plugins/yashwanth.link/bin/install-folio-plugin`
  - **Uninstall**: `~/.config/omarchy/plugins/yashwanth.link/bin/uninstall-folio-plugin`

## Installation

```bash
omarchy plugin add https://github.com/yashwk/OmaNetHub.git
omarchy plugin enable yashwanth.link
```

To update later:

```bash
omarchy plugin update yashwanth.link
```

### Manual install

1. Clone to `~/.config/omarchy/plugins/yashwanth.link/`:
   ```bash
   git clone https://github.com/yashwk/OmaNetHub.git ~/.config/omarchy/plugins/yashwanth.link
   ```
2. `omarchy plugin enable yashwanth.link`
3. `omarchy restart shell`

## Usage

### Keyboard navigation
- `1` / `2` / `3` or `Left` / `Right`: switch between Network, Tailnet, and Firewall tabs
- `Up` / `Down`: move cursor through Wi-Fi networks, Tailnet peers, or UFW rules
- `Enter` / `Space`: connect or open credentials on a Wi-Fi row, send Taildrop on a peer, or delete a selected UFW rule
- `r`: refresh status immediately
- `Tab` / `Shift+Tab`: switch to neighboring bar panels
- `Esc`: clear an active drop selection or close the panel

## Configuration

The widget defaults to `right` (`barWidget.defaultSection`) and persists as `yashwanth.link` in `~/.config/omarchy/shell.json`. Optional inline settings inside the `yashwanth.link` entry:

```json
{
  "id": "yashwanth.link",
  "defaultTab": "network",
  "pingEnabled": true,
  "showTailnet": true,
  "showFirewall": true
}
```

## Tests & Validation

```bash
node --test test/*.test.js
bash -n status.sh action.sh bin/* folio-plugin/peers folio-plugin/send
omarchy plugin validate .
```

## License

MIT — see [LICENSE](LICENSE)
