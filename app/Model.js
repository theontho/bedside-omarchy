.pragma library

var BAR_PRESET_ORDER = ["smart", "compute", "full", "cpu-ram", "icon"]

var BAR_PRESETS = {
  "smart": {
    cpu: "always",
    mem: "always",
    gpu: "active",
    vram: "active",
    npu: "active",
    temp: "active",
    power: "off",
    disk: "off",
    net: "off"
  },
  "cpu-ram": {
    cpu: "always",
    mem: "always",
    gpu: "off",
    vram: "off",
    npu: "off",
    temp: "off",
    power: "off",
    disk: "off",
    net: "off"
  },
  "compute": {
    cpu: "always",
    mem: "always",
    gpu: "always",
    vram: "always",
    npu: "active",
    temp: "active",
    power: "off",
    disk: "off",
    net: "off"
  },
  "full": {
    cpu: "always",
    mem: "always",
    gpu: "always",
    vram: "active",
    npu: "active",
    temp: "always",
    power: "always",
    disk: "active",
    net: "active"
  },
  "icon": {
    cpu: "off",
    mem: "off",
    gpu: "off",
    vram: "off",
    npu: "off",
    temp: "off",
    power: "off",
    disk: "off",
    net: "off"
  }
}

var BAR_ITEM_KEYS = ["cpu", "mem", "gpu", "vram", "npu", "temp", "power", "disk", "net"]

function cloneItems(src) {
  var out = {}
  var base = BAR_PRESETS["smart"]
  for (var i = 0; i < BAR_ITEM_KEYS.length; i++) {
    var k = BAR_ITEM_KEYS[i]
    var v = src && src[k] ? String(src[k]) : base[k]
    out[k] = (v === "off" || v === "active" || v === "always") ? v : base[k]
  }
  return out
}

function normalizeBarConfig(settingsObj) {
  var s = (settingsObj && typeof settingsObj === "object") ? settingsObj : {}
  // Backwards-compat with earlier barMode setting if barPreset/barItems not yet saved
  var preset = typeof s.barPreset === "string" && (BAR_PRESETS[s.barPreset] || s.barPreset === "custom")
    ? s.barPreset
    : ""
  if (preset === "" && typeof s.barMode === "string") {
    if (s.barMode === "icon") preset = "icon"
    else if (s.barMode === "detailed") preset = "full"
    else if (s.barMode === "cpu") preset = "cpu-ram"
    else preset = "smart"
  }
  if (preset === "") preset = "smart"

  var items = (preset === "custom" && s.barItems && typeof s.barItems === "object")
    ? cloneItems(s.barItems)
    : (s.barItems && typeof s.barItems === "object" ? cloneItems(s.barItems) : cloneItems(BAR_PRESETS[preset] || BAR_PRESETS["smart"]))

  var style = (s.barStyle === "compact" || s.barStyle === "tagged" || s.barStyle === "icons") ? s.barStyle : "compact"
  var memFormat = (s.memFormat === "pct" || s.memFormat === "gib") ? s.memFormat : "gib"
  var pollMs = (s.pollMs === 1000 || s.pollMs === 3000 || s.pollMs === 5000) ? s.pollMs : 3000

  return {
    preset: preset,
    items: items,
    style: style,
    memFormat: memFormat,
    pollMs: pollMs
  }
}

function nextBarPreset(currentPreset) {
  var idx = BAR_PRESET_ORDER.indexOf(String(currentPreset || "smart"))
  if (idx < 0) return BAR_PRESET_ORDER[0]
  return BAR_PRESET_ORDER[(idx + 1) % BAR_PRESET_ORDER.length]
}

function presetItems(presetId) {
  return cloneItems(BAR_PRESETS[presetId] || BAR_PRESETS["smart"])
}

function barConfigIsIconOnly(cfg) {
  if (!cfg || !cfg.items) return false
  for (var i = 0; i < BAR_ITEM_KEYS.length; i++) {
    if (cfg.items[BAR_ITEM_KEYS[i]] !== "off") return false
  }
  return true
}

function shouldShowBarItem(key, mode, snapshot) {
  if (!snapshot || mode === "off") return false
  if (mode === "always") return true
  // Conditional "active" / "when busy" thresholds
  if (key === "cpu") return isNum(snapshot.cpu.total) && snapshot.cpu.total >= 25
  if (key === "mem") return isNum(snapshot.memory.pct) && snapshot.memory.pct >= 75
  if (key === "gpu") {
    var g0 = snapshot.gpus && snapshot.gpus.length > 0 ? snapshot.gpus[0] : null
    return !!(g0 && isNum(g0.usage) && g0.usage >= 5)
  }
  if (key === "vram") {
    var gv = snapshot.gpus && snapshot.gpus.length > 0 ? snapshot.gpus[0] : null
    if (!gv || !isNum(gv.memUsed) || gv.memUsed <= 0) return false
    var vramPct = (isNum(gv.memTotal) && gv.memTotal > 0) ? (gv.memUsed / gv.memTotal) * 100 : 0
    return (isNum(gv.usage) && gv.usage >= 5) || vramPct >= 25
  }
  if (key === "npu") return !!(snapshot.npu && isNum(snapshot.npu.usage) && snapshot.npu.usage >= 5)
  if (key === "temp") return isNum(snapshot.hotTemp) && snapshot.hotTemp >= 65
  if (key === "power") {
    if (!isNum(snapshot.power.watts)) return false
    return snapshot.power.onAc === false || snapshot.power.charging === true || snapshot.power.watts >= 35
  }
  if (key === "disk") return (snapshot.totalDiskR + snapshot.totalDiskW) >= 1024
  if (key === "net") return (snapshot.totalRx + snapshot.totalTx) >= 100
  return false
}

function formatCompactMiB(mib, formatNumber) {
  if (!isNum(mib)) return ""
  if (mib >= 1024) return fmtNum(mib / 1024, 1, formatNumber) + "G"
  return fmtNum(Math.round(mib), 0, formatNumber) + "M"
}

function formatCompactRate(kib, formatNumber) {
  if (!isNum(kib)) return ""
  if (kib >= 1048576) return fmtNum(kib / 1048576, 1, formatNumber) + "G/s"
  if (kib >= 1024) return fmtNum(kib / 1024, 1, formatNumber) + "M/s"
  return fmtNum(Math.round(kib), 0, formatNumber) + "K/s"
}

function formatBarReadout(snapshot, cfg, formatNumber) {
  if (!snapshot) return ""
  var c = cfg || normalizeBarConfig(null)
  var items = c.items || BAR_PRESETS["smart"]
  var style = c.style || "compact"
  var parts = []

  function tag(icon, letter, val) {
    if (style === "icons") return icon + " " + val
    if (style === "tagged") return letter + " " + val
    return val
  }

  // CPU
  if (shouldShowBarItem("cpu", items.cpu, snapshot) && isNum(snapshot.cpu.total)) {
    var cpuV = fmtNum(Math.round(snapshot.cpu.total), 0, formatNumber) + "%"
    parts.push(tag("󰻠", "C", cpuV))
  }

  // Memory
  if (shouldShowBarItem("mem", items.mem, snapshot)) {
    var memV = ""
    if (c.memFormat === "pct" && isNum(snapshot.memory.pct)) {
      memV = fmtNum(Math.round(snapshot.memory.pct), 0, formatNumber) + "%"
    } else if (isNum(snapshot.memory.used)) {
      memV = formatCompactMiB(snapshot.memory.used, formatNumber)
    } else if (isNum(snapshot.memory.pct)) {
      memV = fmtNum(Math.round(snapshot.memory.pct), 0, formatNumber) + "%"
    }
    if (memV !== "") parts.push(tag("󰍛", "M", memV))
  }

  // GPU & GPU VRAM (paired cleanly when both show)
  var g0 = (snapshot.gpus && snapshot.gpus.length > 0) ? snapshot.gpus[0] : null
  var showGpu = g0 !== null && shouldShowBarItem("gpu", items.gpu, snapshot) && isNum(g0.usage)
  var showVram = g0 !== null && shouldShowBarItem("vram", items.vram, snapshot) && isNum(g0.memUsed)
  if (showGpu || showVram) {
    var gpuBits = []
    if (showGpu) gpuBits.push(fmtNum(Math.round(g0.usage), 0, formatNumber) + "%")
    if (showVram) gpuBits.push(formatCompactMiB(g0.memUsed, formatNumber))
    var gCombined = gpuBits.join(" ")
    if (style === "icons") parts.push("󰢮 " + gCombined)
    else if (style === "tagged") parts.push("G " + gCombined)
    else parts.push("󰢮 " + gCombined)
  }

  // NPU
  if (snapshot.npu && shouldShowBarItem("npu", items.npu, snapshot) && isNum(snapshot.npu.usage)) {
    var npuV = fmtNum(Math.round(snapshot.npu.usage), 0, formatNumber) + "%"
    if (style === "tagged") parts.push("N " + npuV)
    else parts.push("󰧑 " + npuV)
  }

  // Thermal
  if (shouldShowBarItem("temp", items.temp, snapshot) && isNum(snapshot.hotTemp)) {
    var tmpV = formatTemp(snapshot.hotTemp, formatNumber)
    if (style === "icons") parts.push("󰔏 " + tmpV)
    else if (style === "tagged") parts.push("T " + tmpV)
    else parts.push(tmpV)
  }

  // Power
  if (shouldShowBarItem("power", items.power, snapshot) && isNum(snapshot.power.watts)) {
    var sign = snapshot.power.charging ? "+" : ""
    var pwV = sign + fmtNum(Math.round(Math.abs(snapshot.power.watts)), 0, formatNumber) + "W"
    if (style === "icons") parts.push((snapshot.power.charging ? "󰚥 " : "󱐋 ") + pwV)
    else if (style === "tagged") parts.push("P " + pwV)
    else parts.push(pwV)
  }

  // Disk I/O
  if (shouldShowBarItem("disk", items.disk, snapshot)) {
    var dV = formatCompactRate(snapshot.totalDiskR + snapshot.totalDiskW, formatNumber)
    if (style === "tagged") parts.push("D " + dV)
    else parts.push("󰋊 " + dV)
  }

  // Network
  if (shouldShowBarItem("net", items.net, snapshot)) {
    var nV = formatCompactRate(snapshot.totalRx + snapshot.totalTx, formatNumber)
    if (style === "tagged") parts.push("Net " + nV)
    else parts.push("󰛳 " + nV)
  }

  return parts.join("  ")
}

function nextBarMode(current) {
  return nextBarPreset(current)
}

var TIME_RANGES = [
  { id: "1m", since: "60s", step: "" },
  { id: "15m", since: "15m", step: "15s" },
  { id: "1h", since: "1h", step: "1m" },
  { id: "24h", since: "24h", step: "20m" }
]

var TOP_SORTS = ["cpu", "mem", "disk", "gpu"]

function sanitizeText(value, maxLen) {
  if (value === null || value === undefined) return ""
  var s = String(value).replace(/[\u0000-\u0009\u000B-\u001F\u007F]/g, " ")
  s = s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  var limit = maxLen || 160
  return s.length > limit ? s.slice(0, limit) : s
}

function plainClip(value, maxLen) {
  if (value === null || value === undefined) return ""
  var s = String(value).replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, " ").trim()
  var limit = maxLen || 160
  return s.length > limit ? s.slice(0, limit) : s
}

function isNum(v) {
  return typeof v === "number" && isFinite(v)
}

function numOrNull(v) {
  if (v === null || v === undefined || v === "") return null
  var n = Number(v)
  return isFinite(n) ? n : null
}

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v))
}

function safeHostName(name) {
  var s = String(name || "").trim()
  if (s === "" || s.length > 64) return ""
  return /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(s) ? s : ""
}

function hostArgs(hostName) {
  var h = safeHostName(hostName)
  return h !== "" ? ["--host", h] : []
}

function rangeConfig(rangeId) {
  for (var i = 0; i < TIME_RANGES.length; i++) {
    if (TIME_RANGES[i].id === rangeId) return TIME_RANGES[i]
  }
  return TIME_RANGES[0]
}

function exportArgs(rangeId, lightweight, hostName) {
  var args = ["export"].concat(hostArgs(hostName))
  if (lightweight) {
    return args.concat(["--since", "5s", "--metrics", "*", "--json"])
  }
  var cfg = rangeConfig(rangeId)
  args.push("--since")
  args.push(cfg.since)
  if (cfg.step !== "") {
    args.push("--step")
    args.push(cfg.step)
  }
  args.push("--metrics")
  args.push("*")
  args.push("--json")
  return args
}

function topArgs(sortKey, hostName) {
  var sort = TOP_SORTS.indexOf(String(sortKey || "cpu")) >= 0 ? String(sortKey) : "cpu"
  return ["top"].concat(hostArgs(hostName)).concat(["--since", "2m", "--sort", sort, "-n", "12", "--json"])
}

function portsArgs(hostName) {
  return ["ports"].concat(hostArgs(hostName)).concat(["--json"])
}

function marksArgs(hostName) {
  return ["marks"].concat(hostArgs(hostName)).concat(["--since", "7d", "--json"])
}

function summaryArgs(hostName) {
  return ["summary"].concat(hostArgs(hostName)).concat(["--since", "24h", "--json"])
}

function parseConfigHosts(tomlText, localHostName) {
  if (!tomlText || typeof tomlText !== "string") return []
  var lines = tomlText.split(/\r?\n/)
  var inHosts = false
  var seen = {}
  var out = []
  var localLower = String(localHostName || "").trim().toLowerCase()

  for (var i = 0; i < lines.length && out.length < 32; i++) {
    var line = lines[i].replace(/#.*$/, "").trim()
    if (line === "") continue
    if (line.charAt(0) === "[") {
      inHosts = (line === "[hosts]")
      continue
    }
    if (!inHosts) continue
    var eq = line.indexOf("=")
    if (eq <= 0) continue
    var key = line.slice(0, eq).trim().replace(/^["']|["']$/g, "")
    var clean = safeHostName(key)
    if (clean === "") continue
    if (localLower !== "" && clean.toLowerCase() === localLower) continue
    if (seen[clean]) continue
    seen[clean] = true
    out.push(clean)
  }
  return out
}

function parseStatus(raw) {
  if (!raw || typeof raw !== "string") {
    return { running: false, answered: false, error: "empty response", info: {}, gpus: [], filesystems: {}, smart: {}, ifaces: {}, storage: null }
  }
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return { running: false, answered: false, error: "invalid JSON", info: {}, gpus: [], filesystems: {}, smart: {}, ifaces: {}, storage: null }
  }
  if (!doc || typeof doc !== "object") {
    return { running: false, answered: false, error: "invalid status", info: {}, gpus: [], filesystems: {}, smart: {}, ifaces: {}, storage: null }
  }

  var info = (doc.info && typeof doc.info === "object") ? doc.info : {}
  var gpus = []
  var gpuMap = {}
  var filesystems = {}
  var smart = {}
  var ifaces = {}

  var keys = Object.keys(info)
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i]
    var v = plainClip(info[k], 160)
    if (k.indexOf("gpu.") === 0) {
      var prefix = k.slice(4)
      if (!gpuMap[prefix]) gpuMap[prefix] = { prefix: prefix, name: v, vendor: "other", series: {} }
      else gpuMap[prefix].name = v
    } else if (k.indexOf("gpu_series.") === 0) {
      var sp = k.slice(11)
      var parts = v.split(",")
      if (!gpuMap[sp]) gpuMap[sp] = { prefix: sp, name: sp.toUpperCase(), vendor: "other", series: {} }
      gpuMap[sp].vendor = parts[0] || "other"
      gpuMap[sp].series = {
        usage: parts[1] || "",
        memUsed: parts[2] || "",
        memTotal: parts[3] || "",
        power: parts[4] || "",
        temp: parts[5] || ""
      }
    } else if (k.indexOf("fs.") === 0) {
      var rest = k.slice(3)
      if (rest.length > 4 && rest.slice(-4) === ".dev") {
        var fsLabel = rest.slice(0, -4)
        if (!filesystems[fsLabel]) filesystems[fsLabel] = { label: fsLabel, mount: "", devs: "" }
        filesystems[fsLabel].devs = v
      } else {
        if (!filesystems[rest]) filesystems[rest] = { label: rest, mount: v, devs: "" }
        else filesystems[rest].mount = v
      }
    } else if (k.indexOf("smart.") === 0) {
      smart[k.slice(6)] = v
    } else if (k.indexOf("if.") === 0) {
      var ifn = k.slice(3)
      if (!ifaces[ifn]) ifaces[ifn] = { name: ifn, kind: v, addr: "" }
      else ifaces[ifn].kind = v
    } else if (k.indexOf("addr.") === 0) {
      var an = k.slice(5)
      if (!ifaces[an]) ifaces[an] = { name: an, kind: "", addr: v }
      else ifaces[an].addr = v
    }
  }

  var gpuPrefixes = Object.keys(gpuMap).sort()
  for (var g = 0; g < gpuPrefixes.length; g++) {
    gpus.push(gpuMap[gpuPrefixes[g]])
  }

  return {
    running: doc.running === true,
    answered: doc.answered === true,
    error: doc.error ? plainClip(doc.error, 160) : "",
    socket: plainClip(doc.socket || "", 160),
    info: {
      host: plainClip(info.host || "", 64),
      version: plainClip(info.version || "", 32),
      build: plainClip(info.build || "", 80),
      os: plainClip(info.os || "", 32),
      cpu: plainClip(info.cpu || "", 96),
      board: plainClip(info.board || "", 96),
      npu: plainClip(info.npu || "", 96),
      qcom: plainClip(info.qcom || "", 32),
      cores: numOrNull(info.cores) || 0,
      coresE: numOrNull(info["cores.e"]) || 0,
      coresP: numOrNull(info["cores.p"]) || 0,
      coresS: numOrNull(info["cores.s"]) || 0,
      boot: numOrNull(info.boot) || 0,
      homeFs: plainClip(info.home_fs || "", 32),
      currency: plainClip(info.currency || "$", 8),
      pricePerKwh: numOrNull(info.price_per_kwh)
    },
    gpus: gpus,
    filesystems: filesystems,
    smart: smart,
    ifaces: ifaces,
    storage: (doc.storage && typeof doc.storage === "object") ? {
      bytes: numOrNull(doc.storage.bytes) || 0,
      limitBytes: numOrNull(doc.storage.limit_bytes),
      limitAuto: doc.storage.limit_auto === true,
      steadyBytes: numOrNull(doc.storage.steady_bytes) || 0,
      tiers: Array.isArray(doc.storage.tiers) ? doc.storage.tiers.slice(0, 6) : []
    } : null
  }
}

function parseSummary(raw) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object") return null
  var e = doc.energy
  if (!e || typeof e !== "object") return null
  return {
    kwh: numOrNull(e.kwh),
    avgW: numOrNull(e.avg_w),
    cost: numOrNull(e.cost),
    currency: plainClip(e.currency || "$", 8),
    idleW: numOrNull(e.idle_w),
    idleCostYear: numOrNull(e.idle_cost_year),
    method: plainClip(e.method || "none", 24),
    coveredS: numOrNull(e.covered_s) || 0,
    coveragePct: numOrNull(doc.coverage_pct)
  }
}

function parseTop(raw, sortKey) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object" || !Array.isArray(doc.snapshots) || doc.snapshots.length === 0) {
    return { host: "", timestamp: 0, procs: [], maxVal: 1 }
  }
  var snap = doc.snapshots[doc.snapshots.length - 1]
  var rawProcs = (snap && Array.isArray(snap.procs)) ? snap.procs : []
  var list = []
  var key = String(sortKey || "cpu")
  var maxVal = 1

  for (var i = 0; i < rawProcs.length && list.length < 15; i++) {
    var p = rawProcs[i]
    if (!p || typeof p !== "object") continue
    var rd = numOrNull(p.rd) || 0
    var wr = numOrNull(p.wr) || 0
    var item = {
      pid: numOrNull(p.pid) || 0,
      user: plainClip(p.user || "", 32),
      name: plainClip(p.name || "?", 64),
      cpu: numOrNull(p.cpu),
      mem: numOrNull(p.mem),
      rd: numOrNull(p.rd),
      wr: numOrNull(p.wr),
      diskTotal: rd + wr,
      gpu: numOrNull(p.gpu),
      gpuMem: numOrNull(p.gpu_mem)
    }
    var metric = 0
    if (key === "mem") metric = item.mem || 0
    else if (key === "disk") metric = item.diskTotal
    else if (key === "gpu") metric = (item.gpu !== null ? item.gpu : 0)
    else metric = item.cpu || 0
    if (metric > maxVal) maxVal = metric
    list.push(item)
  }

  for (var j = 0; j < list.length; j++) {
    var it = list[j]
    var v = key === "mem" ? (it.mem || 0)
      : (key === "disk" ? it.diskTotal
      : (key === "gpu" ? (it.gpu || 0) : (it.cpu || 0)))
    it.barPct = key === "cpu" || key === "gpu"
      ? clamp(v, 0, 100)
      : clamp((v / maxVal) * 100, 0, 100)
  }

  return {
    host: plainClip(doc.host || "", 64),
    timestamp: numOrNull(snap.t) || 0,
    procs: list,
    maxVal: maxVal
  }
}

function parsePorts(raw) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object" || !Array.isArray(doc.listening)) return null

  var merged = {}
  var order = []
  for (var i = 0; i < doc.listening.length; i++) {
    var s = doc.listening[i]
    if (!s || typeof s !== "object") continue
    var proto = plainClip(s.proto || "tcp", 8).toLowerCase()
    var port = numOrNull(s.port)
    if (port === null) continue
    var name = plainClip(s.name || "", 48)
    var pid = numOrNull(s.pid)
    var addr = plainClip(s.addr || "", 64)
    var key = proto + ":" + port + ":" + (pid !== null ? pid : "") + ":" + name
    if (!merged[key]) {
      merged[key] = {
        proto: proto,
        port: port,
        addr: addr,
        pid: pid,
        name: name,
        args: plainClip(s.args || "", 120),
        named: name !== ""
      }
      order.push(key)
    } else {
      var prev = merged[key].addr
      if ((prev === "0.0.0.0" && addr === "::") || (prev === "::" && addr === "0.0.0.0")) {
        merged[key].addr = "*"
      }
    }
  }

  var list = []
  for (var j = 0; j < order.length; j++) list.push(merged[order[j]])
  list.sort(function(a, b) {
    if (a.named !== b.named) return a.named ? -1 : 1
    if (a.port !== b.port) return a.port - b.port
    return a.proto.localeCompare(b.proto)
  })

  return {
    total: doc.listening.length,
    unique: list.length,
    unreadable: numOrNull(doc.unreadable) || 0,
    sockets: list.slice(0, 40)
  }
}

function parseMarks(raw) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object" || !Array.isArray(doc.marks)) return null
  var out = []
  for (var i = doc.marks.length - 1; i >= 0 && out.length < 15; i--) {
    var m = doc.marks[i]
    if (!m || typeof m !== "object") continue
    out.push({
      t: numOrNull(m.t) || 0,
      end: numOrNull(m.end),
      kind: plainClip(m.kind || "mark", 24),
      text: plainClip(m.text || "", 160)
    })
  }
  return out
}

function parseSensors(raw) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object" || !Array.isArray(doc.groups)) return null
  var groups = []
  for (var i = 0; i < doc.groups.length && groups.length < 20; i++) {
    var g = doc.groups[i]
    if (!g || typeof g !== "object" || !Array.isArray(g.readings)) continue
    var readings = []
    for (var j = 0; j < g.readings.length && readings.length < 120; j++) {
      var r = g.readings[j]
      if (!r || typeof r !== "object") continue
      readings.push({
        label: plainClip(r.label || "", 96),
        unit: plainClip(r.unit || "", 16),
        num: numOrNull(r.num),
        text: r.text !== null && r.text !== undefined ? plainClip(r.text, 64) : "",
        max: numOrNull(r.max)
      })
    }
    if (readings.length === 0) continue
    groups.push({
      id: plainClip(g.id || "other", 24),
      title: plainClip(g.title || g.id || "Other", 40),
      count: readings.length,
      maxTemp: numOrNull(g.maxTemp),
      readings: readings
    })
  }
  return {
    ok: doc.ok === true,
    error: doc.error ? plainClip(doc.error, 160) : "",
    t: numOrNull(doc.t) || 0,
    total: numOrNull(doc.total) || 0,
    groups: groups
  }
}

function filterSensorGroups(sensorsData, selectedGroup, query) {
  if (!sensorsData || !Array.isArray(sensorsData.groups)) return []
  var grp = String(selectedGroup || "all")
  var q = String(query || "").trim().toLowerCase()
  var out = []
  for (var i = 0; i < sensorsData.groups.length; i++) {
    var g = sensorsData.groups[i]
    if (grp !== "all" && g.id !== grp) continue
    if (q === "") {
      out.push(g)
      continue
    }
    var matched = []
    var gMatch = g.title.toLowerCase().indexOf(q) !== -1 || g.id.toLowerCase().indexOf(q) !== -1
    for (var j = 0; j < g.readings.length; j++) {
      var r = g.readings[j]
      if (gMatch || r.label.toLowerCase().indexOf(q) !== -1 || r.text.toLowerCase().indexOf(q) !== -1) {
        matched.push(r)
      }
    }
    if (matched.length > 0) {
      out.push({ id: g.id, title: g.title, count: matched.length, maxTemp: g.maxTemp, readings: matched })
    }
  }
  return out
}

function formatSensorValue(reading, formatNumber) {
  if (!reading) return "—"
  if (reading.num === null || reading.num === undefined) {
    return reading.text !== "" ? reading.text : "—"
  }
  var n = reading.num
  var u = reading.unit
  if (u === "C") return fmtNum(n, 1, formatNumber) + "°C"
  if (u === "MHz") return formatFreq(n, formatNumber)
  if (u === "%") return fmtNum(n, n > 0 && n < 10 ? 1 : 0, formatNumber) + "%"
  if (u === "W") {
    var sign = n > 0.2 ? "+" : (n < -0.2 ? "−" : "")
    return sign + fmtNum(Math.abs(n), Math.abs(n) < 100 ? 1 : 0, formatNumber) + " W"
  }
  if (u === "V") return fmtNum(n, 2, formatNumber) + " V"
  if (u === "A") return fmtNum(n, 2, formatNumber) + " A"
  if (u === "rpm" || u === "RPM") return fmtNum(Math.round(n), 0, formatNumber) + " RPM"
  if (u === "min") return formatMinutes(n, formatNumber) || "0m"
  if (u === "cycles") return fmtNum(Math.round(n), 0, formatNumber)
  if (u !== "") return fmtNum(n, Math.abs(n - Math.round(n)) > 0.05 ? 1 : 0, formatNumber) + " " + u
  return fmtNum(n, Math.abs(n - Math.round(n)) > 0.05 ? 1 : 0, formatNumber)
}

function parseFleet(raw, sortBy) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object" || !Array.isArray(doc.hosts)) return null
  var hosts = []
  for (var i = 0; i < doc.hosts.length && hosts.length < 32; i++) {
    var h = doc.hosts[i]
    if (!h || typeof h !== "object") continue
    hosts.push({
      key: safeHostName(h.key || ""),
      displayName: plainClip(h.displayName || h.host || "host", 64),
      host: plainClip(h.host || "", 64),
      isLocal: h.isLocal === true,
      online: h.online === true,
      error: plainClip(h.error || "", 96),
      cpu: numOrNull(h.cpu),
      temp: numOrNull(h.temp),
      hotTemp: numOrNull(h.hotTemp),
      load1: numOrNull(h.load1),
      cores: numOrNull(h.cores) || 0,
      memUsed: numOrNull(h.memUsed),
      memTotal: numOrNull(h.memTotal),
      memPct: numOrNull(h.memPct),
      gpuUsage: numOrNull(h.gpuUsage),
      gpuTemp: numOrNull(h.gpuTemp),
      gpuPower: numOrNull(h.gpuPower),
      npuUsage: numOrNull(h.npuUsage),
      npuTemp: numOrNull(h.npuTemp),
      watts: numOrNull(h.watts),
      charging: h.charging === true,
      battPct: numOrNull(h.battPct),
      onAc: h.onAc === true ? true : (h.onAc === false ? false : null),
      diskR: numOrNull(h.diskR) || 0,
      diskW: numOrNull(h.diskW) || 0,
      netRx: numOrNull(h.netRx) || 0,
      netTx: numOrNull(h.netTx) || 0
    })
  }
  var key = String(sortBy || "default")
  if (key !== "default") {
    hosts.sort(function(a, b) {
      if (a.online !== b.online) return a.online ? -1 : 1
      if (key === "cpu") return (b.cpu || -1) - (a.cpu || -1)
      if (key === "power") return (b.watts || -1) - (a.watts || -1)
      if (key === "temp") return (b.hotTemp || -1) - (a.hotTemp || -1)
      if (key === "mem") return (b.memPct || -1) - (a.memPct || -1)
      return 0
    })
  }
  return {
    ok: doc.ok === true,
    onlineCount: numOrNull(doc.onlineCount) || 0,
    totalCount: numOrNull(doc.totalCount) || hosts.length,
    totalWatts: numOrNull(doc.totalWatts),
    hosts: hosts
  }
}

function pickLatest(rows, key) {
  for (var i = rows.length - 1; i >= 0; i--) {
    var r = rows[i]
    if (r && r[key] !== null && r[key] !== undefined) {
      var n = Number(r[key])
      if (isFinite(n)) return n
    }
  }
  return null
}

function extractSumHistory(rows, keys) {
  if (!Array.isArray(keys) || keys.length === 0) return []
  var out = []
  var lastPerKey = {}
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i]
    if (!r) continue
    var sum = 0
    var any = false
    for (var k = 0; k < keys.length; k++) {
      var key = keys[k]
      var v = numOrNull(r[key])
      if (v !== null) lastPerKey[key] = v
      if (lastPerKey[key] !== undefined) {
        sum += lastPerKey[key]
        any = true
      }
    }
    if (any) out.push({ t: numOrNull(r.unix) || 0, v: sum })
  }
  return out
}

function extractSeriesHistory(rows, key, absVal) {
  var out = []
  var last = null
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i]
    if (!r) continue
    var v = numOrNull(r[key])
    if (v !== null) {
      if (absVal) v = Math.abs(v)
      last = v
    }
    if (last !== null) {
      out.push({ t: numOrNull(r.unix) || 0, v: last })
    }
  }
  return out
}

function coreTierLabel(idx, totalCores, coresE, coresP, coresS) {
  if (coresE <= 0 && coresP <= 0 && coresS <= 0) return ""
  if (coresE > 0 && idx < coresE) return "E"
  if (coresS > 0 && idx >= totalCores - coresS) return "S"
  return "P"
}

function vendorDisplayName(vendor, prefix) {
  if (vendor === "nvidia") return "NVIDIA"
  if (vendor === "amd") return "AMD"
  if (vendor === "intel") return "Intel"
  if (vendor === "apple") return "Apple"
  if (vendor === "broadcom") return "Broadcom"
  if (vendor === "qualcomm") return "Qualcomm"
  if (prefix && prefix.charAt(0) === "g") return "NVIDIA"
  if (prefix && prefix.charAt(0) === "a") return "AMD"
  if (prefix && prefix.charAt(0) === "i") return "Intel"
  if (prefix && prefix.charAt(0) === "q") return "Qualcomm"
  if (prefix && prefix.charAt(0) === "m") return "Apple"
  if (prefix && prefix.charAt(0) === "v") return "Broadcom"
  return "GPU"
}

function parseExport(raw, statusData) {
  if (!raw || typeof raw !== "string") return null
  var doc
  try {
    doc = JSON.parse(raw)
  } catch (e) {
    return null
  }
  if (!doc || typeof doc !== "object" || !Array.isArray(doc.rows) || doc.rows.length === 0) return null

  var rows = doc.rows.length > 240 ? doc.rows.slice(doc.rows.length - 240) : doc.rows
  var seriesList = Array.isArray(doc.series) ? doc.series : []
  var seriesSet = {}
  for (var s = 0; s < seriesList.length; s++) {
    if (seriesList[s] && seriesList[s].name) seriesSet[seriesList[s].name] = true
  }
  var lastRow = rows[rows.length - 1] || {}
  var lastKeys = Object.keys(lastRow)
  for (var lk = 0; lk < lastKeys.length; lk++) {
    if (lastKeys[lk] !== "time" && lastKeys[lk] !== "unix") seriesSet[lastKeys[lk]] = true
  }
  var allKeys = Object.keys(seriesSet)

  var st = statusData || { info: {}, gpus: [], filesystems: {}, smart: {}, ifaces: {} }
  var info = st.info || {}

  // ---- CPU ----
  var cpuTotal = pickLatest(rows, "cpu")
  var cpuHistory = extractSeriesHistory(rows, "cpu", false)

  var coreMap = {}
  for (var ci = 0; ci < allKeys.length; ci++) {
    var ck = allKeys[ci]
    var cm = ck.match(/^c\.(\d+)$/)
    if (cm) {
      var idx = parseInt(cm[1], 10)
      if (idx >= 0 && idx < 256) {
        if (!coreMap[idx]) coreMap[idx] = { index: idx, usage: null, temp: null }
        coreMap[idx].usage = pickLatest(rows, ck)
      }
    } else {
      var tm = ck.match(/^t\.c\.(\d+)$/)
      if (tm) {
        var tidx = parseInt(tm[1], 10)
        if (tidx >= 0 && tidx < 256) {
          if (!coreMap[tidx]) coreMap[tidx] = { index: tidx, usage: null, temp: null }
          coreMap[tidx].temp = pickLatest(rows, ck)
        }
      }
    }
  }
  var coreIndices = Object.keys(coreMap).map(function(x) { return parseInt(x, 10) }).sort(function(a, b) { return a - b })
  var totalCores = info.cores > 0 ? info.cores : coreIndices.length
  var cores = []
  for (var c = 0; c < coreIndices.length; c++) {
    var entry = coreMap[coreIndices[c]]
    entry.tier = coreTierLabel(entry.index, totalCores, info.coresE || 0, info.coresP || 0, info.coresS || 0)
    cores.push(entry)
  }

  var cpu = {
    total: cpuTotal,
    usr: pickLatest(rows, "cpu.usr"),
    sys: pickLatest(rows, "cpu.sys"),
    iow: pickLatest(rows, "cpu.iow"),
    nice: pickLatest(rows, "cpu.nice"),
    max: pickLatest(rows, "cpu.max"),
    nbusy: pickLatest(rows, "cpu.nbusy"),
    mhz: pickLatest(rows, "cpu.mhz"),
    temp: pickLatest(rows, "t.cpu"),
    load1: pickLatest(rows, "load1"),
    load5: pickLatest(rows, "load5"),
    load15: pickLatest(rows, "load15"),
    procsRun: pickLatest(rows, "procs.run"),
    procsBlk: pickLatest(rows, "procs.blk"),
    psiCpu: pickLatest(rows, "psi.cpu"),
    psiMem: pickLatest(rows, "psi.mem"),
    psiIo: pickLatest(rows, "psi.io"),
    stallMem: pickLatest(rows, "stall.mem"),
    stallIo: pickLatest(rows, "stall.io"),
    tierE: pickLatest(rows, "cpu.e"),
    tierP: pickLatest(rows, "cpu.p"),
    tierS: pickLatest(rows, "cpu.s"),
    cores: cores,
    coreCount: totalCores,
    history: cpuHistory
  }

  // ---- Memory ----
  var memTotal = pickLatest(rows, "mem.total")
  var memUsed = pickLatest(rows, "mem.used")
  var memAvail = pickLatest(rows, "mem.avail")
  if (memUsed === null && memTotal !== null && memAvail !== null) {
    memUsed = Math.max(0, memTotal - memAvail)
  }
  var memPct = (memTotal && memTotal > 0 && memUsed !== null) ? clamp((memUsed / memTotal) * 100, 0, 100) : null
  var memHistory = []
  if (memTotal && memTotal > 0) {
    var lastMem = null
    for (var mi = 0; mi < rows.length; mi++) {
      var mr = rows[mi]
      var mu = numOrNull(mr["mem.used"])
      var ma = numOrNull(mr["mem.avail"])
      if (mu === null && ma !== null) mu = Math.max(0, memTotal - ma)
      if (mu !== null) lastMem = clamp((mu / memTotal) * 100, 0, 100)
      if (lastMem !== null) memHistory.push({ t: numOrNull(mr.unix) || 0, v: lastMem })
    }
  }
  var zramOrig = pickLatest(rows, "zram.orig")
  var zramMem = pickLatest(rows, "zram.mem")
  var zramRatio = (zramOrig !== null && zramMem !== null && zramMem > 0.5) ? (zramOrig / zramMem) : null

  var memory = {
    total: memTotal,
    used: memUsed,
    avail: memAvail,
    app: pickLatest(rows, "mem.app"),
    wired: pickLatest(rows, "mem.wired"),
    cache: pickLatest(rows, "mem.cache"),
    free: pickLatest(rows, "mem.free"),
    pct: memPct,
    pressPct: pickLatest(rows, "mem.press.pct"),
    swapUsed: pickLatest(rows, "swap.used"),
    swapTotal: pickLatest(rows, "swap.total"),
    zramOrig: zramOrig,
    zramMem: zramMem,
    zramRatio: zramRatio,
    history: memHistory
  }

  // ---- GPUs ----
  var gpuDefs = {}
  var statusGpus = Array.isArray(st.gpus) ? st.gpus : []
  for (var sg = 0; sg < statusGpus.length; sg++) {
    var gd = statusGpus[sg]
    gpuDefs[gd.prefix] = {
      prefix: gd.prefix,
      name: gd.name || gd.prefix.toUpperCase(),
      vendor: gd.vendor || "other",
      series: gd.series || {}
    }
  }
  for (var gk = 0; gk < allKeys.length; gk++) {
    var gm = allKeys[gk].match(/^([gaiqmv]\d+)\.(u|t|sm|clk|mem|vram|pw)$/)
    if (gm) {
      var gp = gm[1]
      if (!gpuDefs[gp]) {
        gpuDefs[gp] = { prefix: gp, name: vendorDisplayName("", gp) + " GPU", vendor: "", series: {} }
      }
    }
  }
  var gpuKeys = Object.keys(gpuDefs).sort()
  var gpus = []
  var totalGpuPower = 0
  var hasGpuPower = false
  for (var gi = 0; gi < gpuKeys.length; gi++) {
    var gdef = gpuDefs[gpuKeys[gi]]
    var pfx = gdef.prefix
    var ser = gdef.series || {}
    var uKey = ser.usage || (pfx + ".u")
    var tKey = ser.temp || (pfx + ".t")
    var memKey = ser.memUsed || (seriesSet[pfx + ".vram"] ? pfx + ".vram" : pfx + ".mem")
    var memTKey = ser.memTotal || (seriesSet[pfx + ".vramt"] ? pfx + ".vramt" : pfx + ".memt")
    var pwKey = ser.power || (pfx + ".pw")
    var clkKey = seriesSet[pfx + ".sm"] ? (pfx + ".sm") : (pfx + ".clk")

    var gUsage = pickLatest(rows, uKey)
    var gTemp = pickLatest(rows, tKey)
    var gMem = pickLatest(rows, memKey)
    var gMemT = pickLatest(rows, memTKey)
    var gPw = pickLatest(rows, pwKey)
    var gPl = pickLatest(rows, pfx + ".pl")
    var gClk = pickLatest(rows, clkKey)
    var gFan = pickLatest(rows, pfx + ".fan")

    if (gPw !== null) {
      totalGpuPower += gPw
      hasGpuPower = true
    }

    gpus.push({
      prefix: pfx,
      name: gdef.name,
      vendor: vendorDisplayName(gdef.vendor, pfx),
      usage: gUsage,
      temp: gTemp,
      memUsed: gMem,
      memTotal: gMemT,
      power: gPw,
      powerLimit: gPl,
      clockMhz: gClk,
      fanPct: gFan,
      history: extractSeriesHistory(rows, uKey, false)
    })
  }

  // ---- NPU ----
  var npuUsage = pickLatest(rows, "npu.u")
  var npuTemp = pickLatest(rows, "t.npu")
  var npuMem = pickLatest(rows, "npu.mem")
  var npuMemT = pickLatest(rows, "npu.memt")
  var npuPower = pickLatest(rows, "p.npu")
  var hasNpu = Boolean(info.npu) || npuUsage !== null || npuTemp !== null || npuMem !== null || npuPower !== null
  var npu = hasNpu ? {
    name: info.npu || "NPU",
    usage: npuUsage,
    temp: npuTemp,
    memUsed: npuMem,
    memTotal: npuMemT,
    power: npuPower,
    history: extractSeriesHistory(rows, "npu.u", false)
  } : null

  // ---- Power & Battery ----
  var pSys = pickLatest(rows, "p.sys")
  var pModule = pickLatest(rows, "p.module")
  var pPsys = pickLatest(rows, "p.psys")
  var pPkg = pickLatest(rows, "p.pkg")
  var pCore = pickLatest(rows, "p.core")
  var pDram = pickLatest(rows, "p.dram")
  var pGpu = pickLatest(rows, "p.gpu")
  var pAne = pickLatest(rows, "p.ane")
  var pIn = pickLatest(rows, "p.in")
  var battW = pickLatest(rows, "batt.w")
  var battPct = pickLatest(rows, "batt")
  var acVal = pickLatest(rows, "ac")
  var battMin = pickLatest(rows, "batt.min")

  var charging = (battW !== null && battW > 0.2)
  var headlineWatts = null
  var powerSource = ""
  var powerHistKey = ""
  var powerHistAbs = false
  if (pSys !== null) {
    headlineWatts = pSys; powerSource = "system"; powerHistKey = "p.sys"
  } else if (pModule !== null) {
    headlineWatts = pModule; powerSource = "module"; powerHistKey = "p.module"
  } else if (pPsys !== null) {
    headlineWatts = pPsys; powerSource = "platform"; powerHistKey = "p.psys"
  } else if (pPkg !== null && hasGpuPower) {
    headlineWatts = pPkg + totalGpuPower; powerSource = "cpu+gpu"; powerHistKey = "p.pkg"
  } else if (pPkg !== null) {
    headlineWatts = pPkg; powerSource = "cpu"; powerHistKey = "p.pkg"
  } else if (battW !== null) {
    headlineWatts = Math.abs(battW); powerSource = charging ? "charging" : "battery"; powerHistKey = "batt.w"; powerHistAbs = true
  } else if (hasGpuPower) {
    headlineWatts = totalGpuPower; powerSource = "gpu"
  }

  var rails = []
  if (pPkg !== null) rails.push({ label: "CPU", watts: pPkg })
  if (pCore !== null && pPkg === null) rails.push({ label: "Core", watts: pCore })
  if (pDram !== null) rails.push({ label: "DRAM", watts: pDram })
  if (pGpu !== null) rails.push({ label: "GPU", watts: pGpu })
  else if (hasGpuPower) rails.push({ label: "GPU", watts: totalGpuPower })
  if (pAne !== null) rails.push({ label: "ANE", watts: pAne })
  if (pIn !== null) rails.push({ label: "Adapter", watts: pIn })

  var power = {
    watts: headlineWatts,
    charging: charging,
    source: powerSource,
    battW: battW,
    battPct: battPct,
    onAc: acVal !== null ? acVal >= 0.5 : null,
    battMin: battMin,
    rails: rails,
    history: powerHistKey !== "" ? extractSeriesHistory(rows, powerHistKey, powerHistAbs) : []
  }

  // ---- Thermals & Fans ----
  var thermals = []
  var fans = []
  var hotTemp = cpu.temp
  if (cpu.temp !== null) thermals.push({ label: "CPU", temp: cpu.temp })
  var boardTemp = pickLatest(rows, "t.board")
  if (boardTemp !== null) {
    thermals.push({ label: "Board", temp: boardTemp })
    if (hotTemp === null || boardTemp > hotTemp) hotTemp = boardTemp
  }
  for (var tg = 0; tg < gpus.length; tg++) {
    if (gpus[tg].temp !== null) {
      thermals.push({ label: gpus.length > 1 ? ("GPU " + tg) : "GPU", temp: gpus[tg].temp })
      if (hotTemp === null || gpus[tg].temp > hotTemp) hotTemp = gpus[tg].temp
    }
  }
  if (npu && npu.temp !== null) {
    thermals.push({ label: "NPU", temp: npu.temp })
    if (hotTemp === null || npu.temp > hotTemp) hotTemp = npu.temp
  }
  for (var tk = 0; tk < allKeys.length; tk++) {
    var key = allKeys[tk]
    if (key.indexOf("t.") === 0 && key !== "t.cpu" && key !== "t.board" && key !== "t.npu" && key.indexOf("t.c.") !== 0) {
      var tv = pickLatest(rows, key)
      if (tv !== null) thermals.push({ label: key.slice(2).toUpperCase(), temp: tv })
    } else if (key.indexOf("fan.") === 0) {
      var fv = pickLatest(rows, key)
      if (fv !== null) fans.push({ label: "Fan " + key.slice(4), rpm: fv })
    }
  }

  // ---- Block Devices & SMART ----
  var diskMap = {}
  var smartMap = {}
  for (var dk = 0; dk < allKeys.length; dk++) {
    var dkey = allKeys[dk]
    var dm = dkey.match(/^d\.([^.]+)\.(r|w|u|rio|wio|await|health|wear|spare|err)$/)
    if (!dm) continue
    var dev = dm[1]
    var field = dm[2]
    var dv = pickLatest(rows, dkey)
    if (field === "health" || field === "wear" || field === "spare" || field === "err") {
      if (!smartMap[dev]) smartMap[dev] = { dev: dev, health: null, wear: null, spare: null, err: null }
      smartMap[dev][field] = dv
    } else {
      if (!diskMap[dev]) diskMap[dev] = { dev: dev, r: null, w: null, u: null, rio: null, wio: null, await: null }
      diskMap[dev][field] = dv
    }
  }
  var disks = []
  var totalDiskR = 0
  var totalDiskW = 0
  var maxDiskAwait = null
  var diskReadKeys = []
  var diskWriteKeys = []
  var diskNames = Object.keys(diskMap).sort()
  for (var di = 0; di < diskNames.length; di++) {
    var d = diskMap[diskNames[di]]
    if (d.r === null && d.w === null && d.u === null) continue
    totalDiskR += (d.r || 0)
    totalDiskW += (d.w || 0)
    diskReadKeys.push("d." + d.dev + ".r")
    diskWriteKeys.push("d." + d.dev + ".w")
    if (d.await !== null && (maxDiskAwait === null || d.await > maxDiskAwait)) maxDiskAwait = d.await
    var sm = smartMap[d.dev] || null
    if (!sm) {
      var smKeys = Object.keys(smartMap)
      for (var sk = 0; sk < smKeys.length; sk++) {
        if (d.dev.indexOf(smKeys[sk]) === 0) { sm = smartMap[smKeys[sk]]; break }
      }
    }
    var statusSmart = st.smart ? (st.smart[d.dev] || (sm ? st.smart[sm.dev] : "")) : ""
    disks.push({
      dev: d.dev,
      readKib: d.r || 0,
      writeKib: d.w || 0,
      utilPct: d.u,
      rio: d.rio,
      wio: d.wio,
      awaitMs: d.await,
      health: sm ? sm.health : null,
      wear: sm ? sm.wear : null,
      spare: sm ? sm.spare : null,
      err: sm ? sm.err : null,
      smartStatus: statusSmart || ""
    })
  }

  // ---- Filesystems ----
  var fsMap = {}
  for (var fk = 0; fk < allKeys.length; fk++) {
    var fkey = allKeys[fk]
    var fm = fkey.match(/^fs\.(.+)\.(used|size|avail)$/)
    if (!fm) continue
    var flabel = fm[1]
    var ffield = fm[2]
    if (!fsMap[flabel]) fsMap[flabel] = { label: flabel, used: null, size: null, avail: null }
    fsMap[flabel][ffield] = pickLatest(rows, fkey)
  }
  var filesystems = []
  var fsLabels = Object.keys(fsMap).sort()
  for (var fi = 0; fi < fsLabels.length; fi++) {
    var fs = fsMap[fsLabels[fi]]
    if (fs.size === null || fs.size <= 0) continue
    var meta = (st.filesystems && st.filesystems[fs.label]) ? st.filesystems[fs.label] : null
    var used = fs.used !== null ? fs.used : (fs.avail !== null ? Math.max(0, fs.size - fs.avail) : 0)
    filesystems.push({
      label: fs.label,
      mount: meta && meta.mount ? meta.mount : fs.label,
      devs: meta && meta.devs ? meta.devs : "",
      usedMiB: used,
      sizeMiB: fs.size,
      availMiB: fs.avail !== null ? fs.avail : Math.max(0, fs.size - used),
      pct: clamp((used / fs.size) * 100, 0, 100)
    })
  }
  filesystems.sort(function(a, b) {
    if (a.mount === "/") return -1
    if (b.mount === "/") return 1
    return a.mount.localeCompare(b.mount)
  })

  // ---- Network ----
  var netMap = {}
  for (var nk = 0; nk < allKeys.length; nk++) {
    var nkey = allKeys[nk]
    var nm = nkey.match(/^n\.([^.]+)\.(rx|tx|rxtot|txtot)$/)
    if (!nm) continue
    var nname = nm[1]
    var nfield = nm[2]
    if (!netMap[nname]) netMap[nname] = { name: nname, rx: null, tx: null, rxtot: null, txtot: null }
    netMap[nname][nfield] = pickLatest(rows, nkey)
  }
  var netNames = Object.keys(netMap).sort()
  var interfaces = []
  var totalRx = 0
  var totalTx = 0
  var netRxKeys = []
  var netTxKeys = []
  for (var ni = 0; ni < netNames.length; ni++) {
    var net = netMap[netNames[ni]]
    if (net.rx === null && net.tx === null) continue
    var imeta = (st.ifaces && st.ifaces[net.name]) ? st.ifaces[net.name] : null
    var kind = imeta ? imeta.kind : ""
    var isVirtual = (kind === "tailscale" || kind === "vpn" || net.name.indexOf("tailscale") === 0 || net.name.indexOf("wg") === 0)
    if (!isVirtual) {
      totalRx += (net.rx || 0)
      totalTx += (net.tx || 0)
      netRxKeys.push("n." + net.name + ".rx")
      netTxKeys.push("n." + net.name + ".tx")
    }
    interfaces.push({
      name: net.name,
      kind: kind,
      addr: imeta ? imeta.addr : "",
      isVirtual: isVirtual,
      rxKib: net.rx || 0,
      txKib: net.tx || 0,
      rxTotMiB: net.rxtot,
      txTotMiB: net.txtot
    })
  }
  interfaces.sort(function(a, b) {
    if (a.isVirtual !== b.isVirtual) return a.isVirtual ? 1 : -1
    return (b.rxKib + b.txKib) - (a.rxKib + a.txKib)
  })

  var wifi = {
    rssi: pickLatest(rows, "wifi.rssi"),
    rate: pickLatest(rows, "wifi.rate"),
    noise: pickLatest(rows, "wifi.noise")
  }

  var tcp = {
    estab: pickLatest(rows, "tcp.estab"),
    retrans: pickLatest(rows, "tcp.retrans"),
    active: pickLatest(rows, "tcp.active"),
    passive: pickLatest(rows, "tcp.passive")
  }

  return {
    host: plainClip(doc.host || info.host || "", 64),
    timestamp: numOrNull(lastRow.unix) || Math.floor(Date.now() / 1000),
    cpu: cpu,
    memory: memory,
    gpus: gpus,
    npu: npu,
    power: power,
    thermals: thermals,
    fans: fans,
    hotTemp: hotTemp,
    disks: disks,
    totalDiskR: totalDiskR,
    totalDiskW: totalDiskW,
    maxDiskAwait: maxDiskAwait,
    diskReadHistory: extractSumHistory(rows, diskReadKeys),
    diskWriteHistory: extractSumHistory(rows, diskWriteKeys),
    filesystems: filesystems,
    interfaces: interfaces,
    totalRx: totalRx,
    totalTx: totalTx,
    netRxHistory: extractSumHistory(rows, netRxKeys),
    netTxHistory: extractSumHistory(rows, netTxKeys),
    wifi: wifi,
    tcp: tcp
  }
}

// ---- Formatting helpers ----

function fmtNum(n, decimals, formatNumber) {
  if (!isNum(n)) return "—"
  if (typeof formatNumber === "function") {
    return formatNumber(n, decimals || 0)
  }
  return decimals > 0 ? n.toFixed(decimals) : String(Math.round(n))
}

function formatPct(n, formatNumber) {
  if (!isNum(n)) return "—"
  var d = n > 0 && n < 10 ? 1 : 0
  return fmtNum(n, d, formatNumber) + "%"
}

function formatTemp(c, formatNumber) {
  if (!isNum(c)) return "—"
  return fmtNum(Math.round(c), 0, formatNumber) + "°C"
}

function formatWatts(w, formatNumber) {
  if (!isNum(w)) return "—"
  var absW = Math.abs(w)
  var d = absW < 100 ? 1 : 0
  return fmtNum(absW, d, formatNumber) + "W"
}

function formatPowerSigned(watts, charging, formatNumber) {
  if (!isNum(watts)) return "—"
  var prefix = charging ? "+" : ""
  return prefix + formatWatts(watts, formatNumber)
}

function formatFreq(mhz, formatNumber) {
  if (!isNum(mhz) || mhz <= 0) return "—"
  if (mhz >= 1000) return fmtNum(mhz / 1000, 2, formatNumber) + " GHz"
  return fmtNum(Math.round(mhz), 0, formatNumber) + " MHz"
}

function formatMiB(mib, formatNumber) {
  if (!isNum(mib)) return "—"
  if (mib >= 1048576) return fmtNum(mib / 1048576, 1, formatNumber) + " TiB"
  if (mib >= 1024) return fmtNum(mib / 1024, 1, formatNumber) + " GiB"
  return fmtNum(Math.round(mib), 0, formatNumber) + " MiB"
}

function formatBytes(bytes, formatNumber) {
  if (!isNum(bytes)) return "—"
  if (bytes >= 1073741824) return fmtNum(bytes / 1073741824, 1, formatNumber) + " GiB"
  if (bytes >= 1048576) return fmtNum(bytes / 1048576, 1, formatNumber) + " MiB"
  if (bytes >= 1024) return fmtNum(bytes / 1024, 0, formatNumber) + " KiB"
  return fmtNum(Math.round(bytes), 0, formatNumber) + " B"
}

function formatKiBps(kib, formatNumber) {
  if (!isNum(kib)) return "—"
  if (kib >= 1048576) return fmtNum(kib / 1048576, 1, formatNumber) + " GB/s"
  if (kib >= 1024) return fmtNum(kib / 1024, 1, formatNumber) + " MB/s"
  if (kib >= 10) return fmtNum(Math.round(kib), 0, formatNumber) + " KB/s"
  if (kib > 0) return fmtNum(kib, 1, formatNumber) + " KB/s"
  return "0 KB/s"
}

function formatUptime(bootUnix, nowUnix, formatNumber) {
  if (!isNum(bootUnix) || bootUnix <= 0) return "—"
  var now = isNum(nowUnix) && nowUnix > 0 ? nowUnix : Math.floor(Date.now() / 1000)
  var sec = Math.max(0, Math.floor(now - bootUnix))
  var days = Math.floor(sec / 86400)
  var hrs = Math.floor((sec % 86400) / 3600)
  var mins = Math.floor((sec % 3600) / 60)
  if (days > 0) return fmtNum(days, 0, formatNumber) + "d " + fmtNum(hrs, 0, formatNumber) + "h"
  if (hrs > 0) return fmtNum(hrs, 0, formatNumber) + "h " + fmtNum(mins, 0, formatNumber) + "m"
  return fmtNum(mins, 0, formatNumber) + "m"
}

function formatRelativeTime(unixSec, nowUnix, formatNumber) {
  if (!isNum(unixSec) || unixSec <= 0) return "—"
  var now = isNum(nowUnix) && nowUnix > 0 ? nowUnix : Math.floor(Date.now() / 1000)
  var diff = Math.max(0, Math.floor(now - unixSec))
  if (diff < 60) return fmtNum(diff, 0, formatNumber) + "s"
  if (diff < 3600) return fmtNum(Math.floor(diff / 60), 0, formatNumber) + "m"
  if (diff < 86400) return fmtNum(Math.floor(diff / 3600), 0, formatNumber) + "h"
  return fmtNum(Math.floor(diff / 86400), 0, formatNumber) + "d"
}

function formatMinutes(mins, formatNumber) {
  if (!isNum(mins) || mins <= 0) return ""
  var m = Math.round(mins)
  var h = Math.floor(m / 60)
  var rem = m % 60
  if (h <= 0) return fmtNum(rem, 0, formatNumber) + "m"
  if (rem === 0) return fmtNum(h, 0, formatNumber) + "h"
  return fmtNum(h, 0, formatNumber) + "h " + fmtNum(rem, 0, formatNumber) + "m"
}

function barReadout(snapshot, modeOrCfg, formatNumber) {
  if (!snapshot) return ""
  if (modeOrCfg && typeof modeOrCfg === "object") {
    return formatBarReadout(snapshot, modeOrCfg, formatNumber)
  }
  var mode = String(modeOrCfg || "smart")
  if (BAR_PRESETS[mode]) {
    return formatBarReadout(snapshot, { preset: mode, items: BAR_PRESETS[mode], style: "compact", memFormat: "gib" }, formatNumber)
  }
  if (mode === "icon") return ""
  var cpuStr = isNum(snapshot.cpu.total) ? fmtNum(Math.round(snapshot.cpu.total), 0, formatNumber) + "%" : ""
  if (mode === "cpu") return cpuStr

  var tempStr = isNum(snapshot.hotTemp) ? formatTemp(snapshot.hotTemp, formatNumber) : ""
  if (mode === "compact") {
    if (cpuStr && tempStr) return cpuStr + " " + tempStr
    return cpuStr || tempStr
  }

  // legacy "detailed"
  var parts = []
  if (cpuStr) parts.push(cpuStr)
  if (isNum(snapshot.memory.used)) parts.push(fmtNum(snapshot.memory.used / 1024, 1, formatNumber) + "G")
  if (tempStr) parts.push(tempStr)
  if (isNum(snapshot.power.watts)) {
    var sign = snapshot.power.charging ? "+" : ""
    parts.push(sign + fmtNum(Math.round(Math.abs(snapshot.power.watts)), 0, formatNumber) + "W")
  }
  return parts.join(" ")
}

function severityLevel(snapshot) {
  if (!snapshot) return "normal"
  if (isNum(snapshot.hotTemp) && snapshot.hotTemp >= 95) return "urgent"
  if (isNum(snapshot.memory.pct) && snapshot.memory.pct >= 95) return "urgent"
  if (isNum(snapshot.hotTemp) && snapshot.hotTemp >= 85) return "warning"
  if (isNum(snapshot.cpu.total) && snapshot.cpu.total >= 90) return "warning"
  if (isNum(snapshot.memory.pct) && snapshot.memory.pct >= 88) return "warning"
  return "normal"
}

function buildTooltip(snapshot, statusData, hintText, formatNumber) {
  if (!snapshot) {
    if (statusData && !statusData.running) {
      return sanitizeText("Bedside daemon offline\n" + (hintText || ""), 320)
    }
    return sanitizeText("Bedside Hardware Monitor\n" + (hintText || ""), 320)
  }
  var lines = []
  var host = (statusData && statusData.info && statusData.info.cpu)
    ? statusData.info.cpu
    : (snapshot.host || "Hardware Monitor")
  lines.push(host)
  var row1 = "CPU " + formatPct(snapshot.cpu.total, formatNumber)
  if (isNum(snapshot.cpu.temp)) row1 += " (" + formatTemp(snapshot.cpu.temp, formatNumber) + ")"
  if (isNum(snapshot.memory.used) && isNum(snapshot.memory.total)) {
    row1 += " · RAM " + formatMiB(snapshot.memory.used, formatNumber) + "/" + formatMiB(snapshot.memory.total, formatNumber)
  }
  lines.push(row1)

  var extras = []
  if (snapshot.gpus.length > 0 && isNum(snapshot.gpus[0].usage)) {
    var g0 = snapshot.gpus[0]
    var gs = "GPU " + formatPct(g0.usage, formatNumber)
    if (isNum(g0.temp)) gs += " " + formatTemp(g0.temp, formatNumber)
    extras.push(gs)
  }
  if (snapshot.npu) {
    var ns = "NPU " + (isNum(snapshot.npu.usage) ? formatPct(snapshot.npu.usage, formatNumber) : (isNum(snapshot.npu.temp) ? formatTemp(snapshot.npu.temp, formatNumber) : "active"))
    extras.push(ns)
  }
  if (isNum(snapshot.power.watts)) {
    extras.push(formatPowerSigned(snapshot.power.watts, snapshot.power.charging, formatNumber))
  }
  if (extras.length > 0) lines.push(extras.join(" · "))
  if (hintText) lines.push(hintText)
  return sanitizeText(lines.join("\n"), 400)
}
