"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "..");
const ACTION = path.join(ROOT, "action.sh");

function runAction(args, stdinText) {
  return spawnSync("bash", [ACTION, ...args], {
    input: stdinText,
    encoding: "utf8",
    env: { ...process.env, OMARCHY_LINK_DRY_RUN: "1" },
  });
}

test("action.sh fw-open validates port, proto, mode, source CIDR, and sanitizes comment", () => {
  const ok = runAction(["fw-open", "22", "tcp", "100.64.0.0/10", "limit", "ssh;tailnet"]);
  assert.equal(ok.status, 0);
  assert.match(ok.stdout, /DRY_RUN: ufw limit from 100\.64\.0\.0\/10 to any port 22 proto tcp comment sshtailnet/);

  const badPort = runAction(["fw-open", "70000", "tcp"]);
  assert.notEqual(badPort.status, 0);

  const badProto = runAction(["fw-open", "80", "icmp"]);
  assert.notEqual(badProto.status, 0);

  const badMode = runAction(["fw-open", "80", "tcp", "", "drop"]);
  assert.notEqual(badMode.status, 0);

  const badCidr = runAction(["fw-open", "80", "tcp", "1.2.3.4;id"]);
  assert.notEqual(badCidr.status, 0);
});

test("action.sh fw-close supports allow/limit and scoped sources", () => {
  const ok = runAction(["fw-close", "22", "tcp", "100.64.0.0/10", "limit"]);
  assert.equal(ok.status, 0);
  assert.match(ok.stdout, /DRY_RUN: ufw delete limit from 100\.64\.0\.0\/10 to any port 22 proto tcp/);
});

test("action.sh validates band, dns, data cap, and tailscale targets", () => {
  assert.equal(runAction(["set-band", "5"]).status, 0);
  assert.notEqual(runAction(["set-band", "9"]).status, 0);

  assert.equal(runAction(["set-dns", "AliDNS"]).status, 0);
  assert.notEqual(runAction(["set-dns", "BadDNS"]).status, 0);

  assert.equal(runAction(["set-data-cap", "1073741824"]).status, 0);
  assert.equal(runAction(["set-data-cap", "off"]).status, 0);
  assert.notEqual(runAction(["set-data-cap", "-5"]).status, 0);

  assert.equal(runAction(["ts-switch", "prof1"]).status, 0);
  assert.notEqual(runAction(["ts-switch", "-bad"]).status, 0);
  assert.notEqual(runAction(["ts-ssh", "host;ls"]).status, 0);
});

test("action.sh wifi-connect accepts enterprise identity and hidden flags without exposing secret", () => {
  const res = runAction(
    ["wifi-connect", "CorpNet", "--stdin", "--sec", "WPA2 802.1X", "--identity", "alice@corp", "--hidden"],
    "supersecret\n"
  );
  assert.equal(res.status, 0);
  assert.match(res.stdout, /hidden=1 identity=alice@corp has_pw=1/);
  assert.doesNotMatch(res.stdout, /supersecret/);
  assert.notEqual(runAction(["wifi-connect", "-bad-ssid"]).status, 0);
});
