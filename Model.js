var captivePortalUrl = "http://ping.omacom.io/nm-check.txt"

function sanitizeText(str) {
  if (str === null || str === undefined) return ""
  return String(str)
    .replace(/<[^>]*>/g, "")                      // Strip all HTML tags
    .replace(/[<>&"']/g, "")                      // Strip markup delimiters
    .replace(/[\u0000-\u001F\u007F-\u009F]/g, "") // Strip ASCII control characters
    .replace(/[\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/g, "") // Strip zero-width & bidi format characters
    .trim()
    .substring(0, 256)                            // Bound field length for layout safety
}

function sanitizeSsid(str) {
  if (str === null || str === undefined) return ""
  return String(str)
    .replace(/\x1B\[[0-9;]*[a-zA-Z]/g, "")        // Strip ANSI escape codes
    .replace(/[\u0000-\u001F\u007F-\u009F]/g, "") // Strip ASCII control characters
    .replace(/[\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/g, "") // Strip zero-width & bidi format characters
    .trim()
    .substring(0, 128)                            // Bound field length for layout safety
}

function isMullvadHost(name) {
  var value = String(name || "").toLowerCase()
  var suffix = ".mullvad.ts.net"
  return value.length > suffix.length && value.indexOf(suffix) === value.length - suffix.length
}

// Builds the single Wi-Fi list shown in the panel: saved profiles first
// (active one on top, then strongest signal), followed by unsaved scans
// strongest first. A saved profile absorbs the matching scan so its row keeps
// live signal/security data instead of appearing twice.
function mergeWifiList(scanned, saved) {
  var out = []
  var bySsid = {}

  for (var i = 0; i < scanned.length; i++) {
    var s = scanned[i]
    if (bySsid[s.ssid]) continue
    bySsid[s.ssid] = s
  }

  var savedNames = {}
  for (var j = 0; j < saved.length; j++) {
    var p = saved[j]
    var hit = bySsid[p.ssid]
    // Keep the active connection listed even if the scan was stale or failed,
    // so the row you are connected through never disappears.
    if (!hit && !p.active) continue
    savedNames[p.ssid] = true
    out.push({
      ssid: p.ssid,
      name: p.name,
      signal: hit ? hit.signal : -1,
      security: hit ? hit.security : "",
      known: true,
      inUse: p.active || (hit ? hit.inUse : false),
      active: p.active,
      saved: true,
      reachable: !!hit
    })
  }

  for (var k = 0; k < scanned.length; k++) {
    var n = scanned[k]
    if (savedNames[n.ssid]) continue
    out.push({
      ssid: n.ssid,
      name: n.ssid,
      signal: n.signal,
      security: n.security,
      known: false,
      inUse: n.inUse,
      active: n.inUse,
      saved: false,
      reachable: true
    })
  }

  out.sort(function(a, b) {
    if (a.active !== b.active) return a.active ? -1 : 1
    if (a.saved !== b.saved) return a.saved ? -1 : 1
    return (b.signal || 0) - (a.signal || 0)
  })

  return out.slice(0, 60)
}

function parseStatus(text, root) {
  var tailscaleUp = false
  var tailscalePeers = 0
  var selfHost = "localhost"
  var selfIp = ""
  var selfOS = "linux"
  var tsBackendState = "Unknown"
  var tsAuthUrl = ""
  var tsAccounts = []
  var peers = []
  var mullvadNodes = []
  var ssid = ""
  var netType = ""
  var netIp = ""
  var signal = -1
  var metered = false
  var gateway = ""
  var wifiRadio = true
  var netIface = ""
  var netFreq = ""
  var netBitrate = ""
  var routerPing = ""
  var internetPing = ""
  var signalDbm = ""
  var bandCurrent = ""
  var bandSelected = ""
  var bandAvailable = ""
  var dnsCurrent = ""
  var dnsRegion = "global"
  var dnsServers = ""
  var dataRx = ""
  var dataTx = ""
  var dataTodayRx = ""
  var dataTodayTx = ""
  var dataIface = ""
  var dataSource = ""
  var rawRxBytes = -1
  var rawTxBytes = -1
  var rawIface = ""
  var dataCapBytes = 0
  var fwActive = false
  var fwRules = 0
  var fwDefaultPolicy = ""
  var fwRuleList = []
  var seenRules = {}

  var exitNodeHost = ""
  var exitNodeIp = ""
  var exitNodeId = ""
  var wifiNetworks = []
  var savedProfiles = []
  var sawNetLine = false
  var sawExitNode = false
  var sawNetDiag = false
  var sawNetBand = false
  var sawNetDns = false
  var sawData = false
  var sawDataRaw = false
  var sawDataCap = false
  var sawFw = false
  var isLight = false

  var safeText = String(text || "").substring(0, 131072)
  var lines = safeText.split("\n").slice(0, 450)
  for (var i = 0; i < lines.length; i++) {
    var parts = lines[i].split("\t")
    if (parts[0] === "mode" && parts[1] === "light") {
      isLight = true
    } else if (parts[0] === "ts" && parts.length >= 4) {
      tailscaleUp = parts[1] === "1"
      tailscalePeers = Math.max(0, Math.min(parseInt(parts[2], 10) || 0, 9999))
      selfHost = sanitizeText(parts[3] || "localhost")
      if (parts.length >= 5) selfIp = sanitizeText(parts[4])
      if (parts.length >= 6) selfOS = sanitizeText(parts[5])
      if (parts.length >= 7) tsBackendState = sanitizeText(parts[6] || "Unknown")
      if (parts.length >= 8) {
        var rawUrl = String(parts[7] || "").trim()
        tsAuthUrl = /^https:\/\/[^\s]+$/.test(rawUrl) ? rawUrl.substring(0, 512) : ""
      }
    } else if (parts[0] === "tsacct" && parts.length >= 4) {
      var aId = sanitizeText(parts[1])
      var aLabel = sanitizeText(parts[2])
      var aSel = parts[3] === "1"
      if (aId !== "" && tsAccounts.length < 20) {
        tsAccounts.push({ id: aId, label: aLabel || aId, selected: aSel })
      }
    } else if (parts[0] === "exitnode" && parts.length >= 2) {
      sawExitNode = true
      exitNodeHost = sanitizeText(parts[1] || "")
      if (parts.length >= 3) exitNodeIp = sanitizeText(parts[2] || "")
      if (parts.length >= 4) exitNodeId = sanitizeText(parts[3] || "")
    } else if (parts[0] === "peer" && parts.length >= 4) {
      var pHName = sanitizeText(parts[1])
      var pPip = sanitizeText(parts[2])
      var pOs = (parts.length >= 4 && parts[3]) ? sanitizeText(parts[3].toLowerCase()) : "linux"
      var pOnline = (parts.length >= 5) ? (parts[4] === "1" || parts[4] === "true") : true
      var pDns = (parts.length >= 6) ? sanitizeText(parts[5]) : ""
      var pExitNode = (parts.length >= 7) ? (parts[6] === "1" || parts[6] === "true") : false
      var pExitNodeOption = (parts.length >= 8) ? (parts[7] === "1" || parts[7] === "true") : false
      if (!isMullvadHost(pDns) && !isMullvadHost(pHName) && peers.length < 100) {
        peers.push({
          host: pHName,
          ip: pPip,
          os: pOs,
          online: pOnline,
          dnsName: pDns,
          exitNode: pExitNode,
          exitNodeOption: pExitNodeOption,
          target: pDns !== "" ? pDns : (pPip !== "" ? pPip : pHName)
        })
      }
    } else if (parts[0] === "mullvad" && parts.length >= 5) {
      var mDns = sanitizeText(parts[1])
      var mCountry = sanitizeText(parts[2])
      var mCity = sanitizeText(parts[3])
      var mActive = parts[4] === "1"
      if (mDns !== "" && mullvadNodes.length < 120) {
        var mLabel = mCity && mCountry ? (mCity + ", " + mCountry) : (mCountry || mDns)
        mullvadNodes.push({
          dnsName: mDns,
          country: mCountry,
          city: mCity,
          active: mActive,
          label: mLabel
        })
      }
    } else if (parts[0] === "wifinet" && parts.length >= 3) {
      var wSsid = sanitizeSsid(parts[1])
      var wSig = parseInt(parts[2], 10)
      var wSec = (parts.length >= 4) ? sanitizeText(parts[3]) : ""
      var wKnown = (parts.length >= 5) ? (parts[4] === "1" || parts[4] === "true") : false
      var wInUse = (parts.length >= 6) ? (parts[5] === "1" || parts[5] === "true") : false
      if (wSsid !== "" && wifiNetworks.length < 50) {
        wifiNetworks.push({
          ssid: wSsid,
          signal: isNaN(wSig) ? 0 : Math.min(100, Math.max(0, wSig)),
          security: wSec,
          known: wKnown,
          inUse: wInUse
        })
      }
    } else if (parts[0] === "wifsaved" && parts.length >= 3) {
      var pName = sanitizeText(parts[1])
      var pSsid = sanitizeSsid(parts[2])
      var pActive = parts.length >= 4 ? parts[3] === "1" : false
      if (pName !== "" && savedProfiles.length < 50) {
        savedProfiles.push({ name: pName, ssid: pSsid !== "" ? pSsid : pName, active: pActive })
      }
    } else if (parts[0] === "net" && parts.length >= 6) {
      sawNetLine = true
      ssid = sanitizeSsid(parts[1])
      netType = sanitizeText(parts[2])
      netIp = sanitizeText(parts[3])
      var sigParsed = parseInt(parts[4], 10)
      signal = isNaN(sigParsed) ? -1 : Math.min(100, Math.max(0, sigParsed))
      metered = parts[5] === "1"
      if (parts.length >= 7) gateway = sanitizeText(parts[6])
      if (parts.length >= 8) wifiRadio = parts[7] === "1"
      if (parts.length >= 9) netIface = sanitizeText(parts[8])
      if (parts.length >= 10) netFreq = sanitizeText(parts[9])
    } else if (parts[0] === "netdiag" && parts.length >= 2) {
      sawNetDiag = true
      netBitrate = sanitizeText(parts[1] || "")
      if (parts.length >= 3) routerPing = sanitizeText(parts[2] || "")
      if (parts.length >= 4) internetPing = sanitizeText(parts[3] || "")
      if (parts.length >= 5) signalDbm = sanitizeText(parts[4] || "")
    } else if (parts[0] === "netband" && parts.length >= 2) {
      sawNetBand = true
      bandCurrent = sanitizeText(parts[1] || "")
      if (parts.length >= 3) bandSelected = sanitizeText(parts[2] || "")
      if (parts.length >= 4) bandAvailable = sanitizeText(parts[3] || "")
    } else if (parts[0] === "netdns" && parts.length >= 2) {
      sawNetDns = true
      dnsCurrent = sanitizeText(parts[1] || "")
      if (parts.length >= 3 && parts[2]) dnsRegion = sanitizeText(parts[2]).toLowerCase()
      if (parts.length >= 4) dnsServers = sanitizeText(parts[3] || "")
    } else if (parts[0] === "data" && parts.length >= 4) {
      sawData = true
      dataRx = sanitizeText(parts[1])
      dataTx = sanitizeText(parts[2])
      dataTodayRx = (parts.length >= 5) ? sanitizeText(parts[3]) : ""
      dataTodayTx = (parts.length >= 6) ? sanitizeText(parts[4]) : ""
      dataIface = (parts.length >= 6) ? sanitizeText(parts[5]) : ""
      dataSource = dataTodayRx !== "" ? "both" : "session"
    } else if (parts[0] === "dataraw" && parts.length >= 4) {
      sawDataRaw = true
      rawRxBytes = parseFloat(parts[1])
      rawTxBytes = parseFloat(parts[2])
      if (!isFinite(rawRxBytes) || rawRxBytes < 0) rawRxBytes = 0
      if (!isFinite(rawTxBytes) || rawTxBytes < 0) rawTxBytes = 0
      rawIface = sanitizeText(parts[3] || "")
    } else if (parts[0] === "datacap" && parts.length >= 2) {
      sawDataCap = true
      var capParsed = parseInt(parts[1], 10)
      dataCapBytes = (!isNaN(capParsed) && capParsed > 0) ? capParsed : 0
    } else if (parts[0] === "fw" && parts.length >= 3) {
      sawFw = true
      fwActive = parts[1] === "1"
      fwRules = Math.max(0, Math.min(parseInt(parts[2], 10) || 0, 9999))
      if (parts.length >= 4) fwDefaultPolicy = sanitizeText(parts[3] || "")
    } else if (parts[0] === "fwrule" && parts.length >= 4) {
      var action = sanitizeText(parts[1])
      var proto = sanitizeText(parts[2])
      var port = sanitizeText(parts[3])
      var src = (parts.length >= 5) ? sanitizeText(parts[4]) : ""
      var comment = (parts.length >= 6) ? sanitizeText(parts[5]) : ""
      var ruleKey = action + ":" + port + "/" + proto + ":" + src + ":" + comment
      if (!seenRules[ruleKey] && port && port !== "any" && fwRuleList.length < 50) {
        seenRules[ruleKey] = true
        fwRuleList.push({
          action: action.toUpperCase(),
          proto: proto.toUpperCase(),
          port: port,
          src: (src === "0.0.0.0/0" || src === "::/0" || src === "") ? "Anywhere" : src,
          rawSrc: src,
          comment: comment
        })
      }
    }
  }

  root.tailscaleUp = tailscaleUp
  if (!isLight) root.tailscalePeers = tailscalePeers
  root.selfHost = selfHost
  root.selfIp = selfIp
  root.selfOS = selfOS
  if ("tsBackendState" in root) root.tsBackendState = tsBackendState
  if ("tsAuthUrl" in root) root.tsAuthUrl = tsAuthUrl
  if (isLight) {
    return
  }
  root.tsAccounts = tsAccounts
  root.mullvadNodes = mullvadNodes
  if (sawExitNode) {
    root.exitNodeHost = exitNodeHost
    root.exitNodeIp = exitNodeIp
    root.exitNodeId = exitNodeId
    root.peers = peers
  }
  root.polledNetworks = mergeWifiList(wifiNetworks, savedProfiles)
  root.savedProfiles = savedProfiles
  if (sawNetLine) {
    root.polledSsid = ssid
    root.polledIp = netIp
    root.signalFallback = signal
    root.metered = metered
    root.gateway = gateway
    root.polledIface = netIface
    root.netFreq = netFreq
  }
  if (sawNetDiag) {
    root.netBitrate = netBitrate
    root.routerPing = routerPing
    root.internetPing = internetPing
    root.signalDbm = signalDbm
  } else {
    root.netBitrate = ""
    root.routerPing = ""
    root.internetPing = ""
    root.signalDbm = ""
  }
  if (sawNetBand) {
    root.bandCurrent = bandCurrent
    root.bandSelected = bandSelected
    root.bandAvailable = bandAvailable
  }
  if (sawNetDns) {
    root.dnsCurrent = dnsCurrent
    if ("dnsRegion" in root) root.dnsRegion = dnsRegion || "global"
    if ("dnsServers" in root) root.dnsServers = dnsServers
  }
  if (sawData) {
    root.dataRx = dataRx
    root.dataTx = dataTx
    root.dataTodayRx = dataTodayRx
    root.dataTodayTx = dataTodayTx
    root.dataIface = dataIface
    root.dataSource = dataSource
  }
  if (sawDataRaw && typeof root.updateThroughput === "function") {
    root.updateThroughput(rawRxBytes, rawTxBytes, rawIface)
  }
  if (sawDataCap && "dataCapBytes" in root) {
    root.dataCapBytes = dataCapBytes
  }
  if (sawFw) {
    root.fwActive = fwActive
    root.fwRules = fwRules
    if ("fwDefaultPolicy" in root) root.fwDefaultPolicy = fwDefaultPolicy
    root.fwRuleList = fwRuleList
  }
  root.statusFresh = true
  root.statusAt = Date.now()
}

function throughputState(previous, rxBytes, txBytes, iface, nowSec) {
  var prev = previous || {}
  var dev = String(iface || "")
  var rx = Number(rxBytes || 0)
  var tx = Number(txBytes || 0)
  var t = Number(nowSec || 0)
  var prevTime = Number(prev.prevSampleTime || 0)

  if (!isFinite(rx) || rx < 0) rx = 0
  if (!isFinite(tx) || tx < 0) tx = 0

  if (dev === "" || dev !== (prev.prevIface || "") || prevTime <= 0 || t <= prevTime) {
    return {
      prevIface: dev,
      prevRxBytes: rx,
      prevTxBytes: tx,
      prevSampleTime: t,
      downloadRate: 0,
      uploadRate: 0
    }
  }

  var dt = t - prevTime
  var dl = Math.max(0, (rx - Number(prev.prevRxBytes || 0)) / dt)
  var ul = Math.max(0, (tx - Number(prev.prevTxBytes || 0)) / dt)
  return {
    prevIface: dev,
    prevRxBytes: rx,
    prevTxBytes: tx,
    prevSampleTime: t,
    downloadRate: dl,
    uploadRate: ul
  }
}

function formatRate(bytesPerSec) {
  var b = Number(bytesPerSec || 0)
  if (!isFinite(b) || b <= 0) return "0 B/s"
  if (b < 1024) return Math.round(b) + " B/s"
  if (b < 1048576) return (b / 1024).toFixed(1) + " KB/s"
  if (b < 1073741824) return (b / 1048576).toFixed(1) + " MB/s"
  return (b / 1073741824).toFixed(2) + " GB/s"
}

function formatCapBytes(bytes) {
  var b = Number(bytes || 0)
  if (!isFinite(b) || b <= 0) return "Off"
  var gb = b / 1073741824
  if (gb >= 1) return (gb % 1 === 0 ? gb.toFixed(0) : gb.toFixed(1)) + " GB"
  var mb = b / 1048576
  return (mb % 1 === 0 ? mb.toFixed(0) : mb.toFixed(1)) + " MB"
}

function connectivityState(kind, connectivity, states, checksEnabled, limitedSettled) {
  if (!kind || kind === "" || kind === "disconnected") return "none"
  if (!checksEnabled) return "unknown"
  if (states && connectivity === states.Portal) return "portal"
  if (states && connectivity === states.Limited) return limitedSettled ? "limited" : "unknown"
  if (states && connectivity === states.Full) return "full"
  if (states && connectivity === states.None) return "none"
  return "unknown"
}

function connectionIcon(signal, netType, tailscaleUp, connectivity) {
  var restricted = connectivity === "portal" || connectivity === "limited"
  if (netType === "ethernet") return restricted ? "󰈂" : "󰈀"
  if (netType === "wifi") {
    if (restricted) return "󰤩"
    if (signal < 0) return "󰤮"
    if (signal >= 75) return "󰤨"
    if (signal >= 50) return "󰤥"
    if (signal >= 25) return "󰤢"
    return "󰤟"
  }
  if (tailscaleUp) return "󰖂"
  return "󰤮"
}

function typeLabel(type) {
  if (type === "wifi") return "Wi-Fi"
  if (type === "ethernet") return "Ethernet"
  return type === "" ? "Offline" : type
}

function osIcon(os) {
  var s = String(os || "").toLowerCase()
  if (s.indexOf("android") !== -1) return "󰀲"
  if (s.indexOf("linux") !== -1 || s.indexOf("arch") !== -1) return "󰌽"
  if (s.indexOf("darwin") !== -1 || s.indexOf("macos") !== -1 || s.indexOf("ios") !== -1 || s.indexOf("apple") !== -1) return "󰀵"
  if (s.indexOf("windows") !== -1) return "󰖳"
  return "󰾰"
}

function isDesktopOs(os) {
  var s = String(os || "").toLowerCase()
  return s.indexOf("linux") !== -1
    || s.indexOf("arch") !== -1
    || s.indexOf("darwin") !== -1
    || s.indexOf("macos") !== -1
    || s.indexOf("windows") !== -1
}

function signalIcon(signal, type) {
  if (type === "ethernet") return "󰈀"
  if (signal < 0) return "󰤮"
  if (signal >= 75) return "󰤨"
  if (signal >= 50) return "󰤥"
  if (signal >= 25) return "󰤢"
  return "󰤟"
}

function barIcon(signal, netType, tailscaleUp, connectivity) {
  return connectionIcon(signal, netType, tailscaleUp, connectivity)
}

function formatBand(freq, iface) {
  var parts = []
  if (iface) parts.push(iface)
  var n = parseInt(freq, 10)
  if (!isNaN(n) && n > 0) {
    if (n >= 5000) parts.push("5 GHz")
    else if (n >= 2400) parts.push("2.4 GHz")
    else parts.push(n + " MHz")
  }
  return parts.length > 0 ? parts.join(" · ") : "Connected"
}

function isSecured(security) {
  var s = String(security || "").trim().toLowerCase()
  return s !== "" && s !== "--" && s !== "none"
}

function isEnterprise(security) {
  var s = String(security || "").trim().toLowerCase()
  return s.indexOf("802.1x") !== -1 || s.indexOf("8021x") !== -1 || s.indexOf("eap") !== -1
}

function isWifiAuthError(message) {
  var s = String(message || "").toLowerCase()
  if (s === "") return false
  return s.indexOf("secrets were required") !== -1
    || s.indexOf("no secrets") !== -1
    || s.indexOf("psk") !== -1
    || s.indexOf("pre-shared key") !== -1
    || s.indexOf("handshake") !== -1
    || s.indexOf("4-way") !== -1
    || s.indexOf("wrong password") !== -1
    || s.indexOf("invalid password") !== -1
    || s.indexOf("authentication") !== -1
}

function wifiSecurityIcon(security) {
  return isSecured(security) ? "󰌾" : ""
}

function filterPeers(peers, query) {
  var list = Array.isArray(peers) ? peers : []
  var q = String(query || "").trim().toLowerCase()
  if (q === "") return list
  var out = []
  for (var i = 0; i < list.length; i++) {
    var p = list[i]
    if (!p) continue
    var hay = (String(p.host || "") + " " + String(p.ip || "") + " " + String(p.dnsName || "") + " " + String(p.os || "")).toLowerCase()
    if (hay.indexOf(q) !== -1) out.push(p)
  }
  return out
}

function filterMullvad(nodes, query) {
  var list = Array.isArray(nodes) ? nodes : []
  var q = String(query || "").trim().toLowerCase()
  if (q === "") return list
  var out = []
  for (var i = 0; i < list.length; i++) {
    var n = list[i]
    if (!n) continue
    var hay = (String(n.country || "") + " " + String(n.city || "") + " " + String(n.dnsName || "")).toLowerCase()
    if (hay.indexOf(q) !== -1) out.push(n)
  }
  return out
}

function isValidSourceCidr(src) {
  var s = String(src || "").trim()
  if (s === "" || s === "any" || s === "Anywhere") return true
  if (s.charAt(0) === "-") return false
  return /^[0-9a-fA-F.:/]+$/.test(s) && s.length <= 64
}

if (typeof module !== "undefined") {
  module.exports = {
    captivePortalUrl: captivePortalUrl,
    sanitizeText: sanitizeText,
    sanitizeSsid: sanitizeSsid,
    isMullvadHost: isMullvadHost,
    parseStatus: parseStatus,
    mergeWifiList: mergeWifiList,
    throughputState: throughputState,
    formatRate: formatRate,
    formatCapBytes: formatCapBytes,
    connectivityState: connectivityState,
    connectionIcon: connectionIcon,
    typeLabel: typeLabel,
    osIcon: osIcon,
    isDesktopOs: isDesktopOs,
    signalIcon: signalIcon,
    barIcon: barIcon,
    formatBand: formatBand,
    isSecured: isSecured,
    isEnterprise: isEnterprise,
    isWifiAuthError: isWifiAuthError,
    wifiSecurityIcon: wifiSecurityIcon,
    filterPeers: filterPeers,
    filterMullvad: filterMullvad,
    isValidSourceCidr: isValidSourceCidr
  }
}
