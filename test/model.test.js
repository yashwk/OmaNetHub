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
    exitNodeHost: "",
    exitNodeIp: "",
    exitNodeId: "",
    peers: [],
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
    dataRx: "",
    dataTx: "",
    dataTodayRx: "",
    dataTodayTx: "",
    dataIface: "",
    dataSource: "",
    fwActive: false,
    fwRules: 0,
    fwRuleList: [],
    statusFresh: false,
    statusAt: 0,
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

test("parseStatus parses full output, deduplicates firewall rules, and sanitizes inputs", () => {
  const root = makeRoot();
  const raw = [
    "ts\t1\t2\t<script>laptop</script>\t100.64.0.1\tlinux",
    "exitnode\texit-box\t100.64.0.9\tnode1",
    'peer\t<img src="x">phone\t100.64.0.2\tAndroid\t1\tphone.ts.net.\t0\t1',
    "net\tCafe<WiFi>\twifi\t192.168.1.50\t82\t0\t192.168.1.1\t1\twlan0\t5180",
    "netdiag\t400 MBit/s\t2.1\t14.3\t-55",
    "netband\t5\tauto\t5",
    "netdns\tCloudflare",
    "data\t10.0MB\t2.0MB\t1.00GB\t200.0MB\twlan0",
    "fw\t1\t1",
    "fwrule\tallow\tudp\t53\t0.0.0.0/0\t<b>dns</b>",
    "fwrule\tallow\tudp\t53\t0.0.0.0/0\t<b>dns</b>",
  ].join("\n");

  Model.parseStatus(raw, root);

  assert.equal(root.tailscaleUp, true);
  assert.equal(root.tailscalePeers, 2);
  assert.equal(root.selfHost, "laptop");
  assert.equal(root.exitNodeHost, "exit-box");
  assert.equal(root.peers.length, 1);
  assert.equal(root.peers[0].host, "phone");
  assert.equal(root.polledSsid, "Cafe<WiFi>");
  assert.equal(root.polledIface, "wlan0");
  assert.equal(root.routerPing, "2.1");
  assert.equal(root.dataTodayRx, "1.00GB");
  assert.equal(root.dataSource, "both");
  assert.equal(root.fwActive, true);
  assert.equal(root.fwRuleList.length, 1);
  assert.equal(root.fwRuleList[0].src, "Anywhere");
  assert.equal(root.fwRuleList[0].comment, "dns");
  assert.ok(root.statusAt > 0);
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
    "ts\t1\t1\tlaptop\t100.64.0.1\tlinux",
  ].join("\n");

  Model.parseStatus(lightRaw, root);

  assert.equal(root.tailscaleUp, true);
  assert.equal(root.tailscalePeers, 1);
  assert.equal(root.selfHost, "laptop");
  assert.equal(root.peers.length, 1);
  assert.equal(root.fwActive, true);
  assert.equal(root.fwRules, 3);
  assert.equal(root.dataRx, "50.0MB");
  assert.equal(root.statusAt, 12345);
});

test("isWifiAuthError recognizes NM passphrase rejection messages", () => {
  assert.equal(Model.isWifiAuthError("Secrets were required, but not provided"), true);
  assert.equal(Model.isWifiAuthError("4-way handshake timeout"), true);
  assert.equal(Model.isWifiAuthError("Network not found"), false);
});
