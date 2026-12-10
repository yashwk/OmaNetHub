import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "yashwanth.link"
  ipcTarget: "yashwanth.link"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property color foreground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color dimColor: Qt.darker(foreground, 1.4)
  readonly property string scriptDir: Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "").replace(/\/+$/, "")

  // Active view tab: "network" | "tailnet" | "firewall"
  property string currentTab: "network"

  function cycleTab(delta) {
    var tabs = ["network", "tailnet", "firewall"]
    var idx = tabs.indexOf(currentTab)
    if (idx < 0) idx = 0
    currentTab = tabs[(idx + delta + tabs.length) % tabs.length]
  }

  // ---------- native network state (Quickshell.Networking) ----------
  // Connection state comes from NetworkManager over D-Bus, not from parsing
  // nmcli output. This is signal-driven, so there is no poll that can miss, no
  // partial read that looks like a disconnect, and no flicker. status.sh is
  // still used for details Networking does not expose (frequency, bitrate,
  // latency, tailscale, firewall).
  readonly property bool nmAvailable: Networking.backend === NetworkBackendType.NetworkManager
  readonly property var netDevices: Networking.devices ? Networking.devices.values : []

  function findNetDevice(type) {
    var devices = netDevices || []
    var fallback = null
    for (var i = 0; i < devices.length; i++) {
      var d = devices[i]
      if (!d || d.type !== type) continue
      if (d.connected) return d
      if (!fallback) fallback = d
    }
    return fallback
  }

  readonly property var wifiDev: findNetDevice(DeviceType.Wifi)
  readonly property var wiredDev: findNetDevice(DeviceType.Wired)
  readonly property var wifiNetworkObjects: wifiDev && wifiDev.networks ? wifiDev.networks.values : []

  // NetworkManager only fills the device's network list while scanning is
  // enabled, and the flag lives on the shared device (one instance per
  // monitor), so track which device this widget turned it on for and always
  // turn it back off when the panel finishes hiding (scannerEnabled is a
  // synchronous ~80-100ms D-Bus write, so never run it on frame 1 or during
  // the close animation).
  property var scannerDev: null
  function setScanner(enabled) {
    var target = root.opened ? root.wifiDev : null
    if (scannerDev && scannerDev !== target) scannerDev.scannerEnabled = false
    scannerDev = target
    if (scannerDev && scannerDev.scannerEnabled !== enabled) {
      scannerDev.scannerEnabled = enabled
    }
  }

  function otherPanelOpen() {
    if (!bar || typeof bar.moduleWidgets !== "function") return false
    var peers = bar.moduleWidgets(moduleName)
    for (var i = 0; i < peers.length; i++) {
      if (peers[i] && peers[i] !== root && peers[i].opened === true) return true
    }
    return false
  }

  function releaseScanner() {
    if (!scannerDev) return
    if (otherPanelOpen()) scannerDev = null
    else setScanner(false)
  }

  function findConnectedWifi() {
    var nets = wifiNetworkObjects || []
    for (var i = 0; i < nets.length; i++) {
      if (nets[i] && nets[i].connected) return nets[i]
    }
    return null
  }
  readonly property var connectedWifi: findConnectedWifi()

  // Which link is actually carrying traffic. Wired wins when both are up,
  // matching the default route. VPN and bridge devices are excluded.
  readonly property string liveKind: {
    if (wiredDev && wiredDev.connected) return "ethernet"
    if (connectedWifi) return "wifi"
    if (wifiDev && wifiDev.connected) return "wifi"
    return ""
  }
  readonly property var liveDevice: liveKind === "ethernet" ? wiredDev : (liveKind === "wifi" ? wifiDev : null)
  readonly property bool wifiRadio: nmAvailable ? Networking.wifiEnabled : true

  // Signal strength 0-100 from the live network object; -1 when unknown.
  readonly property int signal: {
    if (liveKind !== "wifi") return -1
    if (connectedWifi && connectedWifi.signalStrength >= 0) {
      return Math.round(connectedWifi.signalStrength * 100)
    }
    return signalFallback
  }
  property int signalFallback: -1

  // ---------- live status ----------
  property bool tailscaleUp: false
  property int tailscalePeers: 0
  property string selfHost: "localhost"
  property string selfIp: ""
  property string selfOS: "linux"
  property var peers: []
  readonly property int onlinePeerCount: {
    var n = 0
    for (var i = 0; i < peers.length; i++) {
      if (peers[i] && peers[i].online) n++
    }
    return n
  }
  readonly property string ssid: connectedWifi ? (connectedWifi.name || "") : polledSsid
  property string polledSsid: ""
  readonly property string netType: liveKind === "wifi" ? "wifi" : (liveKind === "ethernet" ? "ethernet" : "")
  readonly property string netIp: polledIp
  property string polledIp: ""
  property bool metered: false
  property string gateway: ""
  readonly property string netIface: liveDevice ? liveDevice.name : polledIface
  property string polledIface: ""
  property string netFreq: ""
  property string netBitrate: ""
  property string routerPing: ""
  property string internetPing: ""
  property string signalDbm: ""
  property string bandCurrent: ""
  property string bandSelected: ""
  property string bandAvailable: ""
  property string dnsCurrent: ""
  property string dataRx: ""
  property string dataTx: ""
  property string dataTodayRx: ""
  property string dataTodayTx: ""
  property string dataIface: ""
  property string dataSource: ""
  property bool fwActive: false
  property int fwRules: 0
  property var fwRuleList: []
  property bool statusFresh: false
  property double statusAt: 0

  property string exitNodeHost: ""
  property string exitNodeIp: ""
  property string exitNodeId: ""

  property var wifiNetworks: []
  property var polledNetworks: []
  property string _wifiNetworksSig: ""

  function computeWifiNetworks() {
    if (!nmAvailable) return polledNetworks
    var out = []
    var bySsid = {}
    var nets = wifiNetworkObjects || []
    for (var i = 0; i < nets.length; i++) {
      var n = nets[i]
      if (!n || !n.name) continue
      if (bySsid[n.name]) continue
      bySsid[n.name] = true
      out.push({
        ssid: n.name,
        name: n.name,
        signal: n.signalStrength >= 0 ? Math.round(n.signalStrength * 100) : -1,
        security: securityForSsid(n.name),
        known: !!n.known,
        saved: !!n.known,
        inUse: !!n.connected,
        active: !!n.connected,
        reachable: true
      })
    }
    if (out.length === 0) return polledNetworks
    out.sort(function(a, b) {
      if (a.active !== b.active) return a.active ? -1 : 1
      if (a.saved !== b.saved) return a.saved ? -1 : 1
      return (b.signal || 0) - (a.signal || 0)
    })
    return out
  }

  function syncWifiNetworks() {
    var next = computeWifiNetworks()
    var sig = JSON.stringify(next)
    if (sig === _wifiNetworksSig) return
    _wifiNetworksSig = sig
    wifiNetworks = next
  }

  onWifiNetworkObjectsChanged: if (root.opened) wifiSyncTimer.restart()
  onPolledNetworksChanged: {
    if (root.opened) wifiSyncTimer.restart()
    else if (wifiNetworks.length === 0) syncWifiNetworks()
  }

  function securityForSsid(ssid) {
    for (var i = 0; i < polledNetworks.length; i++) {
      if (polledNetworks[i].ssid === ssid) return polledNetworks[i].security || ""
    }
    return ""
  }
  property var savedProfiles: []

  // Wi-Fi inline password and action state
  property string wifiPasswordSsid: ""
  property string wifiPasswordText: ""
  property string wifiActionSsid: ""
  property string wifiActionKind: ""
  property string wifiErrorSsid: ""
  property string wifiErrorMsg: ""
  property bool wifiErrorNeedsPassword: false
  property string wifiForgetSsid: ""
  property string _actionStderrText: ""
  property string _actionStdoutText: ""

  readonly property bool haveTailscale: tailscaleUp || tailscalePeers > 0 || selfIp !== ""
  readonly property bool haveFirewall: fwActive || fwRules > 0
  readonly property string barText: Model.barIcon(signal, netType, tailscaleUp)

  // ---------- input fields ----------
  property string fwNewPort: ""
  property string fwNewProto: "tcp"

  function refresh(forceFull) {
    if (statusProc.running) return
    var full = !!forceFull || root.opened
    statusProc.command = full ? [root.scriptDir + "/status.sh"] : [root.scriptDir + "/status.sh", "--light"]
    statusProc.running = true
  }

  function refreshIfStale() {
    if (root.statusAt && Date.now() - root.statusAt < 2000) return
    refresh(true)
  }

  function runAction(args) {
    if (actionProc.running) return
    root._actionStderrText = ""
    root._actionStdoutText = ""
    actionProc.command = [root.scriptDir + "/action.sh"].concat(args)
    actionProc.running = true
  }

  function connectWifi(ssid, password, security) {
    if (!ssid || root.wifiActionSsid !== "" || actionProc.running) return
    root.wifiActionSsid = ssid
    root.wifiActionKind = "connect"
    root.wifiErrorSsid = ""
    root.wifiErrorMsg = ""
    root.wifiErrorNeedsPassword = false
    actionProc.stdinSecret = (password !== undefined && password !== null && password !== "") ? password : ""
    if (actionProc.stdinSecret !== "") {
      root.runAction(["wifi-connect", ssid, "--stdin", security || ""])
    } else {
      root.runAction(["wifi-connect", ssid])
    }
  }

  function openWifiPassword(ssid) {
    root.wifiPasswordSsid = ssid
    root.wifiPasswordText = ""
  }

  function requestForgetWifi(ssid) {
    if (!ssid || root.wifiActionSsid !== "" || actionProc.running) return
    root.cancelWifiPassword()
    root.wifiForgetSsid = ssid
  }

  function cancelForgetWifi() {
    root.wifiForgetSsid = ""
    Qt.callLater(function() {
      if (root.opened && panel.loadedContent && panel.loadedContent.keyCatcher) {
        panel.loadedContent.keyCatcher.forceActiveFocus()
      }
    })
  }

  function confirmForgetWifi() {
    var ssid = root.wifiForgetSsid
    root.wifiForgetSsid = ""
    if (!ssid) return
    root.wifiActionSsid = ssid
    root.wifiActionKind = "forget"
    root.wifiErrorSsid = ""
    root.wifiErrorMsg = ""
    root.runAction(["wifi-forget", ssid])
  }

  function cancelWifiPassword() {
    actionProc.stdinSecret = ""
    root.wifiPasswordSsid = ""
    root.wifiPasswordText = ""
    if (root.wifiErrorNeedsPassword) {
      root.wifiErrorSsid = ""
      root.wifiErrorMsg = ""
    }
    root.wifiErrorNeedsPassword = false
    Qt.callLater(function() {
      if (root.opened && panel.loadedContent && panel.loadedContent.keyCatcher) {
        panel.loadedContent.keyCatcher.forceActiveFocus()
      }
    })
  }

  function rescanWifi() {
    if (actionProc.running || root.wifiActionSsid !== "") return
    root.runAction(["wifi-rescan"])
    root.refresh(true)
  }

  function copyToClipboard(value, label) {
    if (!value) return
    Quickshell.execDetached(["bash", "-c", "printf %s " + Util.shellQuote(value) + " | wl-copy"])
    omarchyNotify(strings.t("common.copied").arg(label))
  }

  function extractDropPaths(drop) {
    var paths = []
    if (!drop || !drop.hasUrls) return paths
    for (var i = 0; i < drop.urls.length; i++) {
      var raw = String(drop.urls[i])
      if (raw.indexOf("file://") !== 0) continue
      var decoded = decodeURIComponent(raw.substring(7))
      if (decoded !== "") paths.push(decoded)
    }
    return paths
  }

  function sendPeerFile(peer, files) {
    if (!peer) return
    var target = peer.target || peer.host || peer.ip
    if (!target) return
    var cmd = [root.scriptDir + "/bin/taildrop-direct-send", target]
    if (files && files.length > 0) cmd = cmd.concat(files)
    Quickshell.execDetached(cmd)
    root.close()
  }

  function handleDropPaths(paths) {
    if (!paths || paths.length === 0) return false
    var onlinePeers = []
    for (var i = 0; i < root.peers.length; i++) {
      if (root.peers[i] && root.peers[i].online) onlinePeers.push(root.peers[i])
    }
    if (onlinePeers.length === 1) {
      root.sendPeerFile(onlinePeers[0], paths)
      return true
    }
    if (onlinePeers.length > 1) {
      panel.activeDropPaths = paths
      return true
    }
    Quickshell.execDetached([root.scriptDir + "/bin/taildrop-menu-send"].concat(paths))
    return true
  }

  function summonSpeedTest() {
    root.close()
    if (root.bar && root.bar.shell) {
      root.bar.shell.summon("omarchy.speedtest")
    } else {
      Quickshell.execDetached(["omarchy-shell", "shell", "summon", "omarchy.speedtest"])
    }
  }

  function summonWifiQr() {
    root.close()
    if (root.bar && root.bar.shell) {
      root.bar.shell.summon("omarchy.wifiqr")
    } else {
      Quickshell.execDetached(["omarchy-shell", "shell", "summon", "omarchy.wifiqr"])
    }
  }

  function omarchyNotify(message) {
    Quickshell.execDetached([root.scriptDir + "/action.sh", "notify", message])
  }

  function netTypeLabel(type) {
    if (type === "wifi") return strings.t("network.type.wifi")
    if (type === "ethernet") return strings.t("network.type.ethernet")
    return type === "" ? strings.t("network.type.offline") : type
  }

  function formatBandLabel(freq, iface) {
    var parts = []
    if (iface) parts.push(iface)
    var n = parseInt(freq, 10)
    if (!isNaN(n) && n > 0) {
      if (n >= 5000) parts.push("5 GHz")
      else if (n >= 2400) parts.push("2.4 GHz")
      else parts.push(n + " MHz")
    }
    return parts.length > 0 ? parts.join(" · ") : strings.t("common.connected")
  }

  Process {
    id: statusProc
    command: [root.scriptDir + "/status.sh", "--light"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: Model.parseStatus(text, root)
    }
  }

  Process {
    id: actionProc
    command: []
    property string stdinSecret: ""
    stdinEnabled: true
    onStarted: {
      if (stdinSecret !== "") {
        write(stdinSecret + "\n")
        stdinSecret = ""
      }
    }
    stdout: StdioCollector { id: actionStdout; waitForEnd: true; onStreamFinished: root._actionStdoutText = text }
    stderr: StdioCollector { id: actionStderr; waitForEnd: true; onStreamFinished: root._actionStderrText = text }
    onExited: function(exitCode) {
      if (root.wifiActionKind === "connect") {
        if (exitCode !== 0) {
          var err = (actionStderr.text || root._actionStderrText || actionStdout.text || root._actionStdoutText || "").trim()
          err = err.replace(/^Error:\s*/i, "").split("\n")[0]
          root.wifiErrorSsid = root.wifiActionSsid
          root.wifiErrorMsg = err || "Connection failed"
          if (Model.isWifiAuthError(root.wifiErrorMsg) && root.wifiActionSsid !== "") {
            root.openWifiPassword(root.wifiActionSsid)
            root.wifiErrorSsid = root.wifiActionSsid
            root.wifiErrorMsg = err || "Wrong password"
            root.wifiErrorNeedsPassword = true
          }
        } else {
          root.wifiErrorSsid = ""
          root.wifiErrorMsg = ""
          root.wifiErrorNeedsPassword = false
          root.wifiPasswordSsid = ""
          root.wifiPasswordText = ""
        }
        root.wifiActionSsid = ""
        root.wifiActionKind = ""
      } else if (root.wifiActionKind === "forget") {
        if (exitCode !== 0) {
          var ferr = (actionStderr.text || root._actionStderrText || actionStdout.text || root._actionStdoutText || "").trim()
          ferr = ferr.replace(/^Error:\s*/i, "").split("\n")[0]
          root.wifiErrorSsid = root.wifiActionSsid
          root.wifiErrorMsg = ferr || "Failed to forget network"
        } else {
          root.wifiErrorSsid = ""
          root.wifiErrorMsg = ""
          root.wifiErrorNeedsPassword = false
          if (root.wifiPasswordSsid === root.wifiActionSsid) root.cancelWifiPassword()
        }
        root.wifiActionSsid = ""
        root.wifiActionKind = ""
      }
      root.refresh(true)
    }
  }

  Component.onCompleted: {
    refresh(true)
  }

  Component.onDestruction: {
    if (scannerDev && !otherPanelOpen()) scannerDev.scannerEnabled = false
    actionProc.stdinSecret = ""
    if (statusProc.running) statusProc.running = false
    if (actionProc.running) actionProc.running = false
  }

  Timer {
    id: scanRestart
    interval: 120
    repeat: false
    onTriggered: {
      if (root.opened && root.wifiDev) root.setScanner(true)
    }
  }

  Timer {
    id: wifiSyncTimer
    interval: 120
    repeat: false
    onTriggered: if (root.opened) root.syncWifiNetworks()
  }

  Timer {
    id: statusWatchdog
    interval: 12000
    repeat: false
    running: statusProc.running
    onTriggered: {
      if (statusProc.running) statusProc.running = false
    }
  }

  Timer {
    id: actionWatchdog
    interval: 60000
    repeat: false
    running: actionProc.running
    onTriggered: {
      actionProc.stdinSecret = ""
      if (actionProc.running) actionProc.running = false
      if (root.wifiActionSsid !== "") {
        root.wifiErrorSsid = root.wifiActionSsid
        root.wifiErrorMsg = "Action timed out"
        root.wifiActionSsid = ""
        root.wifiActionKind = ""
      }
    }
  }

  onOpenedChanged: {
    if (opened) {
      syncWifiNetworks()
      Qt.callLater(refreshIfStale)
      scanRestart.restart()
    } else {
      scanRestart.stop()
      wifiSyncTimer.stop()
      if (!panel.visible) releaseScanner()
      root.wifiForgetSsid = ""
      panel.activeDropPaths = []
      cancelWifiPassword()
    }
  }

  // Full refresh every 5s while the panel is open; lightweight background check
  // every 30s while closed (Tailscale bar-icon state + optional daily data cap).
  Timer {
    interval: root.opened ? 5000 : 30000
    running: true
    repeat: true
    onTriggered: root.refresh(false)
  }

  // ---------- bar button ----------
  Item {
    anchors.fill: parent

    BarIconButton {
      id: button
      anchors.fill: parent
      bar: root.bar
      text: root.barText
      tooltipText: strings.t("panel.title")
      onPressed: function(_button) { root.toggle() }
    }

    Rectangle {
      anchors.fill: parent
      color: Commons.Color.accent
      opacity: 0.25
      radius: Style.cornerRadius
      visible: mainDropArea.containsDrag
    }

    DropArea {
      id: mainDropArea
      anchors.fill: parent
      keys: ["text/uri-list"]
      onEntered: function(drag) {
        if (drag.hasUrls) {
          drag.accept(Qt.CopyAction)
          root.currentTab = "tailnet"
          if (!root.opened) root.open()
        }
      }
      onDropped: function(drop) {
        var paths = root.extractDropPaths(drop)
        if (paths.length > 0 && root.handleDropPaths(paths)) {
          drop.accept(Qt.CopyAction)
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    property var activeDropPaths: []
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    onVisibleChanged: if (!visible && !root.opened) root.releaseScanner()
    focusTarget: panel.loadedContent ? panel.loadedContent.keyCatcher : null
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: Math.min(Style.space(760), panel.fittedContentHeight(panel.loadedContentHeight, Style.space(760)))

    content: Item {
      id: panelContent
      property alias keyCatcher: keyCatcher
      implicitHeight: panelColumn.implicitHeight

      PanelKeyCatcher {
        id: keyCatcher
        anchors.fill: parent
        blocked: root.wifiPasswordSsid !== "" || root.wifiForgetSsid !== "" || sharedCopyPopup.opened
        onCloseRequested: {
          if (panel.activeDropPaths.length > 0) panel.activeDropPaths = []
          else root.close()
        }
        onTabRequested: function(direction) { root.switchPanel(direction) }
        onMoveRequested: function(dx, _dy) {
          if (dx !== 0) root.cycleTab(dx > 0 ? 1 : -1)
        }
        onTextKey: function(t) {
          if (t === "1") root.currentTab = "network"
          else if (t === "2") root.currentTab = "tailnet"
          else if (t === "3") root.currentTab = "firewall"
          else if (t === "r" || t === "R") root.refresh(true)
        }
      }

      // Forget confirmation overlay (lazy-loaded only when forgetting a profile)
      Loader {
        id: forgetOverlayLoader
        anchors.fill: parent
        z: 20
        active: root.wifiForgetSsid !== ""
        visible: active

        sourceComponent: Item {
          anchors.fill: parent
          focus: true
          Component.onCompleted: Qt.callLater(forceActiveFocus)

          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            forgetConfirm.handleKey(event)
            event.accepted = true
          }

          ConfirmDialog {
            id: forgetConfirm
            anchors.fill: parent
            opened: root.wifiForgetSsid !== ""
            message: strings.t("network.forgetConfirm").arg(root.wifiForgetSsid)
            confirmText: strings.t("common.forget")
            background: Commons.Color.popups.background
            foreground: root.foreground
            fontFamily: root.fontFamily
            onCanceled: root.cancelForgetWifi()
            onConfirmed: root.confirmForgetWifi()
          }
        }
      }

      // Background DropArea behind ScrollView so peer cards receive drops first
      // when hovering directly over a peer row, while empty-space drops still work.
      DropArea {
        id: bigDropArea
        anchors.fill: parent
        keys: ["text/uri-list"]
        onEntered: function(drag) {
          if (drag.hasUrls) drag.accept(Qt.CopyAction)
        }
        onDropped: function(drop) {
          var paths = root.extractDropPaths(drop)
          if (paths.length > 0 && root.handleDropPaths(paths)) {
            drop.accept(Qt.CopyAction)
          }
        }
      }

      Flickable {
        id: scrollArea
        anchors.fill: parent
        z: 1
        clip: true
        contentWidth: width
        contentHeight: panelColumn.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: scrollArea.contentHeight > scrollArea.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

        Column {
          id: panelColumn
          width: scrollArea.width - (scrollArea.contentHeight > scrollArea.height ? Style.space(10) : 0)
          spacing: Style.space(12)

          // ---------- Modern Header ----------
          PanelHero {
            width: parent.width
            title: strings.t("panel.title")
            meta: {
              var items = []
              if (root.tailscaleUp) {
                items.push(strings.tn("panel.meta.tailnet", root.tailscalePeers).arg(Commons.I18n.formatNumber(root.tailscalePeers)))
              }
              if (root.ssid !== "") items.push(root.ssid)
              if (root.fwActive) {
                items.push(strings.t("panel.meta.ufwActive").arg(Commons.I18n.formatNumber(root.fwRules)))
              }
              return items.length > 0 ? items.join(" · ") : strings.t("panel.offline")
            }
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                text: Model.signalIcon(root.signal, root.netType)
                textFormat: Text.PlainText
                color: root.signal >= 0 || root.tailscaleUp ? Commons.Color.accent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
          }

          // ---------- Flat Segmented Tab Bar ----------
          Row {
            width: parent.width
            spacing: Style.space(4)

            FlatTabButton {
              width: (parent.width - Style.space(8)) / 3
              label: strings.t("tab.network")
              icon: Model.signalIcon(root.signal, root.netType)
              badge: root.signal >= 0 ? Commons.I18n.formatNumber(root.signal) + "%" : ""
              selected: root.currentTab === "network"
              onClicked: root.currentTab = "network"
            }

            FlatTabButton {
              width: (parent.width - Style.space(8)) / 3
              label: strings.t("tab.tailnet")
              useTailscaleIcon: true
              badge: root.tailscaleUp ? Commons.I18n.formatNumber(root.tailscalePeers) : ""
              selected: root.currentTab === "tailnet"
              onClicked: root.currentTab = "tailnet"
            }

            FlatTabButton {
              width: (parent.width - Style.space(8)) / 3
              label: strings.t("tab.firewall")
              icon: "󰒃"
              badge: root.fwActive ? Commons.I18n.formatNumber(root.fwRules) : strings.t("tab.firewall.off")
              selected: root.currentTab === "firewall"
              onClicked: root.currentTab = "firewall"
            }
          }

          PanelSeparator {}

          // ==========================================
          // TAB 1: NETWORK & TOOLS
          // ==========================================
          Column {
            visible: root.currentTab === "network"
            width: parent.width
            spacing: Style.space(10)

            BorderSurface {
              width: parent.width
              implicitHeight: unifiedNetCol.implicitHeight + Style.space(20)
              color: Style.normalFillFor(root.foreground, Commons.Color.accent)
              radius: Style.cornerRadius
              borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)

              Column {
                id: unifiedNetCol
                anchors.fill: parent
                anchors.margins: Style.space(10)
                spacing: Style.space(10)

                // Header Row
                Item {
                  width: parent.width
                  implicitHeight: Math.max(netHeaderLeft.implicitHeight, netHeaderRight.implicitHeight)

                  Row {
                    id: netHeaderLeft
                    anchors.left: parent.left
                    anchors.right: netHeaderRight.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(8)

                    Text {
                      text: Model.signalIcon(root.signal, root.netType)
                      textFormat: Text.PlainText
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.title
                      color: Commons.Color.accent
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Column {
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(1)

                      Text {
                        text: root.ssid !== "" ? root.ssid : root.netTypeLabel(root.netType)
                        textFormat: Text.PlainText
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.body
                        font.bold: true
                        color: root.foreground
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, netHeaderLeft.width - Style.space(32))
                      }
                      Text {
                        text: root.netType === "wifi"
                          ? root.formatBandLabel(root.netFreq, root.netIface) + (root.netBitrate !== "" ? " · " + root.netBitrate : "")
                          : (root.netType === "ethernet"
                            ? (root.netIface !== "" ? root.netIface : strings.t("network.type.ethernet"))
                            : (root.netIface !== "" ? root.netIface : (!root.wifiRadio ? strings.t("network.wifiDisabled") : strings.t("network.notConnected"))))
                        textFormat: Text.PlainText
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        color: root.dimColor
                      }
                    }
                  }

                  Row {
                    id: netHeaderRight
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(6)

                    PanelActionButton {
                      iconText: "󰑐"
                      tooltipText: strings.t("network.tooltip.restart")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      anchors.verticalCenter: parent.verticalCenter
                      onClicked: root.runAction(["wifi-restart"])
                    }

                    PanelActionButton {
                      visible: root.netType === "wifi" && root.ssid !== ""
                      iconText: "󰅙"
                      tooltipText: strings.t("network.tooltip.disconnect")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      anchors.verticalCenter: parent.verticalCenter
                      onClicked: root.runAction(["wifi-disconnect"])
                    }

                    PanelActionButton {
                      visible: root.netType === "wifi" && root.ssid !== ""
                      iconText: "󰐲"
                      tooltipText: strings.t("network.tooltip.qr")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      anchors.verticalCenter: parent.verticalCenter
                      onClicked: root.summonWifiQr()
                    }

                    PanelActionButton {
                      iconText: "󰓅"
                      tooltipText: strings.t("network.tooltip.speedtest")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      anchors.verticalCenter: parent.verticalCenter
                      onClicked: root.summonSpeedTest()
                    }

                    ToggleSwitch {
                      checked: root.wifiRadio
                      anchors.verticalCenter: parent.verticalCenter
                      onToggled: root.runAction(["wifi-toggle"])
                    }
                  }
                }

                PanelSeparator { width: parent.width }

                // Diagnostics & Info Rows (connected)
                Column {
                  visible: root.ssid !== "" || root.netType === "ethernet"
                  width: parent.width
                  spacing: Style.space(6)

                  Row {
                    width: parent.width
                    spacing: Style.space(12)

                    InfoRow {
                      width: (parent.width - Style.space(12)) / 2
                      label: strings.t("network.label.localIp")
                      value: root.netIp !== "" ? root.netIp : "—"
                      copyable: root.netIp !== ""
                      onCopied: root.copyToClipboard(root.netIp, strings.t("network.label.localIp"))
                    }
                    InfoRow {
                      width: (parent.width - Style.space(12)) / 2
                      label: strings.t("network.label.gateway")
                      value: root.gateway !== "" ? root.gateway : "—"
                      copyable: root.gateway !== ""
                      onCopied: root.copyToClipboard(root.gateway, strings.t("network.label.gateway"))
                    }
                  }

                  Row {
                    width: parent.width
                    spacing: Style.space(12)

                    InfoRow {
                      width: (parent.width - Style.space(12)) / 2
                      label: strings.t("network.label.signal")
                      value: (root.signal >= 0 ? Commons.I18n.formatNumber(root.signal) + "%" : "—")
                        + (root.signalDbm !== "" ? " · " + root.signalDbm + " dBm" : "")
                    }
                    InfoRow {
                      width: (parent.width - Style.space(12)) / 2
                      label: strings.t("network.label.latency")
                      value: (root.routerPing !== "" || root.internetPing !== "")
                        ? ((root.routerPing !== "" ? "󰑩 " + root.routerPing + " ms" : "")
                          + (root.routerPing !== "" && root.internetPing !== "" ? "   " : "")
                          + (root.internetPing !== "" ? "󰖟 " + root.internetPing + " ms" : ""))
                        : "—"
                    }
                  }
                }

                // Unified Wi-Fi list: saved profiles first, then nearby networks
                Column {
                  visible: root.wifiRadio
                  width: parent.width
                  spacing: Style.space(8)

                  Item {
                    width: parent.width
                    implicitHeight: Math.max(availWifiTitle.implicitHeight, wifiScanBtn.implicitHeight)

                    Text {
                      id: availWifiTitle
                      text: strings.t("network.wifiListTitle").arg(Commons.I18n.formatNumber(root.wifiNetworks.length))
                      textFormat: Text.PlainText
                      color: Commons.Color.accent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    PanelActionButton {
                      id: wifiScanBtn
                      iconText: "󰑐"
                      tooltipText: strings.t("network.tooltip.rescan")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      enabled: !actionProc.running && root.wifiActionSsid === ""
                      opacity: (!actionProc.running && root.wifiActionSsid === "") ? 1.0 : 0.5
                      onClicked: root.rescanWifi()
                    }
                  }

                  Text {
                    visible: root.wifiNetworks.length === 0
                    text: strings.t("network.scanning")
                    textFormat: Text.PlainText
                    color: root.dimColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    width: parent.width
                    wrapMode: Text.WordWrap
                  }

                  ListView {
                    id: wifiListView
                    width: parent.width
                    readonly property real maxListHeight: Style.space(208)
                    height: Math.min(contentHeight, maxListHeight)
                    implicitHeight: height
                    visible: root.wifiNetworks.length > 0
                    clip: true
                    reuseItems: true
                    spacing: Style.space(6)
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height
                    ScrollBar.vertical: ScrollBar { policy: wifiListView.contentHeight > wifiListView.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
                    model: root.wifiNetworks

                    delegate: BorderSurface {
                      id: netCard
                      required property var modelData
                      required property int index
                      width: wifiListView.width
                      implicitHeight: netCardCol.implicitHeight + Style.space(16)
                      height: implicitHeight
                      color: Style.normalFillFor(root.foreground, Commons.Color.accent)
                      radius: Style.cornerRadius
                      borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)

                      Column {
                        id: netCardCol
                        anchors.fill: parent
                        anchors.margins: Style.space(8)
                        spacing: Style.space(8)

                        Item {
                          width: parent.width
                          implicitHeight: Math.max(netRowLeft.implicitHeight, netRowRight.implicitHeight)

                          Row {
                            id: netRowLeft
                            anchors.left: parent.left
                            anchors.right: netRowRight.left
                            anchors.rightMargin: Style.space(8)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Style.space(8)

                            Text {
                              text: Model.signalIcon(netCard.modelData.signal, "wifi")
                              textFormat: Text.PlainText
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.title
                              color: Commons.Color.accent
                              anchors.verticalCenter: parent.verticalCenter
                            }

                            Column {
                              anchors.verticalCenter: parent.verticalCenter
                              spacing: Style.space(2)

                              Row {
                                spacing: Style.space(6)
                                Text {
                                  text: netCard.modelData.ssid
                                  textFormat: Text.PlainText
                                  font.family: root.fontFamily
                                  font.pixelSize: Style.font.bodySmall
                                  font.bold: true
                                  color: root.foreground
                                  anchors.verticalCenter: parent.verticalCenter
                                  elide: Text.ElideRight
                                  width: Math.min(implicitWidth, Style.space(220))
                                }
                              }

                              Row {
                                spacing: Style.space(6)

                                BorderSurface {
                                  visible: !!netCard.modelData.saved
                                  implicitHeight: Style.space(16)
                                  implicitWidth: savedTxt.implicitWidth + Style.space(8)
                                  radius: Style.cornerRadius
                                  color: Style.selectedFillFor(root.foreground, Commons.Color.accent)
                                  borderSpec: Border.controlSpec("selected", root.foreground, Commons.Color.accent)
                                  anchors.verticalCenter: parent.verticalCenter

                                  Text {
                                    id: savedTxt
                                    anchors.centerIn: parent
                                    text: strings.t("network.saved")
                                    textFormat: Text.PlainText
                                    color: Commons.Color.accent
                                    font.family: root.fontFamily
                                    font.pixelSize: Style.font.caption
                                    font.bold: true
                                  }
                                }

                                Text {
                                  text: netCard.modelData.reachable
                                    ? (strings.t("network.signalPercent").arg(Commons.I18n.formatNumber(netCard.modelData.signal)) + (netCard.modelData.security ? " · " + netCard.modelData.security : ""))
                                    : (strings.t("network.outOfRange") + (netCard.modelData.security ? " · " + netCard.modelData.security : ""))
                                  textFormat: Text.PlainText
                                  font.family: root.fontFamily
                                  font.pixelSize: Style.font.caption
                                  color: root.dimColor
                                  anchors.verticalCenter: parent.verticalCenter
                                }
                              }
                            }
                          }

                          Row {
                            id: netRowRight
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Style.space(6)
                            z: 1

                            Text {
                              visible: root.wifiActionSsid === netCard.modelData.ssid
                              text: strings.t("network.connecting")
                              textFormat: Text.PlainText
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              font.italic: true
                              color: Commons.Color.accent
                              anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                              visible: root.wifiErrorSsid === netCard.modelData.ssid && root.wifiPasswordSsid !== netCard.modelData.ssid
                              text: root.wifiErrorMsg
                              textFormat: Text.PlainText
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              color: Commons.Color.urgent
                              anchors.verticalCenter: parent.verticalCenter
                              elide: Text.ElideRight
                              width: Math.min(implicitWidth, Style.space(160))
                            }

                            PanelActionButton {
                              visible: !!netCard.modelData.saved
                              iconText: "󰌋"
                              tooltipText: strings.t("network.tooltip.updatePassword")
                              foreground: root.foreground
                              fontFamily: root.fontFamily
                              anchors.verticalCenter: parent.verticalCenter
                              enabled: root.wifiActionSsid === ""
                              onClicked: {
                                if (root.wifiPasswordSsid === netCard.modelData.ssid) {
                                  root.cancelWifiPassword()
                                } else {
                                  root.openWifiPassword(netCard.modelData.ssid)
                                  root.wifiErrorSsid = ""
                                  root.wifiErrorMsg = ""
                                }
                              }
                            }

                            PanelActionButton {
                              visible: !!netCard.modelData.saved
                              iconText: "󰌸"
                              tooltipText: strings.t("network.tooltip.forget")
                              foreground: root.foreground
                              hoverColor: Commons.Color.urgent
                              fontFamily: root.fontFamily
                              anchors.verticalCenter: parent.verticalCenter
                              enabled: root.wifiActionSsid === ""
                              onClicked: root.requestForgetWifi(netCard.modelData.ssid)
                            }
                          }

                          MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            enabled: root.wifiActionSsid === ""
                            onClicked: {
                              if ((netCard.modelData.known && root.wifiErrorSsid !== netCard.modelData.ssid) || !Model.isSecured(netCard.modelData.security)) {
                                root.connectWifi(netCard.modelData.ssid)
                              } else {
                                if (root.wifiPasswordSsid === netCard.modelData.ssid) {
                                  root.cancelWifiPassword()
                                } else {
                                  root.openWifiPassword(netCard.modelData.ssid)
                                  root.wifiErrorSsid = ""
                                  root.wifiErrorMsg = ""
                                }
                              }
                            }
                          }
                        }

                        // Inline password entry area: loaded lazily only for the active row
                        // so BoundedTextField (FontMetrics, TextMetrics, Process) isn't built per AP.
                        Loader {
                          width: parent.width
                          active: root.wifiPasswordSsid === netCard.modelData.ssid
                          visible: active
                          onActiveChanged: if (active) wifiListView.positionViewAtIndex(netCard.index, ListView.Contain)

                          sourceComponent: Column {
                            width: parent ? parent.width : 0
                            spacing: Style.space(6)

                            PanelSeparator { width: parent.width }

                            Row {
                              width: parent.width
                              spacing: Style.space(6)

                              BoundedTextField {
                                id: wifiPwInput
                                width: parent.width - inlineConnectBtn.implicitWidth - inlineCancelBtn.implicitWidth - Style.space(12)
                                password: true
                                maxLength: 256
                                placeholderText: root.wifiErrorNeedsPassword && root.wifiErrorSsid === netCard.modelData.ssid
                                  ? strings.t("network.newPasswordPlaceholder")
                                  : strings.t("network.passwordPlaceholder")
                                text: root.wifiPasswordSsid === netCard.modelData.ssid ? root.wifiPasswordText : ""
                                font.family: root.fontFamily
                                font.pixelSize: Style.font.bodySmall
                                foreground: root.foreground
                                scriptDir: root.scriptDir
                                enabled: root.wifiActionSsid === ""
                                activeFocusOnTab: true
                                onTextChanged: if (root.wifiPasswordSsid === netCard.modelData.ssid && text !== root.wifiPasswordText) root.wifiPasswordText = text
                                onAccepted: {
                                  if (text.length > 0 && root.wifiActionSsid === "") {
                                    root.connectWifi(netCard.modelData.ssid, text, netCard.modelData.security)
                                  }
                                }
                                Keys.onEscapePressed: root.cancelWifiPassword()
                                Component.onCompleted: Qt.callLater(forceActiveFocus)
                              }

                              Button {
                                id: inlineConnectBtn
                                text: strings.t("common.connect")
                                iconText: "󰄬"
                                fontSize: Style.font.caption
                                foreground: Commons.Color.accent
                                fontFamily: root.fontFamily
                                bordered: true
                                activeFocusOnTab: true
                                enabled: root.wifiPasswordText.length > 0 && root.wifiActionSsid === ""
                                anchors.verticalCenter: parent.verticalCenter
                                onClicked: root.connectWifi(netCard.modelData.ssid, root.wifiPasswordText, netCard.modelData.security)
                              }

                              Button {
                                id: inlineCancelBtn
                                text: strings.t("common.cancel")
                                iconText: "󰅙"
                                fontSize: Style.font.caption
                                foreground: root.dimColor
                                fontFamily: root.fontFamily
                                bordered: true
                                activeFocusOnTab: true
                                anchors.verticalCenter: parent.verticalCenter
                                onClicked: root.cancelWifiPassword()
                              }
                            }

                            Text {
                              visible: root.wifiErrorSsid === netCard.modelData.ssid
                              text: root.wifiErrorNeedsPassword && root.wifiErrorSsid === netCard.modelData.ssid
                                ? strings.t("network.authRejected")
                                : root.wifiErrorMsg
                              textFormat: Text.PlainText
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              color: Commons.Color.urgent
                              width: parent.width
                              wrapMode: Text.WordWrap
                            }
                          }
                        }
                      }
                    }
                  }
                }

                // Band Steering & DNS Presets
                Column {
                  width: parent.width
                  spacing: Style.space(8)

                  Row {
                    visible: root.ssid !== "" && root.netType === "wifi"
                    width: parent.width
                    spacing: Style.space(12)

                    Text {
                      text: strings.t("network.label.band")
                      textFormat: Text.PlainText
                      color: root.dimColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      width: Style.space(90)
                      horizontalAlignment: Text.AlignRight
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Row {
                      spacing: Style.space(4)
                      anchors.verticalCenter: parent.verticalCenter

                      SelectableChip {
                        label: strings.t("network.band.auto")
                        active: root.bandSelected === "auto" || root.bandSelected === ""
                        onClicked: root.runAction(["set-band", "auto"])
                      }
                      SelectableChip {
                        label: strings.t("network.band.24")
                        active: root.bandSelected === "2.4"
                        onClicked: root.runAction(["set-band", "2.4"])
                      }
                      SelectableChip {
                        label: strings.t("network.band.5")
                        active: root.bandSelected === "5"
                        onClicked: root.runAction(["set-band", "5"])
                      }
                    }
                  }

                  Row {
                    width: parent.width
                    spacing: Style.space(12)

                    Text {
                      text: strings.t("network.label.dns")
                      textFormat: Text.PlainText
                      color: root.dimColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      width: Style.space(90)
                      horizontalAlignment: Text.AlignRight
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Row {
                      spacing: Style.space(4)
                      anchors.verticalCenter: parent.verticalCenter

                      SelectableChip {
                        label: "DHCP"
                        active: root.dnsCurrent.indexOf("DHCP") !== -1
                        onClicked: root.runAction(["set-dns", "DHCP"])
                      }
                      SelectableChip {
                        label: "Cloudflare"
                        active: root.dnsCurrent.indexOf("Cloudflare") !== -1
                        onClicked: root.runAction(["set-dns", "Cloudflare"])
                      }
                      SelectableChip {
                        label: "Google"
                        active: root.dnsCurrent.indexOf("Google") !== -1
                        onClicked: root.runAction(["set-dns", "Google"])
                      }
                      SelectableChip {
                        label: "Mullvad"
                        active: root.dnsCurrent.indexOf("Mullvad") !== -1
                        onClicked: root.runAction(["set-dns", "Mullvad"])
                      }
                      SelectableChip {
                        label: "Custom"
                        active: root.dnsCurrent.indexOf("Custom") !== -1
                        onClicked: root.runAction(["set-dns", "Custom"])
                      }
                    }
                  }
                }

                PanelSeparator { width: parent.width }

                // Data usage
                Column {
                  width: parent.width
                  spacing: Style.space(4)

                  Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: Style.space(16)

                    Row {
                      spacing: Style.space(5)
                      anchors.verticalCenter: parent.verticalCenter
                      Text {
                        text: "󰇚"
                        textFormat: Text.PlainText
                        color: Commons.Color.accent
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                      }
                      Text {
                        text: root.dataRx !== "" ? root.dataRx : "—"
                        textFormat: Text.PlainText
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                      }
                    }

                    Row {
                      spacing: Style.space(5)
                      anchors.verticalCenter: parent.verticalCenter
                      Text {
                        text: "󰕒"
                        textFormat: Text.PlainText
                        color: Commons.Color.accent
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                      }
                      Text {
                        text: root.dataTx !== "" ? root.dataTx : "—"
                        textFormat: Text.PlainText
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                      }
                    }
                  }

                  Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: root.dataTodayRx !== ""
                    text: strings.t("network.data.today").arg(root.dataTodayRx).arg(root.dataTodayTx)
                    textFormat: Text.PlainText
                    color: root.dimColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }

          // ==========================================
          // TAB 2: TAILNET (lazy-loaded on first visit)
          // ==========================================
          Loader {
            id: tailnetTabLoader
            width: parent.width
            active: root.currentTab === "tailnet" || item !== null
            visible: root.currentTab === "tailnet"
            sourceComponent: Column {
              width: tailnetTabLoader.width
              spacing: Style.space(10)

            // Tailscale Status Card (Self Device)
            BorderSurface {
              width: parent.width
              implicitHeight: selfCol.implicitHeight + Style.space(20)
              color: Style.normalFillFor(root.foreground, Commons.Color.accent)
              radius: Style.cornerRadius
              borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)

              Item {
                id: selfCol
                anchors.fill: parent
                anchors.margins: Style.space(10)
                implicitHeight: Math.max(selfLeftRow.implicitHeight, selfActionRow.implicitHeight)

                Row {
                  id: selfLeftRow
                  anchors.left: parent.left
                  anchors.right: selfActionRow.left
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  Text {
                    text: Model.osIcon(root.selfOS)
                    textFormat: Text.PlainText
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.title
                    color: root.tailscaleUp ? Commons.Color.accent : root.dimColor
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(1)

                    Row {
                      spacing: Style.space(6)
                      Text {
                        text: strings.t("tailnet.thisDevice").arg(root.selfHost)
                        textFormat: Text.PlainText
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.body
                        font.bold: true
                        color: root.foreground
                      }
                      Rectangle {
                        width: Style.space(7)
                        height: Style.space(7)
                        radius: width / 2
                        color: root.tailscaleUp ? Commons.Color.accent : root.dimColor
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }

                    Text {
                      text: root.selfIp !== "" ? root.selfIp : strings.t("tailnet.notConnected")
                      textFormat: Text.PlainText
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      color: root.dimColor
                    }

                    Row {
                      visible: (root.exitNodeHost !== "" || root.exitNodeIp !== "")
                      spacing: Style.space(6)

                      Text {
                        text: strings.t("tailnet.exitNodeLabel").arg(
                          root.exitNodeHost !== ""
                            ? (root.exitNodeIp !== "" ? root.exitNodeHost + " (" + root.exitNodeIp + ")" : root.exitNodeHost)
                            : root.exitNodeIp
                        )
                        textFormat: Text.PlainText
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                        color: Commons.Color.accent
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, Style.space(240))
                      }

                      PanelActionButton {
                        iconText: "󰅙"
                        tooltipText: strings.t("tailnet.disconnectExitNode")
                        foreground: root.foreground
                        fontFamily: root.fontFamily
                        anchors.verticalCenter: parent.verticalCenter
                        onClicked: root.runAction(["clear-exit-node"])
                      }
                    }
                  }
                }

                Row {
                  id: selfActionRow
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PanelActionButton {
                    id: selfActionBtn
                    visible: root.selfIp !== ""
                    iconText: "󰆏"
                    tooltipText: strings.t("tailnet.copySelfIp")
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: root.copyToClipboard(root.selfIp, "Tailscale IP")
                  }

                  ToggleSwitch {
                    checked: root.tailscaleUp
                    anchors.verticalCenter: parent.verticalCenter
                    onToggled: root.runAction([root.tailscaleUp ? "ts-down" : "ts-up"])
                  }
                }
              }
            }

            // Machines Header
            Item {
              width: parent.width
              implicitHeight: Math.max(peersHeaderLabel.implicitHeight, adminBtn.implicitHeight)

              Text {
                id: peersHeaderLabel
                text: strings.t("tailnet.peersTitle").arg(Commons.I18n.formatNumber(root.peers.length))
                textFormat: Text.PlainText
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
              }

              PanelActionButton {
                id: adminBtn
                iconText: "󰏌"
                tooltipText: strings.t("tailnet.openAdmin")
                foreground: root.foreground
                fontFamily: root.fontFamily
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                onClicked: Quickshell.execDetached(["xdg-open", "https://login.tailscale.com/admin/machines"])
              }
            }

            // Peer List
            Column {
              width: parent.width
              spacing: Style.space(6)
              visible: root.peers.length > 0

              Repeater {
                model: root.peers

                BorderSurface {
                  id: peerSurface
                  width: parent.width
                  implicitHeight: peerRow.implicitHeight + Style.space(16)
                  color: Style.normalFillFor(root.foreground, Commons.Color.accent)
                  radius: Style.cornerRadius
                  borderSpec: Border.controlSpec(peerDropArea.containsDrag ? "hover-cursor" : "normal", root.foreground, Commons.Color.accent)

                  Rectangle {
                    anchors.fill: parent
                    color: Commons.Color.accent
                    opacity: 0.2
                    radius: Style.cornerRadius
                    visible: peerDropArea.containsDrag
                  }

                  DropArea {
                    id: peerDropArea
                    anchors.fill: parent
                    keys: ["text/uri-list"]
                    onEntered: function(drag) {
                      if (drag.hasUrls && modelData.online) drag.accept(Qt.CopyAction)
                    }
                    onDropped: function(drop) {
                      var paths = root.extractDropPaths(drop)
                      if (paths.length > 0 && modelData.online) {
                        root.sendPeerFile(modelData, paths)
                        drop.accept(Qt.CopyAction)
                      }
                    }
                  }

                  Item {
                    id: peerRow
                    anchors.fill: parent
                    anchors.margins: Style.space(8)
                    implicitHeight: Math.max(peerLeftRow.implicitHeight, peerActionRow.implicitHeight)

                    Row {
                      id: peerLeftRow
                      anchors.left: parent.left
                      anchors.right: peerActionRow.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(8)

                      Text {
                        text: Model.osIcon(modelData.os)
                        textFormat: Text.PlainText
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.title
                        color: modelData.online ? Commons.Color.accent : root.dimColor
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(1)

                        Row {
                          spacing: Style.space(5)
                          Text {
                            text: modelData.host
                            textFormat: Text.PlainText
                            color: root.foreground
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.bodySmall
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            width: Math.min(implicitWidth, Style.space(160))
                          }
                          Rectangle {
                            width: Style.space(6)
                            height: Style.space(6)
                            radius: width / 2
                            color: modelData.online ? Commons.Color.accent : root.dimColor
                            anchors.verticalCenter: parent.verticalCenter
                          }

                          // Active Exit Node Tag
                          BorderSurface {
                            id: activeExitTag
                            visible: !!modelData.exitNode
                            implicitHeight: Style.space(18)
                            implicitWidth: activeExitTagRow.implicitWidth + Style.space(10)
                            radius: Style.cornerRadius
                            color: Style.selectedFillFor(root.foreground, Commons.Color.accent)
                            borderSpec: Border.controlSpec("selected", root.foreground, Commons.Color.accent)
                            anchors.verticalCenter: parent.verticalCenter

                            Row {
                              id: activeExitTagRow
                              anchors.centerIn: parent
                              spacing: Style.space(4)

                              Text {
                                text: strings.t("tailnet.activeExitNode")
                                textFormat: Text.PlainText
                                color: Commons.Color.accent
                                font.family: root.fontFamily
                                font.pixelSize: Style.font.caption
                                font.bold: true
                                anchors.verticalCenter: parent.verticalCenter
                              }

                              Text {
                                text: "󰅙"
                                textFormat: Text.PlainText
                                color: Commons.Color.accent
                                font.family: root.fontFamily
                                font.pixelSize: Style.font.caption
                                anchors.verticalCenter: parent.verticalCenter
                              }
                            }

                            MouseArea {
                              id: activeExitMouse
                              anchors.fill: parent
                              cursorShape: Qt.PointingHandCursor
                              hoverEnabled: true
                              onClicked: root.runAction(["clear-exit-node"])
                            }

                            PanelToolTip {
                              visible: activeExitMouse.containsMouse
                              text: strings.t("tailnet.disconnectExitNode")
                              fontFamily: root.fontFamily
                            }
                          }

                          // Available Exit Node Tag
                          BorderSurface {
                            id: availExitTag
                            visible: !!modelData.exitNodeOption && !modelData.exitNode
                            implicitHeight: Style.space(18)
                            implicitWidth: availExitText.implicitWidth + Style.space(10)
                            radius: Style.cornerRadius
                            color: availExitMouse.containsMouse ? Style.selectedFillFor(root.foreground, Commons.Color.accent) : "transparent"
                            borderSpec: Border.controlSpec(availExitMouse.containsMouse ? "hover-cursor" : "normal", root.foreground, Commons.Color.accent)
                            anchors.verticalCenter: parent.verticalCenter

                            Text {
                              id: availExitText
                              anchors.centerIn: parent
                              text: strings.t("tailnet.exitNode")
                              textFormat: Text.PlainText
                              color: availExitMouse.containsMouse ? Commons.Color.accent : root.dimColor
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              font.bold: availExitMouse.containsMouse
                            }

                            MouseArea {
                              id: availExitMouse
                              anchors.fill: parent
                              cursorShape: Qt.PointingHandCursor
                              hoverEnabled: true
                              onClicked: root.runAction(["set-exit-node", modelData.dnsName || modelData.ip || modelData.host])
                            }

                            PanelToolTip {
                              visible: availExitMouse.containsMouse
                              text: strings.t("tailnet.setExitNode")
                              fontFamily: root.fontFamily
                            }
                          }
                        }

                        Text {
                          text: modelData.ip !== "" ? modelData.ip : strings.t("common.offline")
                          textFormat: Text.PlainText
                          color: root.dimColor
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                        }
                      }
                    }

                    Row {
                      id: peerActionRow
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(4)

                      PanelActionButton {
                        id: copyBtn
                        iconText: "󰆏"
                        tooltipText: strings.t("tailnet.copyDetails")
                        foreground: root.foreground
                        fontFamily: root.fontFamily
                        onClicked: sharedCopyPopup.openFor(copyBtn, modelData)
                      }

                      PanelActionButton {
                        iconText: "󰒊"
                        tooltipText: strings.t("tailnet.sendFiles")
                        foreground: root.foreground
                        fontFamily: root.fontFamily
                        enabled: modelData.online
                        onClicked: root.sendPeerFile(modelData)
                      }
                    }
                  }
                }
              }
            }

            Text {
              visible: root.peers.length === 0
              text: root.tailscaleUp ? strings.t("tailnet.emptyConnected") : strings.t("tailnet.emptyDisconnected")
              textFormat: Text.PlainText
              color: root.dimColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              width: parent.width
              wrapMode: Text.WordWrap
            }
          }
          }

          // ==========================================
          // TAB 3: FIREWALL (UFW, lazy-loaded on first visit)
          // ==========================================
          Loader {
            id: firewallTabLoader
            width: parent.width
            active: root.currentTab === "firewall" || item !== null
            visible: root.currentTab === "firewall"
            sourceComponent: Column {
              width: firewallTabLoader.width
              spacing: Style.space(10)

            // Master Firewall Status Card
            BorderSurface {
              width: parent.width
              implicitHeight: fwMasterCol.implicitHeight + Style.space(20)
              color: Style.normalFillFor(root.foreground, Commons.Color.accent)
              radius: Style.cornerRadius
              borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)

              Item {
                id: fwMasterCol
                anchors.fill: parent
                anchors.margins: Style.space(10)
                implicitHeight: Math.max(fwLeftRow.implicitHeight, fwActionRow.implicitHeight)

                Row {
                  id: fwLeftRow
                  anchors.left: parent.left
                  anchors.right: fwActionRow.left
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  Text {
                    text: root.fwActive ? "󰕥" : "󰦞"
                    textFormat: Text.PlainText
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.title
                    color: root.fwActive ? Commons.Color.accent : root.dimColor
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(1)

                    Text {
                      text: root.fwActive ? strings.t("firewall.active") : strings.t("firewall.inactive")
                      textFormat: Text.PlainText
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      font.bold: true
                      color: root.fwActive ? Commons.Color.accent : root.foreground
                    }

                    Text {
                      text: strings.tn("firewall.rulesSummary", root.fwRules).arg(Commons.I18n.formatNumber(root.fwRules))
                      textFormat: Text.PlainText
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      color: root.dimColor
                    }
                  }
                }

                Row {
                  id: fwActionRow
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PanelActionButton {
                    iconText: "󰒃"
                    tooltipText: strings.t("firewall.viewRules")
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: root.runAction(["fw-status"])
                  }

                  ToggleSwitch {
                    checked: root.fwActive
                    anchors.verticalCenter: parent.verticalCenter
                    onToggled: root.runAction([root.fwActive ? "fw-disable" : "fw-enable"])
                  }
                }
              }
            }

            // Open Ports / Rules List Header
            Text {
              text: strings.t("firewall.rulesTitle").arg(Commons.I18n.formatNumber(root.fwRuleList.length))
              textFormat: Text.PlainText
              color: Commons.Color.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            // Rules List
            Column {
              width: parent.width
              spacing: Style.space(4)
              visible: root.fwRuleList.length > 0

              Repeater {
                model: root.fwRuleList

                BorderSurface {
                  width: parent.width
                  implicitHeight: ruleRow.implicitHeight + Style.space(12)
                  color: Style.normalFillFor(root.foreground, Commons.Color.accent)
                  radius: Style.cornerRadius
                  borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)

                  Item {
                    id: ruleRow
                    anchors.fill: parent
                    anchors.margins: Style.space(6)
                    implicitHeight: Math.max(ruleLeftRow.implicitHeight, ruleDeleteBtn.implicitHeight)

                    Row {
                      id: ruleLeftRow
                      anchors.left: parent.left
                      anchors.right: ruleDeleteBtn.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(8)

                      Text {
                        text: "󰄬"
                        textFormat: Text.PlainText
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.body
                        color: Commons.Color.accent
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(1)

                        Text {
                          text: strings.t("firewall.portHeader").arg(modelData.port).arg(modelData.proto)
                          textFormat: Text.PlainText
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: true
                        }

                        Text {
                          text: (modelData.comment !== "" ? modelData.comment + " · " : "") + strings.t("firewall.fromSource").arg(modelData.src === "Anywhere" ? strings.t("firewall.anywhere") : modelData.src)
                          textFormat: Text.PlainText
                          color: root.dimColor
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                        }
                      }
                    }

                    PanelActionButton {
                      id: ruleDeleteBtn
                      iconText: "󰩺"
                      tooltipText: strings.t("firewall.deleteRule")
                      foreground: root.foreground
                      hoverColor: Commons.Color.urgent
                      fontFamily: root.fontFamily
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      onClicked: root.runAction(["fw-close", modelData.port, modelData.proto.toLowerCase()])
                    }
                  }
                }
              }
            }

            Text {
              visible: root.fwRuleList.length === 0
              text: strings.t("firewall.emptyRules")
              textFormat: Text.PlainText
              color: root.dimColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            PanelSeparator {}

            // Add / Open Port Controls
            Text {
              text: strings.t("firewall.openPortTitle")
              textFormat: Text.PlainText
              color: Commons.Color.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              BoundedTextField {
                id: newPortField
                width: parent.width * 0.45
                placeholderText: strings.t("firewall.portPlaceholder")
                digitsOnly: true
                maxLength: 5
                onTextChanged: root.fwNewPort = text
                onAccepted: {
                  var p = parseInt(root.fwNewPort, 10)
                  if (p >= 1 && p <= 65535) {
                    root.runAction(["fw-open", root.fwNewPort, root.fwNewProto])
                    root.fwNewPort = ""
                  }
                }
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                foreground: root.foreground
                scriptDir: root.scriptDir
                activeFocusOnTab: true

                Binding {
                  target: newPortField
                  property: "text"
                  value: root.fwNewPort
                }
              }

              Row {
                spacing: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter

                SelectableChip {
                  label: "TCP"
                  active: root.fwNewProto === "tcp"
                  onClicked: root.fwNewProto = "tcp"
                }

                SelectableChip {
                  label: "UDP"
                  active: root.fwNewProto === "udp"
                  onClicked: root.fwNewProto = "udp"
                }
              }

              Item { width: 1; height: 1 }

              PanelActionButton {
                iconText: "󰐕"
                tooltipText: strings.t("firewall.openPortTooltip")
                foreground: Commons.Color.accent
                fontFamily: root.fontFamily
                enabled: {
                  if (!/^\d+$/.test(root.fwNewPort)) return false
                  var p = parseInt(root.fwNewPort, 10)
                  return p >= 1 && p <= 65535
                }
                anchors.verticalCenter: parent.verticalCenter
                onClicked: {
                  root.runAction(["fw-open", root.fwNewPort, root.fwNewProto])
                  root.fwNewPort = ""
                }
              }
            }

            // Quick Port Presets
            Row {
              width: parent.width
              spacing: Style.space(4)

              PresetPill { label: "22: SSH"; port: "22"; proto: "tcp" }
              PresetPill { label: "80: HTTP"; port: "80"; proto: "tcp" }
              PresetPill { label: "3000: Node"; port: "3000"; proto: "tcp" }
              PresetPill { label: "5173: Vite"; port: "5173"; proto: "tcp" }
              PresetPill { label: "8080: Web"; port: "8080"; proto: "tcp" }
            }
          }
          }
        }
      }

      // Shared copy menu for all peer rows (avoids instantiating a Popup per row).
      Popup {
        id: sharedCopyPopup
        parent: panelContent
        property var peer: null
        width: Style.space(180)
        padding: 0
        modal: true
        dim: false
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        function openFor(targetItem, peerObj) {
          peer = peerObj
          if (targetItem) {
            var pos = targetItem.mapToItem(panelContent, targetItem.width - width, targetItem.height + Style.space(4))
            x = Math.max(0, Math.min(panelContent.width - width, pos.x))
            y = Math.max(0, Math.min(panelContent.height - height, pos.y))
          }
          open()
        }

        onOpenedChanged: {
          if (!opened && root.opened) {
            Qt.callLater(function() { keyCatcher.forceActiveFocus() })
          }
        }

        background: BorderSurface {
          color: Commons.Color.popups.background
          borderSpec: Border.flat(root.dimColor, 1)
          radius: Style.cornerRadius
          clip: true
        }

        Column {
          width: parent.width
          CopyChoice {
            width: parent.width
            label: strings.t("tailnet.copyIpv4")
            icon: "󰩟"
            visible: !!(sharedCopyPopup.peer && sharedCopyPopup.peer.ip)
            onClicked: {
              root.copyToClipboard(sharedCopyPopup.peer.ip, sharedCopyPopup.peer.host + " IPv4")
              sharedCopyPopup.close()
            }
          }
          CopyChoice {
            width: parent.width
            label: strings.t("tailnet.copyHostname")
            icon: "󰒋"
            visible: !!(sharedCopyPopup.peer && sharedCopyPopup.peer.host)
            onClicked: {
              root.copyToClipboard(sharedCopyPopup.peer.host, sharedCopyPopup.peer.host + " Hostname")
              sharedCopyPopup.close()
            }
          }
          CopyChoice {
            width: parent.width
            visible: !!(sharedCopyPopup.peer && sharedCopyPopup.peer.dnsName)
            label: strings.t("tailnet.copyDnsName")
            icon: "󰇖"
            onClicked: {
              root.copyToClipboard(sharedCopyPopup.peer.dnsName, sharedCopyPopup.peer.host + " DNS Name")
              sharedCopyPopup.close()
            }
          }
        }
      }

      // Drop overlay: lazy-loaded only during active drags or peer selection.
      Loader {
        anchors.fill: parent
        z: 9999
        active: panel.activeDropPaths.length > 0
          || ((bigDropArea.containsDrag || mainDropArea.containsDrag) && (root.currentTab !== "tailnet" || root.onlinePeerCount === 0))
        visible: active

        sourceComponent: Rectangle {
          anchors.fill: parent
          color: Commons.Color.popups.background
          opacity: 0.95

          Column {
            anchors.centerIn: parent
            spacing: Style.space(16)
            visible: panel.activeDropPaths.length === 0

            Text {
              text: "󰒊"
              textFormat: Text.PlainText
              font.family: root.fontFamily
              font.pixelSize: Style.font.display * 2
              color: Commons.Color.accent
              anchors.horizontalCenter: parent.horizontalCenter
            }
            Text {
              text: strings.t("tailnet.dropToSend")
              textFormat: Text.PlainText
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              color: root.foreground
              anchors.horizontalCenter: parent.horizontalCenter
            }
          }

          Column {
            anchors.centerIn: parent
            spacing: Style.space(8)
            visible: panel.activeDropPaths.length > 0
            width: parent.width * 0.8

            Text {
              text: strings.t("tailnet.selectDevice")
              textFormat: Text.PlainText
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              color: root.dimColor
              anchors.horizontalCenter: parent.horizontalCenter
            }

            Column {
              width: parent.width
              spacing: 0
              Repeater {
                model: root.peers
                CopyChoice {
                  width: parent.width
                  visible: modelData.online
                  label: modelData.host + (modelData.ip ? " (" + modelData.ip + ")" : "")
                  icon: "󰒊"
                  onClicked: {
                    root.sendPeerFile(modelData, panel.activeDropPaths)
                    panel.activeDropPaths = []
                  }
                }
              }
              CopyChoice {
                width: parent.width
                label: strings.t("common.cancel")
                icon: "󰜺"
                onClicked: panel.activeDropPaths = []
              }
            }
          }
        }
      }
    }
  }

  // ---------- Reusable UI Components ----------
  component FlatTabButton: Item {
    id: rootFlatTab
    property string label: ""
    property string icon: ""
    property string badge: ""
    property bool selected: false
    property bool useTailscaleIcon: false
    signal clicked()

    implicitHeight: Style.space(34)

    Row {
      anchors.centerIn: parent
      spacing: Style.space(6)

      Text {
        visible: !rootFlatTab.useTailscaleIcon
        text: rootFlatTab.icon
        textFormat: Text.PlainText
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        color: rootFlatTab.selected ? Commons.Color.accent : root.foreground
        anchors.verticalCenter: parent.verticalCenter
      }

      TailscaleIcon {
        visible: rootFlatTab.useTailscaleIcon
        iconSize: Style.font.bodySmall * 0.9
        color: rootFlatTab.selected ? Commons.Color.accent : root.foreground
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        text: rootFlatTab.label
        textFormat: Text.PlainText
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: rootFlatTab.selected
        color: rootFlatTab.selected ? Commons.Color.accent : root.foreground
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        visible: rootFlatTab.badge !== ""
        text: rootFlatTab.badge
        textFormat: Text.PlainText
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: rootFlatTab.selected
        color: rootFlatTab.selected ? Commons.Color.accent : root.dimColor
        opacity: rootFlatTab.selected ? 1.0 : 0.7
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    Rectangle {
      visible: rootFlatTab.selected
      anchors.bottom: parent.bottom
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: Style.space(8)
      anchors.rightMargin: Style.space(8)
      height: 2
      radius: 1
      color: Commons.Color.accent
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: rootFlatTab.clicked()
    }
  }

  component SelectableChip: BorderSurface {
    id: rootChip
    property string label: ""
    property bool active: false
    signal clicked()

    implicitHeight: Style.space(24)
    implicitWidth: chipLabel.implicitWidth + Style.space(12)
    radius: Style.cornerRadius
    color: rootChip.active ? Style.selectedFillFor(root.foreground, Commons.Color.accent) : "transparent"
    borderSpec: Border.controlSpec(rootChip.active ? "selected" : "normal", root.foreground, Commons.Color.accent)

    Text {
      id: chipLabel
      anchors.centerIn: parent
      text: rootChip.label
      textFormat: Text.PlainText
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: rootChip.active
      color: rootChip.active ? Commons.Color.accent : root.dimColor
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: rootChip.clicked()
    }
  }

  component PresetPill: BorderSurface {
    id: rootPresetPill
    property string label: ""
    property string port: ""
    property string proto: "tcp"

    implicitHeight: Style.space(24)
    implicitWidth: presetLabel.implicitWidth + Style.space(10)
    radius: Style.cornerRadius
    color: presetMouse.containsMouse ? Style.selectedFillFor(root.foreground, Commons.Color.accent) : "transparent"
    borderSpec: Border.controlSpec(presetMouse.containsMouse ? "hover-cursor" : "normal", root.foreground, Commons.Color.accent)

    Text {
      id: presetLabel
      anchors.centerIn: parent
      text: rootPresetPill.label
      textFormat: Text.PlainText
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      color: root.foreground
    }

    MouseArea {
      id: presetMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        root.fwNewPort = rootPresetPill.port
        root.fwNewProto = rootPresetPill.proto
      }
    }
  }

  component InfoRow: Item {
    id: rootInfoRow
    property string label: ""
    property string value: ""
    property bool copyable: false
    signal copied()

    implicitHeight: Style.space(20)

    Text {
      id: infoLabel
      text: rootInfoRow.label
      textFormat: Text.PlainText
      color: root.dimColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, parent.width * 0.40)
      elide: Text.ElideRight
    }

    Row {
      anchors.right: parent.right
      anchors.left: infoLabel.right
      anchors.leftMargin: Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(4)

      Text {
        text: rootInfoRow.value
        textFormat: Text.PlainText
        color: infoRowMouse.containsMouse && rootInfoRow.copyable ? Commons.Color.accent : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        anchors.verticalCenter: parent.verticalCenter
        horizontalAlignment: Text.AlignRight
        width: parent.width - (infoCopyIcon.visible ? infoCopyIcon.width + parent.spacing : 0)
        elide: Text.ElideRight
      }

      Text {
        id: infoCopyIcon
        visible: rootInfoRow.copyable
        text: "󰆏"
        textFormat: Text.PlainText
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        opacity: infoRowMouse.containsMouse ? 1.0 : 0.4
        color: infoRowMouse.containsMouse ? Commons.Color.accent : root.dimColor
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      id: infoRowMouse
      anchors.fill: parent
      enabled: rootInfoRow.copyable
      hoverEnabled: true
      cursorShape: rootInfoRow.copyable ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: if (rootInfoRow.copyable) rootInfoRow.copied()
    }
  }

  component CopyChoice: CursorSurface {
    id: copyChoice
    property string label: ""
    property string icon: ""
    signal clicked()

    implicitHeight: Style.space(36)
    radius: 0
    foreground: root.foreground
    hasCursor: mouse.containsMouse

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: copyChoice.clicked()
    }

    Row {
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.leftMargin: Style.space(12)
      spacing: Style.space(10)
      Text { text: copyChoice.icon; textFormat: Text.PlainText; color: root.dimColor; font.family: root.fontFamily; anchors.verticalCenter: parent.verticalCenter }
      Text { text: copyChoice.label; textFormat: Text.PlainText; color: root.foreground; font.family: root.fontFamily; anchors.verticalCenter: parent.verticalCenter }
    }
  }

  component TailscaleDot: Rectangle {
    property real size: 2
    width: size
    height: size
    radius: width / 2
  }

  component TailscaleIcon: Item {
    id: tsIconRoot
    property real iconSize: 14
    property color color: root.foreground

    width: iconSize
    height: iconSize
    implicitWidth: iconSize
    implicitHeight: iconSize

    readonly property real dotSize: Math.max(2, tsIconRoot.iconSize * 0.24)
    readonly property real mid: (tsIconRoot.iconSize - dotSize) / 2
    readonly property real end: tsIconRoot.iconSize - dotSize

    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: 0; y: 0; opacity: 0.24 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: tsIconRoot.mid; y: 0; opacity: 0.24 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: tsIconRoot.end; y: 0; opacity: 0.24 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: 0; y: tsIconRoot.mid; opacity: 1.0 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: tsIconRoot.mid; y: tsIconRoot.mid; opacity: 1.0 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: tsIconRoot.end; y: tsIconRoot.mid; opacity: 1.0 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: 0; y: tsIconRoot.end; opacity: 0.24 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: tsIconRoot.mid; y: tsIconRoot.end; opacity: 1.0 }
    TailscaleDot { size: tsIconRoot.dotSize; color: tsIconRoot.color; x: tsIconRoot.end; y: tsIconRoot.end; opacity: 0.24 }
  }
}
