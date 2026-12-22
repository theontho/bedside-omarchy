#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");

let code = fs.readFileSync(path.join(__dirname, "..", "app", "Model.js"), "utf8");
code = code.replace(/^\.pragma library\s*/, "");
const M = new Function(
  code +
    "; return { parseStatus, parseExport, parseSummary, parseTop, parsePorts, parseMarks, parseSensors, filterSensorGroups, formatSensorValue, parseFleet, parseConfigHosts, safeHostName, hostArgs, normalizeBarConfig, formatBarReadout, nextBarPreset, presetItems, barConfigIsIconOnly, barReadout, buildTooltip, sanitizeText, severityLevel, exportArgs, topArgs, portsArgs, marksArgs, summaryArgs, nextBarMode, formatMiB, formatKiBps, formatWatts, formatPowerSigned, formatTemp, formatFreq, formatUptime, formatRelativeTime };"
)();

// 1. Stable main host (Ryzen + NVIDIA + RAPL)
const mainStatus = M.parseStatus(JSON.stringify({
  running: true,
  answered: true,
  info: {
    host: "gpu-box",
    version: "0.4.3",
    os: "linux",
    cpu: "Ryzen 5 5600X 6-Core",
    cores: "12",
    "gpu.g0": "NVIDIA GeForce RTX 3090",
    "gpu_series.g0": "nvidia,g0.u,g0.mem,g0.memt,g0.pw,g0.t",
    "fs.root": "/",
    "fs.root.dev": "nvme0n1",
    "if.eth0": "ether",
    "addr.eth0": "10.0.0.5"
  }
}));
assert.strictEqual(mainStatus.running, true);
assert.strictEqual(mainStatus.gpus.length, 1);

const mainSnap = M.parseExport(JSON.stringify({
  host: "gpu-box",
  rows: [{
    unix: 1797916341,
    cpu: 45.2,
    "cpu.usr": 35,
    "cpu.sys": 10,
    "t.cpu": 71,
    "mem.total": 64200,
    "mem.used": 25700,
    "mem.app": 18000,
    "mem.wired": 2200,
    "mem.cache": 12000,
    "p.pkg": 76,
    "g0.u": 98,
    "g0.mem": 7680,
    "g0.memt": 24576,
    "g0.pw": 335,
    "g0.pl": 350,
    "g0.t": 70,
    "g0.fan": 65,
    "d.nvme0n1.r": 1500,
    "d.nvme0n1.w": 2000,
    "d.nvme0n1.rio": 120,
    "d.nvme0n1.wio": 80,
    "d.nvme0n1.await": 1.4,
    "fs.root.used": 100000,
    "fs.root.size": 500000,
    "n.eth0.rx": 3000,
    "n.eth0.tx": 100,
    "tcp.estab": 42
  }]
}), mainStatus);
assert.strictEqual(mainSnap.npu, null);
assert.strictEqual(mainSnap.power.watts, 411);
assert.strictEqual(mainSnap.power.charging, false);
assert.strictEqual(mainSnap.gpus[0].memUsed, 7680);
assert.strictEqual(mainSnap.disks[0].awaitMs, 1.4);
assert.strictEqual(mainSnap.tcp.estab, 42);
assert.strictEqual(mainSnap.diskReadHistory.length, 1);
assert.strictEqual(mainSnap.diskReadHistory[0].v, 1500);
assert.strictEqual(mainSnap.diskWriteHistory[0].v, 2000);
assert.strictEqual(mainSnap.netRxHistory[0].v, 3000);
assert.strictEqual(mainSnap.netTxHistory[0].v, 100);
assert.strictEqual(M.barReadout(mainSnap, "compact"), "45% 71°C");
assert.strictEqual(M.barReadout(mainSnap, "detailed"), "45% 25.1G 71°C 411W");

// 2. Snapdragon branch extensions + charging +W + zram ratio
const qcomStatus = M.parseStatus(JSON.stringify({
  running: true,
  answered: true,
  info: {
    host: "lin-zenbook",
    version: "0.4.3",
    build: "dev feat/linux-qualcomm-snapdragon",
    cpu: "Snapdragon X2 Elite",
    cores: "18",
    "cores.e": "6",
    "gpu.q0": "Qualcomm Adreno X2-90",
    "gpu_series.q0": "qualcomm,q0.u,q0.mem,q0.memt,,q0.t",
    npu: "Qualcomm Hexagon",
    qcom: "helper"
  }
}));
assert.strictEqual(qcomStatus.info.qcom, "helper");

const qcomSnap = M.parseExport(JSON.stringify({
  host: "lin-zenbook",
  rows: [{
    unix: 1797916341,
    cpu: 18,
    "cpu.e": 12,
    "cpu.p": 21,
    "c.0": 10,
    "c.6": 25,
    "t.cpu": 42,
    "mem.total": 16000,
    "mem.used": 6000,
    "zram.orig": 18,
    "zram.mem": 9,
    "q0.u": 14,
    "q0.sm": 550,
    "q0.t": 40,
    "q0.mem": 512,
    "q0.memt": 8000,
    "npu.u": 26,
    "t.npu": 41,
    "batt.w": 24.6,
    batt: 88,
    ac: 1,
    "wifi.rssi": -51,
    "wifi.rate": 576
  }]
}), qcomStatus);
assert.strictEqual(qcomSnap.cpu.cores[0].tier, "E");
assert.strictEqual(qcomSnap.cpu.cores[1].tier, "P");
assert.strictEqual(qcomSnap.memory.zramRatio, 2);
assert.strictEqual(qcomSnap.power.charging, true);
assert.strictEqual(M.formatPowerSigned(qcomSnap.power.watts, qcomSnap.power.charging), "+24.6W");
assert.strictEqual(M.barReadout(qcomSnap, "detailed"), "18% 5.9G 42°C +25W");

// 3. Config [hosts] parser & command-injection guard
const toml = `
[api]
auth = "required"

[hosts]
lin-zenbook = "100.125.150.5:7777"
gpu-box = { addr = "100.86.204.19:7777" }
nas = { addr = "100.109.19.22:7777" }
"bad;rm -rf /" = "1.2.3.4:7777"
# commented = "1.2.3.4:7777"

[budget]
total = "256M"
`;
const hosts = M.parseConfigHosts(toml, "lin-zenbook");
assert.deepStrictEqual(hosts, ["gpu-box", "nas"]);
assert.strictEqual(M.safeHostName("gpu-box"), "gpu-box");
assert.strictEqual(M.safeHostName("gpu;evil"), "");
assert.deepStrictEqual(M.hostArgs("nas"), ["--host", "nas"]);
assert.deepStrictEqual(M.hostArgs("nas;whoami"), []);

// 4. Top processes parser
const topParsed = M.parseTop(JSON.stringify({
  host: "lin-zenbook",
  snapshots: [{
    t: 1797919535,
    procs: [
      { pid: 1687, user: "mac", name: "Hyprland", cpu: 2.2, mem: 261095424, rd: 1024, wr: 0, gpu: 2.8, gpu_mem: 295698432 },
      { pid: 14585, user: "mac", name: "quickshell", cpu: 4.0, mem: 331350016, rd: 1024, wr: 4096, gpu: 0.2, gpu_mem: 155189248 }
    ]
  }]
}), "cpu");
assert.strictEqual(topParsed.procs.length, 2);
assert.strictEqual(topParsed.procs[0].gpu, 2.8);
assert.strictEqual(topParsed.procs[1].name, "quickshell");

// 5. Listening ports parser (dual-stack merge & sort)
const portsParsed = M.parsePorts(JSON.stringify({
  unreadable: 1,
  listening: [
    { proto: "tcp", addr: "0.0.0.0", port: 22, pid: null, name: "" },
    { proto: "tcp", addr: "::", port: 22, pid: null, name: "" },
    { proto: "tcp", addr: "127.0.0.1", port: 7777, pid: 100, name: "bedside" }
  ]
}));
assert.strictEqual(portsParsed.unique, 2);
assert.strictEqual(portsParsed.sockets[0].name, "bedside");
assert.strictEqual(portsParsed.sockets[1].addr, "*");

// 6. Marks parser
const marksParsed = M.parseMarks(JSON.stringify({
  marks: [
    { t: 100, end: null, kind: "boot", text: "Linux" },
    { t: 200, end: null, kind: "mark", text: "installed plugin" }
  ]
}));
assert.strictEqual(marksParsed.length, 2);
assert.strictEqual(marksParsed[0].kind, "mark");
assert.strictEqual(M.formatRelativeTime(100, 220), "2m");

// 7. Markup injection & newline preservation in tooltip sink
const evilStatus = M.parseStatus(JSON.stringify({
  running: true,
  answered: true,
  info: {
    host: '<img src="https://example.invalid/tracker">',
    cpu: "<b>Snapdragon</b> & Co"
  }
}));
const tooltip = M.buildTooltip(qcomSnap, evilStatus, "hint");
assert(!tooltip.includes("<img"), "must neutralize img tags");
assert(!tooltip.includes("<b>"), "must neutralize html tags");
assert(tooltip.includes("&lt;b&gt;Snapdragon&lt;/b&gt; &amp; Co"));
assert(tooltip.includes("\n"), "must preserve multiline tooltip formatting");

// 8. Sensors parser, filter, and value formatting
const sensorsParsed = M.parseSensors(JSON.stringify({
  ok: true,
  t: 1797920796,
  total: 3,
  groups: [
    {
      id: "cpu",
      title: "CPU",
      maxTemp: 43.2,
      readings: [
        { label: "P-core 9", unit: "C", num: 43.2, text: null, max: null }
      ]
    },
    {
      id: "frequency",
      title: "Core Clocks",
      maxTemp: null,
      readings: [
        { label: "P-core 9", unit: "MHz", num: 3628, text: null, max: null }
      ]
    },
    {
      id: "battery",
      title: "Battery",
      maxTemp: null,
      readings: [
        { label: "State", unit: "", num: null, text: "discharging", max: null }
      ]
    }
  ]
}));
assert.strictEqual(sensorsParsed.ok, true);
assert.strictEqual(sensorsParsed.groups.length, 3);
assert.strictEqual(M.filterSensorGroups(sensorsParsed, "all", "p-core").length, 2);
assert.strictEqual(M.filterSensorGroups(sensorsParsed, "cpu", "").length, 1);
assert.strictEqual(M.formatSensorValue(sensorsParsed.groups[0].readings[0]), "43.2°C");
assert.strictEqual(M.formatSensorValue(sensorsParsed.groups[1].readings[0]), "3.63 GHz");
assert.strictEqual(M.formatSensorValue(sensorsParsed.groups[2].readings[0]), "discharging");

// 9. Fleet parser and sorting
const fleetParsed = M.parseFleet(JSON.stringify({
  ok: true,
  onlineCount: 2,
  totalCount: 3,
  totalWatts: 128.2,
  hosts: [
    { key: "", displayName: "lin-zenbook", isLocal: true, online: true, cpu: 2, watts: 8.2, hotTemp: 40, memPct: 30 },
    { key: "gpu-box", displayName: "gpu-box", isLocal: false, online: true, cpu: 95, watts: 120, hotTemp: 64, memPct: 44 },
    { key: "dead-host", displayName: "dead-host", isLocal: false, online: false, error: "timeout" }
  ]
}), "power");
assert.strictEqual(fleetParsed.onlineCount, 2);
assert.strictEqual(fleetParsed.hosts[0].displayName, "gpu-box");
assert.strictEqual(fleetParsed.hosts[2].online, false);

// 10. Customizable top-bar presets, conditions, and styles
const smartCfg = M.normalizeBarConfig({});
assert.strictEqual(smartCfg.preset, "smart");
// Idle machine: only CPU + RAM show (GPU/VRAM/NPU/Temp stay hidden until active/warm)
const idleSnap = M.parseExport(JSON.stringify({
  host: "lin-zenbook",
  rows: [{
    unix: 1797916341, cpu: 4, "t.cpu": 38, "mem.total": 16000, "mem.used": 5120,
    "q0.u": 0, "q0.mem": 100, "q0.memt": 8000, "npu.u": 0, "batt.w": -8
  }]
}), qcomStatus);
assert.strictEqual(M.formatBarReadout(idleSnap, smartCfg), "4%  5.0G");

// Busy GPU + NPU + warm temp: GPU, VRAM, NPU, Temp auto-appear under "smart"
const busySnap = M.parseExport(JSON.stringify({
  host: "lin-zenbook",
  rows: [{
    unix: 1797916341, cpu: 55, "t.cpu": 72, "mem.total": 16000, "mem.used": 8192,
    "q0.u": 34, "q0.mem": 1536, "q0.memt": 8000, "npu.u": 26, "batt.w": 22
  }]
}), qcomStatus);
assert.strictEqual(M.formatBarReadout(busySnap, smartCfg), "55%  8.0G  󰢮 34% 1.5G  󰧑 26%  72°C");

// Tagged style & percentage memory format
const taggedCfg = M.normalizeBarConfig({ barPreset: "compute", barStyle: "tagged", memFormat: "pct" });
assert.strictEqual(M.formatBarReadout(idleSnap, taggedCfg), "C 4%  M 32%  G 0% 100M");

// Icon-only preset & right-click cycle
const iconCfg = M.normalizeBarConfig({ barPreset: "icon" });
assert.strictEqual(M.barConfigIsIconOnly(iconCfg), true);
assert.strictEqual(M.formatBarReadout(busySnap, iconCfg), "");
assert.strictEqual(M.nextBarPreset("smart"), "compute");
assert.strictEqual(M.nextBarPreset("icon"), "smart");

console.log("All mac.bedside Model.js tests passed!");
