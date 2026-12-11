#!/bin/bash
export PATH="/usr/bin:/bin"
export LC_ALL=C

# Network Hub actions: <verb> [args...]
#   notify <message>
#   ts-up | ts-down | ts-login [authUrl] | ts-switch <id> | ts-receive
#   ts-ssh <target> | ts-sftp <target>
#   set-exit-node [target] | clear-exit-node
#   wifi-connect <ssid> [--stdin [security]] [--sec <security>] [--identity <user>] [--hidden]
#   wifi-disconnect | wifi-rescan | wifi-forget <ssid> | wifi-toggle | wifi-restart | wifi-qr | speedtest
#   set-band <auto|2.4|5> | set-dns <DHCP|Cloudflare|Google|Mullvad|AliDNS|Custom>
#   set-data-cap <bytes|off>
#   fw-status | fw-enable | fw-disable
#   fw-open <port> [proto] [from] [mode] [comment]
#   fw-close <port> [proto] [from] [action]
#   install-folio | uninstall-folio

verb=$1
shift || true

clean() {
  printf '%s' "$1" | tr -d "<>\"&'" | tr -d '[:cntrl:]'
}

notify() {
  [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ] && return 0
  omarchy notification send -u low -g 󰌗 "Network Hub" "$(clean "$1")" 2>/dev/null
}

fail() {
  [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ] && return 0
  omarchy notification send -u critical -g 󰌗 "Network Hub" "$(clean "$1")" 2>/dev/null
}

run_priv() {
  if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
    printf 'DRY_RUN:'
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  if command -v sudo >/dev/null 2>&1 && timeout 15 sudo -n "$@" >/dev/null 2>&1; then
    return 0
  fi
  if command -v pkexec >/dev/null 2>&1 && timeout 30 pkexec "$@" >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

run_tailscale_set() {
  local target="$1"
  if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
    printf 'DRY_RUN: tailscale set --exit-node=%q\n' "$target"
    return 0
  fi
  if timeout 10 tailscale set --exit-node="$target" >/dev/null 2>&1; then
    return 0
  fi
  run_priv tailscale set --exit-node="$target"
}

validate_port() {
  local port="$1"
  [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}

validate_cidr() {
  local cidr="$1"
  [[ "$cidr" =~ ^[0-9a-fA-F.:/]+$ ]] && [[ "$cidr" != -* ]]
}

validate_target() {
  local t="$1"
  [[ "$t" =~ ^[A-Za-z0-9._:-]+$ ]] && [[ "$t" != -* ]]
}

wifi_profile_uuids() {
  local want="$1" uuid ssid name
  for uuid in $(timeout 5 nmcli -t -f UUID,TYPE connection show 2>/dev/null \
      | awk -F: '$2 ~ /^(802-11-wireless|wifi)$/ {print $1}'); do
    ssid=$(timeout 2 nmcli -g 802-11-wireless.ssid connection show uuid "$uuid" 2>/dev/null)
    ssid=${ssid//\\:/:}
    if [ -n "$ssid" ]; then
      [ "$ssid" = "$want" ] && printf '%s\n' "$uuid"
      continue
    fi
    name=$(timeout 2 nmcli --escape no -g connection.id connection show uuid "$uuid" 2>/dev/null)
    if [ -n "$name" ] && [ "$name" = "$want" ]; then
      printf '%s\n' "$uuid"
    fi
  done
}

case "$verb" in
  notify)
    notify "$1"
    ;;
  ts-up)
    (timeout 15 tailscale up >/dev/null 2>&1 || timeout 15 tailscale up --accept-routes >/dev/null 2>&1) \
      && notify "Tailscale connected" || fail "Tailscale failed to start"
    ;;
  ts-down)
    timeout 10 tailscale down >/dev/null 2>&1 && notify "Tailscale disconnected" || fail "Tailscale failed to stop"
    ;;
  ts-login)
    url="$1"
    if [[ "$url" =~ ^https://[^[:space:]]+$ ]]; then
      xdg-open "$url" >/dev/null 2>&1 &
    else
      omarchy-launch-floating-terminal-with-presentation "tailscale up" &
    fi
    ;;
  ts-switch)
    acct="$1"
    if ! validate_target "$acct"; then
      fail "Invalid Tailscale account"
      echo "Invalid Tailscale account: $acct" >&2
      exit 1
    fi
    if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
      printf 'DRY_RUN: tailscale switch %q\n' "$acct"
      exit 0
    fi
    timeout 10 tailscale switch "$acct" >/dev/null 2>&1 && notify "Switched Tailscale profile" || fail "Failed to switch Tailscale profile"
    ;;
  ts-receive)
    dest="$HOME/Downloads/Taildrop"
    mkdir -p "$dest"
    out=$(timeout 30 tailscale file get "$dest" 2>&1)
    rc=$?
    if [ $rc -eq 0 ]; then
      if printf '%s' "$out" | grep -qi "0 files"; then
        notify "No waiting Taildrop files"
      else
        notify "Saved Taildrop files to Downloads/Taildrop"
        command -v folio >/dev/null 2>&1 && folio "$dest" >/dev/null 2>&1 &
      fi
    else
      fail "${out:-Failed to receive Taildrop files}"
      echo "$out" >&2
      exit 1
    fi
    ;;
  ts-ssh)
    target="$1"
    if ! validate_target "$target"; then
      fail "Invalid SSH target"
      echo "Invalid SSH target" >&2
      exit 1
    fi
    if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
      printf 'DRY_RUN: tailscale ssh %q\n' "$target"
      exit 0
    fi
    omarchy-launch-floating-terminal-with-presentation "tailscale ssh $(printf '%q' "$target")" &
    ;;
  ts-sftp)
    target="$1"
    if ! validate_target "$target"; then
      fail "Invalid SFTP target"
      echo "Invalid SFTP target" >&2
      exit 1
    fi
    uri="sftp://$target/"
    if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
      printf 'DRY_RUN: sftp %q\n' "$uri"
      exit 0
    fi
    command -v gio >/dev/null 2>&1 && timeout 10 gio mount "$uri" </dev/null >/dev/null 2>&1 || true
    if command -v folio >/dev/null 2>&1; then
      folio "$uri" >/dev/null 2>&1 &
    else
      xdg-open "$uri" >/dev/null 2>&1 &
    fi
    ;;
  set-exit-node)
    target="$1"
    if [ -z "$target" ]; then
      if run_tailscale_set ""; then
        notify "Exit node disconnected"
      else
        fail "Failed to disconnect exit node"
        echo "Failed to disconnect exit node" >&2
        exit 1
      fi
    else
      if ! validate_target "$target"; then
        fail "Invalid exit node"
        echo "Invalid exit node: $target" >&2
        exit 1
      fi
      if run_tailscale_set "$target"; then
        notify "Exit node set to $target"
      else
        fail "Failed to set exit node to $target"
        echo "Failed to set exit node to $target" >&2
        exit 1
      fi
    fi
    ;;
  clear-exit-node)
    if run_tailscale_set ""; then
      notify "Exit node disconnected"
    else
      fail "Failed to disconnect exit node"
      echo "Failed to disconnect exit node" >&2
      exit 1
    fi
    ;;
  wifi-connect)
    ssid="$1"
    shift || true
    pw=""
    sec=""
    identity=""
    hidden=0
    use_stdin=0

    # Support legacy positional form (`--stdin [sec]`) and named flags.
    if [ "${1:-}" = "--stdin" ]; then
      use_stdin=1
      shift || true
      if [ $# -gt 0 ] && [[ "${1:-}" != --* ]]; then
        sec="$1"
        shift || true
      fi
    fi
    while [ $# -gt 0 ]; do
      case "$1" in
        --stdin) use_stdin=1 ;;
        --sec) shift; sec="${1:-}" ;;
        --identity) shift; identity="${1:-}" ;;
        --hidden) hidden=1 ;;
      esac
      shift || true
    done

    if [ "$use_stdin" -eq 1 ]; then
      IFS= read -r pw || true
    fi
    if [ -z "$ssid" ]; then
      fail "No Wi-Fi network specified"
      echo "No Wi-Fi network specified" >&2
      exit 1
    fi
    case "$ssid" in
      -*)
        fail "Invalid Wi-Fi network name"
        echo "Invalid Wi-Fi network name: $ssid" >&2
        exit 1
        ;;
    esac
    if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
      printf 'DRY_RUN: wifi-connect %q hidden=%d identity=%q has_pw=%d\n' "$ssid" "$hidden" "$identity" "$([ -n "$pw" ] && echo 1 || echo 0)"
      exit 0
    fi

    if command -v omarchy-network-wifi >/dev/null 2>&1; then
      cmd=(omarchy-network-wifi connect "$ssid")
      [ -n "$identity" ] && cmd+=(--identity "$identity")
      [ "$hidden" -eq 1 ] && cmd+=(--hidden)
      if [ -n "$pw" ]; then
        cmd+=(--password-stdin)
        out=$(printf '%s\n' "$pw" | timeout 30 "${cmd[@]}" 2>&1)
        rc=$?
      else
        out=$(timeout 30 "${cmd[@]}" 2>&1)
        rc=$?
      fi
    elif [ -n "$pw" ]; then
      key_mgmt="wpa-psk"
      sec_lc=$(printf '%s' "$sec" | tr '[:upper:]' '[:lower:]')
      case "$sec_lc" in
        *eap*|*802.1x*|*8021x*)
          if [ -z "$identity" ]; then
            fail "Enterprise Wi-Fi requires an identity"
            echo "Enterprise Wi-Fi requires an identity: $ssid" >&2
            exit 1
          fi
          key_mgmt="wpa-eap"
          ;;
        *sae*|*wpa3*)
          key_mgmt="sae"
          ;;
      esac
      mapfile -t profiles < <(wifi_profile_uuids "$ssid")
      u="${profiles[0]:-}"
      created=0
      if [ -z "$u" ]; then
        u=$(uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid 2>/dev/null)
        timeout 10 nmcli connection add type wifi con-name "$ssid" ssid "$ssid" connection.uuid "$u" autoconnect yes >/dev/null 2>&1
        created=1
        profiles=("$u")
      fi
      for p in "${profiles[@]}"; do
        p_kmgmt="$key_mgmt"
        if [ -z "$sec" ] && [ -z "$identity" ]; then
          existing=$(timeout 2 nmcli -g 802-11-wireless-security.key-mgmt connection show uuid "$p" 2>/dev/null | head -n 1)
          case "$existing" in
            wpa-psk|sae|wpa-eap|wpa-eap-suite-b-192) p_kmgmt="$existing" ;;
          esac
        fi
        if [ "$p_kmgmt" = "wpa-eap" ]; then
          printf 'set wifi-sec.key-mgmt wpa-eap\nset 802-1x.eap peap\nset 802-1x.phase2-auth mschapv2\nset 802-1x.identity %s\nset 802-1x.password %s\nsave\nquit\n' "$identity" "$pw" \
            | timeout 10 nmcli connection edit uuid "$p" >/dev/null 2>&1
        else
          printf 'set wifi-sec.key-mgmt %s\nset wifi-sec.psk %s\nsave\nquit\n' "$p_kmgmt" "$pw" \
            | timeout 10 nmcli connection edit uuid "$p" >/dev/null 2>&1
        fi
      done
      out=$(timeout 25 nmcli connection up uuid "$u" 2>&1)
      rc=$?
      if [ $rc -ne 0 ] && [ "$created" -eq 1 ]; then
        timeout 5 nmcli connection delete uuid "$u" >/dev/null 2>&1 || true
      fi
    else
      if [ "$hidden" -eq 1 ]; then
        out=$(timeout 25 nmcli dev wifi connect "$ssid" hidden yes 2>&1)
        rc=$?
      else
        out=$(timeout 25 nmcli dev wifi connect "$ssid" 2>&1)
        rc=$?
        if [ $rc -ne 0 ]; then
          out=$(timeout 15 nmcli connection up id "$ssid" 2>&1)
          rc=$?
        fi
      fi
    fi

    if [ $rc -eq 0 ]; then
      notify "Connected to $ssid"
    else
      err=$(echo "$out" | sed 's/^Error: //' | head -n 1)
      fail "${err:-Failed to connect to $ssid}"
      echo "$err" >&2
      exit $rc
    fi
    ;;
  wifi-disconnect)
    active=$(timeout 5 nmcli -t -f DEVICE,TYPE,STATE dev status 2>/dev/null | awk -F: '$2=="wifi" && $3 ~ /^connected/ {print $1; exit}')
    if [ -n "$active" ]; then
      if timeout 10 nmcli device disconnect "$active" >/dev/null 2>&1; then
        notify "Wi-Fi disconnected"
      else
        fail "Failed to disconnect Wi-Fi"
        exit 1
      fi
    else
      notify "Wi-Fi disconnected"
    fi
    ;;
  wifi-forget)
    ssid="$1"
    if [ -z "$ssid" ]; then
      fail "No Wi-Fi network specified"
      echo "No Wi-Fi network specified" >&2
      exit 1
    fi
    case "$ssid" in
      -*)
        fail "Invalid Wi-Fi network name"
        echo "Invalid Wi-Fi network name: $ssid" >&2
        exit 1
        ;;
    esac
    mapfile -t forgotten < <(wifi_profile_uuids "$ssid")
    if [ "${#forgotten[@]}" -eq 0 ]; then
      fail "No saved profile for $ssid"
      echo "No saved Wi-Fi profile for $ssid" >&2
      exit 1
    fi
    active_uuid=$(timeout 5 nmcli -t -f UUID,TYPE,ACTIVE connection show 2>/dev/null \
      | awk -F: '$2 ~ /^(802-11-wireless|wifi)$/ && $3=="yes" {print $1; exit}')
    for uuid in "${forgotten[@]}"; do
      if [ -n "$active_uuid" ] && [ "$uuid" = "$active_uuid" ]; then
        timeout 10 nmcli connection down uuid "$uuid" >/dev/null 2>&1 || true
      fi
      timeout 10 nmcli connection delete uuid "$uuid" >/dev/null 2>&1 || {
        fail "Failed to forget $ssid"
        echo "Failed to delete profile $uuid" >&2
        exit 1
      }
    done
    notify "Forgot Wi-Fi network $ssid"
    ;;
  wifi-rescan)
    timeout 5 nmcli dev wifi rescan >/dev/null 2>&1 && notify "Wi-Fi scan refreshed" || true
    ;;
  wifi-toggle)
    current=$(timeout 3 nmcli radio wifi 2>/dev/null)
    if [ "$current" = "enabled" ]; then
      timeout 5 nmcli radio wifi off >/dev/null 2>&1 && notify "Wi-Fi turned off" || fail "Failed to turn off Wi-Fi"
    else
      timeout 5 nmcli radio wifi on >/dev/null 2>&1 && notify "Wi-Fi turned on" || fail "Failed to turn on Wi-Fi"
    fi
    ;;
  wifi-restart)
    if command -v omarchy-restart-wifi >/dev/null 2>&1; then
      omarchy-restart-wifi >/dev/null 2>&1 && notify "Wi-Fi restarted" || fail "Wi-Fi restart failed"
    else
      timeout 5 nmcli radio wifi off && sleep 1 && timeout 5 nmcli radio wifi on && notify "Wi-Fi reset" || fail "Wi-Fi reset failed"
    fi
    ;;
  wifi-qr)
    omarchy-shell shell summon omarchy.wifiqr >/dev/null 2>&1 &
    ;;
  speedtest)
    omarchy-shell shell summon omarchy.speedtest >/dev/null 2>&1 &
    ;;
  set-band)
    band="$1"
    if [[ ! "$band" =~ ^(auto|2\.4|5)$ ]]; then
      fail "Invalid band selection"
      echo "Invalid band selection: $band" >&2
      exit 1
    fi
    if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
      printf 'DRY_RUN: omarchy-network-band %q\n' "$band"
      exit 0
    fi
    if command -v omarchy-network-band >/dev/null 2>&1; then
      omarchy-network-band "$band" >/dev/null 2>&1 && notify "Band set to $band" || fail "Failed to set band"
    fi
    ;;
  set-dns)
    provider="$1"
    if [[ ! "$provider" =~ ^(DHCP|Cloudflare|Google|Mullvad|AliDNS|Custom)$ ]]; then
      fail "Invalid DNS provider"
      echo "Invalid DNS provider: $provider" >&2
      exit 1
    fi
    if [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ]; then
      printf 'DRY_RUN: omarchy-dns %q\n' "$provider"
      exit 0
    fi
    if [ "$provider" = "Custom" ]; then
      omarchy-launch-floating-terminal-with-presentation "omarchy-dns Custom" &
    elif command -v omarchy-dns >/dev/null 2>&1; then
      omarchy-dns "$provider" >/dev/null 2>&1 && notify "DNS set to $provider" || fail "Failed to set DNS"
    fi
    ;;
  set-data-cap)
    cap_arg="$1"
    cap_file="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/link-data-cap"
    state_file="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/link-cap-notified"
    if [ "$cap_arg" = "off" ] || [ "$cap_arg" = "0" ] || [ -z "$cap_arg" ]; then
      [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ] && { printf 'DRY_RUN: clear data cap\n'; exit 0; }
      rm -f "$cap_file" "$state_file"
      notify "Daily data cap disabled"
    elif [[ "$cap_arg" =~ ^[0-9]+$ ]] && [ "$cap_arg" -gt 0 ]; then
      [ "${OMARCHY_LINK_DRY_RUN:-0}" = "1" ] && { printf 'DRY_RUN: set data cap %s\n' "$cap_arg"; exit 0; }
      mkdir -p "$(dirname "$cap_file")"
      printf '%s\n' "$cap_arg" >"$cap_file"
      rm -f "$state_file"
      notify "Daily data cap updated"
    else
      fail "Invalid data cap value"
      echo "Invalid data cap value: $cap_arg" >&2
      exit 1
    fi
    ;;
  fw-status)
    omarchy-launch-floating-terminal-with-presentation "sudo ufw status verbose" &
    ;;
  fw-enable)
    run_priv ufw enable && notify "Firewall enabled" || fail "Failed to enable firewall"
    ;;
  fw-disable)
    run_priv ufw disable && notify "Firewall disabled" || fail "Failed to disable firewall"
    ;;
  fw-open)
    port="$1"
    proto="${2:-}"
    from_src="${3:-}"
    mode="${4:-allow}"
    comment="${5:-}"

    if ! validate_port "$port"; then
      fail "Invalid port number"
      echo "Invalid port number: $port" >&2
      exit 1
    fi
    if [[ -n "$proto" && ! "$proto" =~ ^(tcp|udp)$ ]]; then
      fail "Invalid protocol"
      echo "Invalid protocol: $proto" >&2
      exit 1
    fi
    if [[ ! "$mode" =~ ^(allow|limit)$ ]]; then
      fail "Invalid firewall rule mode"
      echo "Invalid mode: $mode" >&2
      exit 1
    fi
    if [ "$from_src" = "any" ] || [ "$from_src" = "Anywhere" ]; then
      from_src=""
    fi
    if [ -n "$from_src" ] && ! validate_cidr "$from_src"; then
      fail "Invalid source IP/CIDR"
      echo "Invalid source: $from_src" >&2
      exit 1
    fi
    comment=$(printf '%s' "$comment" | tr -cd 'A-Za-z0-9 _.-' | head -c 48)

    rule="$port"
    [ -n "$proto" ] && rule="$port/$proto"
    if [ -z "$from_src" ] && [ -z "$comment" ]; then
      run_priv ufw "$mode" "$rule" && notify "Port $rule ($mode) opened" || { fail "Port $rule not opened"; exit 1; }
    else
      ufw_args=("$mode")
      [ -n "$from_src" ] && ufw_args+=(from "$from_src")
      ufw_args+=(to any port "$port")
      [ -n "$proto" ] && ufw_args+=(proto "$proto")
      [ -n "$comment" ] && ufw_args+=(comment "$comment")
      run_priv ufw "${ufw_args[@]}" && notify "Port $rule ($mode) opened" || { fail "Port $rule not opened"; exit 1; }
    fi
    ;;
  fw-close)
    port="$1"
    proto="${2:-}"
    from_src="${3:-}"
    action_kind="${4:-allow}"
    action_kind=$(printf '%s' "$action_kind" | tr '[:upper:]' '[:lower:]')

    if ! validate_port "$port"; then
      fail "Invalid port number"
      echo "Invalid port number: $port" >&2
      exit 1
    fi
    if [[ -n "$proto" && ! "$proto" =~ ^(tcp|udp)$ ]]; then
      fail "Invalid protocol"
      echo "Invalid protocol: $proto" >&2
      exit 1
    fi
    if [[ ! "$action_kind" =~ ^(allow|limit|deny|reject)$ ]]; then
      action_kind="allow"
    fi
    if [ "$from_src" = "any" ] || [ "$from_src" = "Anywhere" ] || [ "$from_src" = "0.0.0.0/0" ] || [ "$from_src" = "::/0" ]; then
      from_src=""
    fi
    if [ -n "$from_src" ] && ! validate_cidr "$from_src"; then
      fail "Invalid source IP/CIDR"
      echo "Invalid source: $from_src" >&2
      exit 1
    fi

    rule="$port"
    [ -n "$proto" ] && rule="$port/$proto"
    if [ -z "$from_src" ]; then
      run_priv ufw delete "$action_kind" "$rule" && notify "Port $rule closed" || { fail "Port $rule not closed"; exit 1; }
    else
      ufw_args=(delete "$action_kind" from "$from_src" to any port "$port")
      [ -n "$proto" ] && ufw_args+=(proto "$proto")
      run_priv ufw "${ufw_args[@]}" && notify "Port $rule closed" || { fail "Port $rule not closed"; exit 1; }
    fi
    ;;
  install-folio)
    "$(dirname "$0")/bin/install-folio-plugin" && notify "Taildrop Folio plugin installed" || fail "Failed to install Folio plugin"
    ;;
  uninstall-folio)
    "$(dirname "$0")/bin/uninstall-folio-plugin" && notify "Taildrop Folio plugin removed" || fail "Failed to remove Folio plugin"
    ;;
  *)
    echo "Unknown action: $verb" >&2
    exit 2
    ;;
esac
