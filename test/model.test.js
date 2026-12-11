"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const Model = require("../Model.js");

function makeRoot() {
  return {
    tailscaleUp: false,
    tailscalePeers: 0,
    selfHost: "localhost",
    selfIp: "",
    selfOS: "linux",
    tsBackendState: "Unknown",
    tsAuthUrl: "",
    tsAccounts: [],
    exitNodeHost: "",
    exitNodeIp: "",
    exitNodeId: "",
    peers: [],
    mullvadNodes: [],
    polledNetworks: [],
    savedProfiles: [],
    polledSsid: "",
    polledIp: "",
    polledIface: "",
    signalFallback: -1,
    metered: false,
    gateway: "",
    netFreq: "",
    netBitrate: "",
    routerPing: "",
    internetPing: "",
    signalDbm: "",
    bandCurrent: "",
    bandSelected: "",
    bandAvailable: "",
    dnsCurrent: "",
    dnsRegion: "global",
    dnsServers: "",
    dataRx: "",
    dataTx: "",
    dataTodayRx: "",
    dataTodayTx: "",
    dataIface: "",
    dataSource: "",
    dataCapBytes: 0,
    fwActive: false,
    fwRules: 0,
    fwDefaultPolicy: "",
    fwRuleList: [],
    statusFresh: false,
    statusAt: 0,
    lastRates: null,
    updateThroughput(rx, tx, iface) {
      this.lastRates = { rx, tx, iface };
    },
  };
}

test("sanitizeText neutralizes markup, control chars, bidi, and bounds length", () => {
  assert.equal(
    Model.sanitizeText('<img src="https://example.invalid/x">Peer & "Host"\u0007\u202E'),
    "Peer  Host"
  );
  assert.equal(Model.sanitizeText(null), "");
  assert.equal(Model.sanitizeText("a".repeat(400)).length, 256);
});

test("sanitizeSsid strips ANSI escapes, control chars, bidi, and bounds length", () => {
  assert.equal(
    Model.sanitizeSsid("\x1B[31mCoffeeShop\x1B[0m\u200B\n"),
    "CoffeeShop"
  );
  assert.equal(Model.sanitizeSsid("s".repeat(200)).length, 128);
});

test("mergeWifiList prioritizes active, then saved by signal, then unsaved scans", () => {
  const scanned = [
    { ssid: "Guest", signal: 90, security: "WPA2", known: false, inUse: false },
    { ssid: "Home", signal: 60, security: "WPA2", known: true, inUse: false },
    { ssid: "Work", signal: 70, security: "WPA3", known: true, inUse: true },
  ];
  const saved = [
    { name: "Home", ssid: "Home", active: false },
    { name: "Work", ssid: "Work", active: true },
    { name: "OfflineProfile", ssid: "OfflineProfile", active: false },
  ];
  const merged = Model.mergeWifiList(scanned, saved);
  assert.deepEqual(
    merged.map((n) => ({ ssid: n.ssid, saved: n.saved, active: n.active })),
    [
      { ssid: "Work", saved: true, active: true },
      { ssid: "Home", saved: true, active: false },
      { ssid: "Guest", saved: false, active: false },
    ]
  );
});

test("parseStatus parses full output including accounts, mullvad, raw rates, cap, and firewall policy", () => {
  const root = makeRoot();
  const raw = [
    "ts\t1\t2\t<script>laptop</script>\t100.64.0.1\tlinux\tNeedsLogin\thttps://login.tailscale.com/a/abc",
    "tsacct\tprof1\tWork\t1",
    "tsacct\tprof2\tPersonal\t0",
    "exitnode\texit-box\t100.64.0.9\tnode1",
    'peer\t<img src="x">phone\t100.64.0.2\tAndroid\t1\tphone.ts.net.\t0\t1',
    "peer\tse-got-wg-001\t100.64.0.99\tlinux\t1\tse-got-wg-001.mullvad.ts.net\t0\t1",
    "mullvad\tse-got-wg-001.mullvad.ts.net\tSweden\tGothenburg\t1",
    "net\tCafe<WiFi>\twifi\t192.168.1.50\t82\t0\t192.168.1.1\t1\twlan0\t5180",
    "netdiag\t400 MBit/s\t2.1\t14.3\t-55",
    "netband\t5\tauto\t5",
    "netdns\tAliDNS\tcn\t223.5.5.5",
    "data\t10.0MB\t2.0MB\t1.00GB\t200.0MB\twlan0",
    "dataraw\t10485760\t2097152\twlan0",
    "datacap\t5368709120",
    "fw\t1\t2\tdrop",
    "fwrule\tallow\tudp\t53\t0.0.0.0/0\t<b>dns</b>",
    "fwrule\tallow\tudp\t53\t0.0.0.0/0\t<b>dns</b>",
    "fwrule\tlimit\ttcp\t22\t100.64.0.0/10\tssh-tailnet",
  ].join("\n");

  Model.parseStatus(raw, root);

  assert.equal(root.tailscaleUp, true);
  assert.equal(root.tsBackendState, "NeedsLogin");
  assert.equal(root.tsAuthUrl, "https://login.tailscale.com/a/abc");
  assert.equal(root.tsAccounts.length, 2);
  assert.equal(root.peers.length, 1); // mullvad peer excluded from normal peers
  assert.equal(root.peers[0].host, "phone");
  assert.equal(root.mullvadNodes.length, 1);
  assert.equal(root.mullvadNodes[0].label, "Gothenburg, Sweden");
  assert.equal(root.mullvadNodes[0].active, true);
  assert.equal(root.dnsCurrent, "AliDNS");
  assert.equal(root.dnsRegion, "cn");
  assert.equal(root.dnsServers, "223.5.5.5");
  assert.deepEqual(root.lastRates, { rx: 10485760, tx: 2097152, iface: "wlan0" });
  assert.equal(root.dataCapBytes, 5368709120);
  assert.equal(root.fwActive, true);
  assert.equal(root.fwDefaultPolicy, "drop");
  assert.equal(root.fwRuleList.length, 2);
  assert.equal(root.fwRuleList[0].src, "Anywhere");
  assert.equal(root.fwRuleList[1].action, "LIMIT");
  assert.equal(root.fwRuleList[1].rawSrc, "100.64.0.0/10");
});

test("parseStatus in light mode updates Tailscale summary without clobbering panel state", () => {
  const root = makeRoot();
  root.peers = [{ host: "desktop", ip: "100.64.0.3", online: true }];
  root.fwActive = true;
  root.fwRules = 3;
  root.dataRx = "50.0MB";
  root.statusAt = 12345;

  const lightRaw = [
    "mode\tlight",
    "ts\t1\t0\tlaptop\t100.64.0.1\tlinux\tRunning\t",
  ].join("\n");

  Model.parseStatus(lightRaw, root);

  assert.equal(root.tailscaleUp, true);
  assert.equal(root.tsBackendState, "Running");
  assert.equal(root.peers.length, 1);
  assert.equal(root.fwActive, true);
  assert.equal(root.fwRules, 3);
  assert.equal(root.dataRx, "50.0MB");
  assert.equal(root.statusAt, 12345);
});

test("throughputState and formatRate compute delta transfer speeds cleanly", () => {
  const s1 = Model.throughputState({}, 1000, 500, "wlan0", 100);
  assert.equal(s1.downloadRate, 0);
  assert.equal(s1.uploadRate, 0);

  const s2 = Model.throughputState(s1, 1049576, 524788, "wlan0", 101);
  assert.equal(s2.downloadRate, 1048576);
  assert.equal(s2.uploadRate, 524288);
  assert.equal(Model.formatRate(s2.downloadRate), "1.0 MB/s");
  assert.equal(Model.formatRate(s2.uploadRate), "512.0 KB/s");

  // Interface switch resets deltas
  const s3 = Model.throughputState(s2, 200, 100, "eth0", 102);
  assert.equal(s3.downloadRate, 0);
  assert.equal(s3.uploadRate, 0);
});

test("connectivityState and connectionIcon reflect captive portal and limited states", () => {
  const states = { Portal: 3, Limited: 2, Full: 4, None: 1 };
  assert.equal(Model.connectivityState("wifi", states.Portal, states, true, false), "portal");
  assert.equal(Model.connectivityState("wifi", states.Limited, states, true, false), "unknown");
  assert.equal(Model.connectivityState("wifi", states.Limited, states, true, true), "limited");
  assert.equal(Model.connectionIcon(80, "wifi", false, "portal"), "󰤩");
  assert.equal(Model.connectionIcon(0, "ethernet", false, "limited"), "󰈂");
  assert.equal(Model.connectionIcon(80, "wifi", false, "full"), "󰤨");
});

test("filterPeers, filterMullvad, isEnterprise, isDesktopOs, and isValidSourceCidr", () => {
  const peers = [
    { host: "studio", ip: "100.64.0.10", dnsName: "studio.ts.net", os: "linux" },
    { host: "pixel", ip: "100.64.0.11", dnsName: "pixel.ts.net", os: "android" },
  ];
  assert.equal(Model.filterPeers(peers, "pix").length, 1);
  assert.equal(Model.filterPeers(peers, "100.64.0.10").length, 1);
  assert.equal(Model.isDesktopOs("linux"), true);
  assert.equal(Model.isDesktopOs("android"), false);

  const mullvad = [
    { country: "Sweden", city: "Gothenburg", dnsName: "se-got.mullvad.ts.net" },
    { country: "Japan", city: "Tokyo", dnsName: "jp-tyo.mullvad.ts.net" },
  ];
  assert.equal(Model.filterMullvad(mullvad, "tok").length, 1);

  assert.equal(Model.isEnterprise("WPA2 802.1X"), true);
  assert.equal(Model.isEnterprise("WPA2"), false);
  assert.equal(Model.isValidSourceCidr("100.64.0.0/10"), true);
  assert.equal(Model.isValidSourceCidr("-bad"), false);
  assert.equal(Model.isValidSourceCidr("10.0.0.1;rm"), false);
});

test("isWifiAuthError recognizes NM passphrase rejection messages", () => {
  assert.equal(Model.isWifiAuthError("Secrets were required, but not provided"), true);
  assert.equal(Model.isWifiAuthError("4-way handshake timeout"), true);
  assert.equal(Model.isWifiAuthError("Network not found"), false);
});
