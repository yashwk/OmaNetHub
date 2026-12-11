#!/bin/bash
export PATH="/usr/bin:/bin"
export LC_ALL=C

# Emits tab-separated status blocks for the Network Hub panel:
#   ts\t<up 0/1>\t<peersOnline>\t<selfHost>\t<selfIp>\t<selfOS>\t<backendState>\t<authUrl>
#   tsacct\t<id>\t<label>\t<selected 0/1>
#   exitnode\t<host>\t<ip>\t<id>
#   peer\t<host>\t<ip>\t<os>\t<online 0/1>\t<dnsName>\t<exitNode 0/1>\t<exitNodeOption 0/1>
#   mullvad\t<dnsName>\t<country>\t<city>\t<active 0/1>
#   net\t<ssid>\t<type>\t<ip>\t<signal%>\t<metered 0/1>\t<gateway>\t<wifiRadio 0/1>\t<iface>\t<freq>
#   wifinet\t<ssid>\t<signal%>\t<security>\t<known 0/1>\t<inUse 0/1>
#   wifsaved\t<profileName>\t<ssid>\t<active 0/1>
#   netdiag\t<bitrate>\t<routerPingMs>\t<internetPingMs>\t<signalDbm>
#   netband\t<current>\t<selected>\t<available>
#   netdns\t<current>\t<region>\t<servers>
#   data\t<sessionRx>\t<sessionTx>\t<todayRx>\t<todayTx>\t<iface>
#   dataraw\t<rxBytes>\t<txBytes>\t<iface>
#   datacap\t<capBytes>
#   fw\t<active 0/1>\t<ruleCount>\t<defaultPolicy>
#   fwrule\t<action>\t<proto>\t<port>\t<src>\t<comment>
#
# Pass --light for closed-panel background refreshes: emits Tailscale state
# (for the bar icon fallback) and checks the optional vnstat daily data cap.

mode="full"
if [ "${1:-}" = "--light" ]; then
  mode="light"
fi

human() {
  awk -v b="$1" 'BEGIN {
    if (b < 1024) printf "%dB", b
    else if (b < 1048576) printf "%.1fKB", b / 1024
    else if (b < 1073741824) printf "%.1fMB", b / 1048576
    else printf "%.2fGB", b / 1073741824
  }'
}

decode_hex() {
  local hex="$1"
  if [[ -n "$hex" && "$hex" =~ ^[0-9a-fA-F]+$ ]]; then
    local escaped
    escaped=$(printf '%s' "$hex" | sed 's/../\\x&/g')
    printf '%b' "$escaped"
  else
    printf '%s' "$hex"
  fi
}

strip_delims() {
  printf '%s' "$1" | tr -d '\r\n\t'
}

cap_file="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/link-data-cap"
cap_bytes=0
if [ -f "$cap_file" ]; then
  raw_cap=$(head -c 32 "$cap_file" 2>/dev/null)
  case "$raw_cap" in
    ''|*[!0-9]*) cap_bytes=0 ;;
    *) cap_bytes="$raw_cap" ;;
  esac
fi

if [ "$mode" = "light" ]; then
  printf 'mode\tlight\n'
  if command -v tailscale >/dev/null 2>&1; then
    json=$(timeout 3 tailscale status --peers=false --json 2>/dev/null | head -c 65536)
    ts_out=$(printf '%s' "$json" | jq -r '
      (.Self // {}) as $self |
      (.BackendState // "Unknown" | gsub("[\r\n\t]"; "")) as $bstate |
      (if ($bstate == "Running" and ($self.Online // false)) then "1" else "0" end) as $up |
      ($self.HostName // "localhost" | gsub("[\r\n\t]"; "")) as $shost |
      ($self.TailscaleIPs[0] // "" | gsub("[\r\n\t]"; "")) as $sip |
      ($self.OS // "linux" | gsub("[\r\n\t]"; "")) as $sos |
      (.AuthURL // "" | gsub("[\r\n\t]"; "")) as $aurl |
      "ts\t\($up)\t0\t\($shost)\t\($sip)\t\($sos)\t\($bstate)\t\($aurl)"
    ' 2>/dev/null)
    if [ -n "$ts_out" ]; then
      printf '%s\n' "$ts_out"
    else
      printf 'ts\t0\t0\tlocalhost\t\tlinux\tStopped\t\n'
    fi
  else
    printf 'ts\t0\t0\tlocalhost\t\tlinux\tUnavailable\t\n'
  fi

  if [ "$cap_bytes" -gt 0 ] && command -v vnstat >/dev/null 2>&1; then
    data_iface=$(timeout 2 ip route show default 2>/dev/null | awk '{print $5; exit}')
    vn_cmd=(vnstat -d 1 --json)
    [ -n "$data_iface" ] && vn_cmd+=(-i "$data_iface")
    vn_json=$("${vn_cmd[@]}" 2>/dev/null | head -c 1048576)
    today_rx=$(printf '%s' "$vn_json" | jq -r '(.interfaces[0].traffic.day[-1] // empty) | .rx // empty' 2>/dev/null)
    today_tx=$(printf '%s' "$vn_json" | jq -r '(.interfaces[0].traffic.day[-1] // empty) | .tx // empty' 2>/dev/null)
    if [[ "$today_rx" =~ ^[0-9]+$ && "$today_tx" =~ ^[0-9]+$ ]]; then
      state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
      day_total=$((today_rx + today_tx))
      if [ "$day_total" -ge "$cap_bytes" ] && [ ! -f "$state_dir/link-cap-notified" ]; then
        mkdir -p "$state_dir"
        touch "$state_dir/link-cap-notified"
        omarchy notification send -u critical -g 󰌗 "Data cap reached" "$(human "$day_total") used today"
      elif [ "$day_total" -lt "$cap_bytes" ] && [ -f "$state_dir/link-cap-notified" ]; then
        rm -f "$state_dir/link-cap-notified"
      fi
    fi
  fi
  exit 0
fi

# Full mode: run independent probes concurrently so ping/nmcli/tailscale/ufw overlap.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

(
  if command -v tailscale >/dev/null 2>&1; then
    json=$(timeout 3 tailscale status --json 2>/dev/null | head -c 262144)
    ts_out=$(printf '%s' "$json" | jq -r '
      (.Self // {}) as $self |
      (.BackendState // "Unknown" | gsub("[\r\n\t]"; "")) as $bstate |
      (if ($bstate == "Running" and ($self.Online // false)) then "1" else "0" end) as $up |
      ($self.HostName // "localhost" | gsub("[\r\n\t]"; "")) as $shost |
      ($self.TailscaleIPs[0] // "" | gsub("[\r\n\t]"; "")) as $sip |
      ($self.OS // "linux" | gsub("[\r\n\t]"; "")) as $sos |
      (.AuthURL // "" | gsub("[\r\n\t]"; "")) as $aurl |
      ([.Peer // {} | to_entries[] | .value | select(((.DNSName // "") | test("\\.mullvad\\.ts\\.net\\.?$"; "i") | not) and .Online == true)] | length) as $online_count |
      "ts\t\($up)\t\($online_count)\t\($shost)\t\($sip)\t\($sos)\t\($bstate)\t\($aurl)",

      (.ExitNodeStatus // null) as $ens |
      (if $ens != null and (($ens.ID // "") != "" or ($ens.TailscaleIPs // []) != []) then
        ([.Peer // {} | to_entries[] | .value | select((.ID != null and .ID == $ens.ID) or .ExitNode == true) | .HostName][0] // ((($ens.TailscaleIPs[0] // "Exit Node") | split("/")[0])))
      else "" end | gsub("[\r\n\t]"; "")) as $ehost |
      (if $ens != null and ($ens.TailscaleIPs // []) != [] then ($ens.TailscaleIPs[0] | split("/")[0]) else "" end | gsub("[\r\n\t]"; "")) as $eip |
      ($ens.ID // "" | gsub("[\r\n\t]"; "")) as $eid |
      "exitnode\t\($ehost)\t\($eip)\t\($eid)",

      ([.Peer // {} | to_entries[] | .value | select(((.DNSName // "") | test("\\.mullvad\\.ts\\.net\\.?$"; "i") | not) and ((.HostName // "") | test("\\.mullvad\\.ts\\.net\\.?$"; "i") | not))]
       | sort_by((((.ExitNode // false) or ($ens != null and $ens.ID != null and $ens.ID != "" and .ID == $ens.ID)) | not), (.Online // false | not))
       | .[0:100] | .[] |
        "peer\t\(.HostName // "" | gsub("[\r\n\t]"; ""))\t\(.TailscaleIPs[0] // "" | gsub("[\r\n\t]"; ""))\t\(.OS // "linux" | gsub("[\r\n\t]"; ""))\t\(if .Online then "1" else "0" end)\t\((.DNSName // "") | sub("\\.$"; "") | gsub("[\r\n\t]"; ""))\t\(if (.ExitNode == true or ($ens != null and $ens.ID != null and $ens.ID != "" and .ID == $ens.ID)) then "1" else "0" end)\t\(if .ExitNodeOption then "1" else "0" end)")
    ' 2>/dev/null)
    if [ -n "$ts_out" ]; then
      printf '%s\n' "$ts_out" >"$tmp/ts"
    else
      printf 'ts\t0\t0\tlocalhost\t\tlinux\tStopped\t\nexitnode\t\t\t\n' >"$tmp/ts"
    fi

    # Accounts (profiles)
    accts_json=$(timeout 2 tailscale switch --list --json 2>/dev/null | head -c 32768)
    if [ -n "$accts_json" ]; then
      printf '%s' "$accts_json" | jq -r '
        if type == "array" then .[] else empty end |
        (.id // .ID // "" | tostring | gsub("[\r\n\t]"; "")) as $id |
        (.nickname // .Nickname // .name // .Name // "" | tostring) as $nick |
        (.tailnet // .Tailnet // "" | tostring) as $tnet |
        (.account // .Account // .loginName // .LoginName // .user // .User // "" | tostring) as $acct |
        (if ($nick != "" and $nick != $acct) then $nick elif $tnet != "" then $tnet elif $acct != "" then $acct else $id end | gsub("[\r\n\t]"; "")) as $label |
        (if (.selected == true or .Selected == true) then "1" else "0" end) as $sel |
        select($id != "") |
        "tsacct\t\($id)\t\($label)\t\($sel)"
      ' 2>/dev/null >"$tmp/tsacct"
    fi

    # Mullvad exit nodes (if configured on tailnet)
    timeout 2 tailscale exit-node list 2>/dev/null | awk '
      /^[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+[[:space:]]/ || /^[[:space:]]*[0-9a-fA-F:]+[[:space:]]/ {
        ip = $1
        host = $2
        if (tolower(host) ~ /\.mullvad\.ts\.net$/) {
          country = ($3 != "" && $3 != "-") ? $3 : ""
          city = ($4 != "" && $4 != "-") ? $4 : ""
          status = $NF
          active = (status != "" && status != "-" && index(tolower(status), "selected") > 0) ? 1 : 0
          printf "mullvad\t%s\t%s\t%s\t%s\n", host, country, city, active
        }
      }
    ' | head -n 120 >"$tmp/mullvad"
  else
    printf 'ts\t0\t0\tlocalhost\t\tlinux\tUnavailable\t\nexitnode\t\t\t\n' >"$tmp/ts"
  fi
) &

(
  if command -v omarchy-network-status >/dev/null 2>&1; then
    if [ "${OMARCHY_LINK_NO_PING:-0}" = "1" ]; then
      # Skip ping probes when disabled in settings; read local route/link stats directly.
      route_json=$(timeout 2 ip -j route get 1.1.1.1 2>/dev/null)
      iface=$(printf '%s' "$route_json" | jq -r '.[0].dev // ""' 2>/dev/null)
      gw=$(printf '%s' "$route_json" | jq -r '.[0].gateway // ""' 2>/dev/null)
      src=$(printf '%s' "$route_json" | jq -r '.[0].prefsrc // ""' 2>/dev/null)
      if [ -n "$iface" ]; then
        {
          printf 'iface\t%s\n' "$iface"
          printf 'ip\t%s\n' "$src"
          printf 'gateway\t%s\n' "$gw"
          [ -r "/sys/class/net/$iface/statistics/rx_bytes" ] && printf 'rx_bytes\t%s\n' "$(cat "/sys/class/net/$iface/statistics/rx_bytes")"
          [ -r "/sys/class/net/$iface/statistics/tx_bytes" ] && printf 'tx_bytes\t%s\n' "$(cat "/sys/class/net/$iface/statistics/tx_bytes")"
          if [ -d "/sys/class/net/$iface/wireless" ]; then
            printf 'type\twifi\n'
            if command -v iw >/dev/null 2>&1; then
              link=$(timeout 2 iw dev "$iface" link 2>/dev/null)
              [ -n "$link" ] && {
                printf 'ssid\t%s\n' "$(printf '%s\n' "$link" | awk '/SSID:/ { sub(/.*SSID: /, ""); print; exit }')"
                printf 'signal_dbm\t%s\n' "$(printf '%s\n' "$link" | awk '/signal:/ { print $2; exit }')"
                printf 'freq\t%s\n' "$(printf '%s\n' "$link" | awk '/freq:/ { print $2; exit }')"
                printf 'bitrate\t%s %s\n' "$(printf '%s\n' "$link" | awk '/tx bitrate:/ { print $3; exit }')" "$(printf '%s\n' "$link" | awk '/tx bitrate:/ { print $4; exit }')"
              }
            fi
          else
            printf 'type\tethernet\n'
          fi
        } >"$tmp/net_verbose"
      fi
    else
      timeout 3 omarchy-network-status --verbose 2>/dev/null | head -c 4096 >"$tmp/net_verbose"
    fi
  fi
) &

(
  if command -v omarchy-network-band >/dev/null 2>&1; then
    band_out=$(timeout 2 omarchy-network-band 2>/dev/null | head -c 2048)
    cur_band=$(printf '%s\n' "$band_out" | awk '$1=="band"{print $2}')
    sel_band=$(printf '%s\n' "$band_out" | awk '$1=="selected"{print $2}')
    avail_band=$(printf '%s\n' "$band_out" | awk '$1=="available"{print $2}')
    printf 'netband\t%s\t%s\t%s\n' "$(strip_delims "$cur_band")" "$(strip_delims "$sel_band")" "$(strip_delims "$avail_band")" >"$tmp/band"
  fi
) &

(
  cur_dns=""
  region="global"
  servers=""
  if command -v omarchy-dns >/dev/null 2>&1; then
    cur_dns=$(timeout 2 omarchy-dns 2>/dev/null | head -n 1 | head -c 128 | xargs)
  fi
  if command -v omarchy-region >/dev/null 2>&1; then
    region=$(timeout 2 omarchy-region 2>/dev/null | head -n 1 | head -c 32 | xargs)
    [ -z "$region" ] && region="global"
  fi
  if command -v resolvectl >/dev/null 2>&1; then
    servers=$(timeout 2 resolvectl dns 2>/dev/null | awk '{for(i=4;i<=NF;i++) if ($i !~ /^%/) printf "%s ", $i}' | xargs | head -c 128)
  fi
  if [ -z "$servers" ] && [ -r /etc/resolv.conf ]; then
    servers=$(awk '$1=="nameserver"{printf "%s ", $2}' /etc/resolv.conf 2>/dev/null | xargs | head -c 128)
  fi
  printf 'netdns\t%s\t%s\t%s\n' "$(strip_delims "$cur_dns")" "$(strip_delims "$region")" "$(strip_delims "$servers")" >"$tmp/dns"
) &

(
  fw_state=$(timeout 3 systemctl is-active ufw 2>/dev/null)
  [ "$fw_state" = "active" ] && a=1 || a=0
  rules=$(grep -c "^-A ufw-user-input" /etc/ufw/user.rules 2>/dev/null || echo 0)
  def_policy=""
  if [ -r /etc/default/ufw ]; then
    def_policy=$(awk -F= '/^DEFAULT_INPUT_POLICY=/{gsub(/["'\''[:space:]]/,"",$2); print tolower($2); exit}' /etc/default/ufw 2>/dev/null)
  fi
  printf 'fw\t%s\t%s\t%s\n' "$a" "${rules:-0}" "$(strip_delims "$def_policy")" >"$tmp/fw"

  if [ -r /etc/ufw/user.rules ]; then
    awk '/^### tuple ###/ {
      action = $4;
      proto = $5;
      port = $6;
      src = $7;
      comment = "";
      for (i=8; i<=NF; i++) {
        if ($i ~ /^comment=/) {
          comment = substr($i, 9);
        }
      }
      print action "\t" proto "\t" port "\t" src "\t" comment
    }' /etc/ufw/user.rules 2>/dev/null | head -n 50 | while IFS=$'\t' read -r action proto port src raw_comment; do
      comment=$(decode_hex "$raw_comment")
      clean_comment=$(strip_delims "$comment")
      printf 'fwrule\t%s\t%s\t%s\t%s\t%s\n' "$(strip_delims "$action")" "$(strip_delims "$proto")" "$(strip_delims "$port")" "$(strip_delims "$src")" "$clean_comment"
    done >>"$tmp/fw"
  fi
) &

(
  saved_profiles=$(timeout 4 nmcli -t -f UUID,TYPE,NAME,ACTIVE connection show 2>/dev/null | awk -F: '
    $2 ~ /^(802-11-wireless|wifi)$/ {
      active = $NF
      name = $3
      for (i = 4; i < NF; i++) name = name ":" $i
      gsub(/\\:/, ":", name)
      print $1 "\t" name "\t" active
    }
  ')
  if [ -n "$saved_profiles" ]; then
    while IFS=$'\t' read -r p_uuid p_name p_active; do
      [ -z "$p_uuid" ] && continue
      p_ssid=$(timeout 2 nmcli -g 802-11-wireless.ssid connection show uuid "$p_uuid" 2>/dev/null | head -n 1)
      p_ssid=${p_ssid//\\:/:}
      [ -z "$p_ssid" ] && p_ssid="$p_name"
      p_active_flag=0
      [ "$p_active" = "yes" ] && p_active_flag=1
      clean_name=$(strip_delims "$p_name")
      clean_ssid=$(strip_delims "$p_ssid")
      printf 'wifsaved\t%s\t%s\t%s\n' "$clean_name" "$clean_ssid" "$p_active_flag" >>"$tmp/wifsaved"
      [ -n "$clean_ssid" ] && printf '%s\n' "$clean_ssid" >>"$tmp/saved_keys"
      [ -n "$clean_name" ] && [ "$clean_name" != "$clean_ssid" ] && printf '%s\n' "$clean_name" >>"$tmp/saved_keys"
    done <<< "$saved_profiles"
  fi
) &

(
  [ "$(timeout 2 nmcli radio wifi 2>/dev/null)" = "enabled" ] && echo 1 >"$tmp/wifi_radio" || echo 0 >"$tmp/wifi_radio"
  timeout 3 nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list --rescan no 2>/dev/null >"$tmp/wifi_scan"
) &

wait

[ -f "$tmp/ts" ] && cat "$tmp/ts"
[ -f "$tmp/tsacct" ] && cat "$tmp/tsacct"
[ -f "$tmp/mullvad" ] && cat "$tmp/mullvad"

net_verbose=""
[ -f "$tmp/net_verbose" ] && net_verbose=$(cat "$tmp/net_verbose")

active=""
type=""
ip=""
gateway=""
ssid=""
freq=""
signal=""
metered=0
bitrate=""
router_ping=""
internet_ping=""
signal_dbm=""
session_rx=""
session_tx=""

if [ -n "$net_verbose" ]; then
  while IFS=$'\t' read -r k v; do
    case "$k" in
      iface) active="$v" ;;
      type) type="$v" ;;
      ip) ip="$v" ;;
      gateway) gateway="$v" ;;
      ssid) ssid="$v" ;;
      freq) freq="$v" ;;
      bitrate) bitrate="$v" ;;
      router_ping_ms) router_ping="$v" ;;
      internet_ping_ms) internet_ping="$v" ;;
      signal_dbm) signal_dbm="$v" ;;
      rx_bytes) session_rx="$v" ;;
      tx_bytes) session_tx="$v" ;;
    esac
  done <<< "$net_verbose"
fi

if [ -z "$active" ] || [ ! -d "/sys/class/net/$active" ] || { [ "$type" != "wifi" ] && [ "$type" != "ethernet" ]; }; then
  dev_status=$(timeout 2 nmcli -t -f DEVICE,TYPE,STATE dev status 2>/dev/null)
  active=$(printf '%s\n' "$dev_status" | awk -F: '$3 ~ /^connected/ && $2 == "wifi" {print $1; exit}')
  if [ -n "$active" ]; then
    type="wifi"
  else
    active=$(printf '%s\n' "$dev_status" | awk -F: '$3 ~ /^connected/ && $2 == "ethernet" {print $1; exit}')
    [ -n "$active" ] && type="ethernet" || type=""
  fi
  ip=""
  ssid=""
  freq=""
fi

if [ -n "$active" ]; then
  if [ -z "$ip" ] || [ "$type" = "wifi" ]; then
    dev_info=$(timeout 2 nmcli -t -f GENERAL.CONNECTION,GENERAL.METERED,IP4.ADDRESS device show "$active" 2>/dev/null)
    [ -z "$ssid" ] && ssid=$(printf '%s\n' "$dev_info" | awk -F: '$1=="GENERAL.CONNECTION"{sub(/^[^:]*:/,""); print; exit}' | head -c 128)
    [ -z "$ip" ] && ip=$(printf '%s\n' "$dev_info" | awk -F: '$1=="IP4.ADDRESS"{print $2; exit}' | cut -d/ -f1 | head -c 64)
    printf '%s\n' "$dev_info" | grep -q "^GENERAL.METERED:yes" && metered=1
  fi
  if [ "$type" = "wifi" ]; then
    ap=$(timeout 2 nmcli -t -f IN-USE,SIGNAL,FREQ dev wifi list ifname "$active" --rescan no 2>/dev/null | grep '^\*' | head -n 1)
    signal=$(printf '%s' "$ap" | awk -F: '{print $2}' | head -c 16)
    [ -z "$freq" ] && freq=$(printf '%s' "$ap" | awk -F: '{print $3}' | head -c 32)
  fi
fi

[ -z "$gateway" ] && gateway=$(timeout 2 ip route show default 2>/dev/null | awk '{print $3; exit}' | head -c 64)
wifi_radio=$(cat "$tmp/wifi_radio" 2>/dev/null || echo 0)

printf 'net\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$(strip_delims "$ssid")" "$(strip_delims "$type")" "$(strip_delims "$ip")" \
  "$(strip_delims "$signal")" "$metered" "$(strip_delims "$gateway")" \
  "$wifi_radio" "$(strip_delims "$active")" "$(strip_delims "$freq")"

[ -f "$tmp/wifsaved" ] && cat "$tmp/wifsaved"

if [ "$wifi_radio" -eq 1 ] && [ -s "$tmp/wifi_scan" ]; then
  saved_keys=""
  [ -f "$tmp/saved_keys" ] && saved_keys=$(cat "$tmp/saved_keys")
  awk -F: -v saved="$saved_keys" -v cur_ssid="$ssid" '
  BEGIN {
    split(saved, s_arr, "\n")
    for (i in s_arr) {
      if (s_arr[i] != "") known_map[s_arr[i]] = 1
    }
  }
  {
    in_use = ($1 ~ /\*/) ? 1 : 0
    if (NF < 4) next
    sec = $NF
    sig = $(NF-1) + 0
    ssid = $2
    for (i = 3; i <= NF - 2; i++) {
      ssid = ssid ":" $i
    }
    gsub(/\\:/, ":", ssid)
    gsub(/[\r\n\t]/, "", ssid)
    gsub(/[\r\n\t]/, "", sec)
    if (ssid == "" || ssid == "--") next
    if (!(ssid in max_sig) || sig > max_sig[ssid]) {
      max_sig[ssid] = sig
      sec_map[ssid] = sec
    }
    if (in_use == 1 || (cur_ssid != "" && ssid == cur_ssid)) {
      in_use_map[ssid] = 1
    }
  }
  END {
    for (s in max_sig) {
      k = (s in known_map) ? 1 : 0
      u = (s in in_use_map) ? in_use_map[s] : 0
      print s "\t" max_sig[s] "\t" sec_map[s] "\t" k "\t" u
    }
  }' "$tmp/wifi_scan" | sort -t$'\t' -k5,5nr -k4,4nr -k2,2nr | head -n 40 | awk -F'\t' '{
    gsub(/[\r\n\t]/, "", $1)
    gsub(/[\r\n\t]/, "", $3)
    printf "wifinet\t%s\t%s\t%s\t%s\t%s\n", $1, $2, $3, $4, $5
  }'
fi

if [ -n "$net_verbose" ]; then
  printf 'netdiag\t%s\t%s\t%s\t%s\n' \
    "$(strip_delims "$bitrate")" "$(strip_delims "$router_ping")" \
    "$(strip_delims "$internet_ping")" "$(strip_delims "$signal_dbm")"
fi

[ -f "$tmp/band" ] && cat "$tmp/band"
[ -f "$tmp/dns" ] && cat "$tmp/dns"

data_iface="$active"
if [ -z "$data_iface" ]; then
  data_iface=$(timeout 2 ip route show default 2>/dev/null | awk '{print $5; exit}')
fi

if [ -z "$session_rx" ] && [ -n "$data_iface" ]; then
  session_rx=$(cat "/sys/class/net/$data_iface/statistics/rx_bytes" 2>/dev/null)
  session_tx=$(cat "/sys/class/net/$data_iface/statistics/tx_bytes" 2>/dev/null)
fi
case "$session_rx" in ''|*[!0-9]*) session_rx=0 ;; esac
case "$session_tx" in ''|*[!0-9]*) session_tx=0 ;; esac

today_rx=""
today_tx=""
if command -v vnstat >/dev/null 2>&1; then
  viface="$data_iface"
  vn_cmd=(vnstat -d 1 --json)
  [ -n "$viface" ] && vn_cmd+=(-i "$viface")
  vn_json=$("${vn_cmd[@]}" 2>/dev/null | head -c 1048576)
  today_rx=$(printf '%s' "$vn_json" | jq -r '(.interfaces[0].traffic.day[-1] // empty) | .rx // empty' 2>/dev/null)
  today_tx=$(printf '%s' "$vn_json" | jq -r '(.interfaces[0].traffic.day[-1] // empty) | .tx // empty' 2>/dev/null)
  case "$today_rx" in *[!0-9]*) today_rx="" ;; esac
  case "$today_tx" in *[!0-9]*) today_tx="" ;; esac
fi

printf 'data\t%s\t%s\t%s\t%s\t%s\n' \
  "$(human "$session_rx")" "$(human "$session_tx")" \
  "$([ -n "$today_rx" ] && human "$today_rx" || echo '')" \
  "$([ -n "$today_tx" ] && human "$today_tx" || echo '')" \
  "$(strip_delims "$data_iface")"
printf 'dataraw\t%s\t%s\t%s\n' "$session_rx" "$session_tx" "$(strip_delims "$data_iface")"
printf 'datacap\t%s\n' "$cap_bytes"

if [[ "$today_rx" =~ ^[0-9]+$ && "$today_tx" =~ ^[0-9]+$ ]] && [ "$cap_bytes" -gt 0 ]; then
  state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
  day_total=$((today_rx + today_tx))
  if [ "$day_total" -ge "$cap_bytes" ] && [ ! -f "$state_dir/link-cap-notified" ]; then
    mkdir -p "$state_dir"
    touch "$state_dir/link-cap-notified"
    omarchy notification send -u critical -g 󰌗 "Data cap reached" "$(human "$day_total") used today"
  elif [ "$day_total" -lt "$cap_bytes" ] && [ -f "$state_dir/link-cap-notified" ]; then
    rm -f "$state_dir/link-cap-notified"
  fi
fi

[ -f "$tmp/fw" ] && cat "$tmp/fw"
