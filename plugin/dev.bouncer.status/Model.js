.pragma library

// Turns the text of `bouncer status --json` into a small, bounded view model.
// Everything in the output is untrusted: strings are cut to a fixed length and
// stripped of control characters, collections are capped, numbers are checked,
// and any field that is missing or the wrong type falls back to a default.

var MAX_OUTPUT = 1048576
var MAX_MACHINES = 16
var MAX_JOBS = 50
var MAX_GPUS = 4
var MAX_HOLDS = 4
var MAX_LANES = 8
var NAME_LEN = 64
var REASON_LEN = 280
var LABEL_LEN = 96
var ID_LEN = 32

function str(value, max) {
  if (typeof value !== "string") return ""
  var s = value.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029\u202a-\u202e\u2066-\u2069]+/g, " ").replace(/\s+/g, " ").trim()
  return s.length > max ? s.substring(0, max - 1) + "…" : s
}

function num(value, fallback) {
  return typeof value === "number" && isFinite(value) ? value : fallback
}

function nonNeg(value) {
  var n = num(value, 0)
  return n > 0 ? n : 0
}

function obj(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value) ? value : {}
}

function arr(value) {
  return Array.isArray(value) ? value : []
}

// Machine names and lease IDs are passed to the CLI as positional arguments;
// only values that cannot be mistaken for an option are ever offered as actions.
function safeMachineName(name) {
  return typeof name === "string" && /^[A-Za-z0-9_][A-Za-z0-9._-]{0,63}$/.test(name)
}

function safeLeaseId(id) {
  return typeof id === "string" && /^[A-Za-z0-9_][A-Za-z0-9._-]{0,31}$/.test(id)
}

function emptyModel(error) {
  return {
    up: false, error: error || "", configError: "",
    machines: [], lanes: [], lanesActive: false, running: [], queue: [],
    runningCount: 0, queuedCount: 0, heldCount: 0, pausedCount: 0, unreachCount: 0,
    maxWaitS: 0, longWait: false
  }
}

function parseJob(raw, now, queued) {
  var j = obj(raw)
  var res = obj(j.res)
  var id = str(j.id, ID_LEN)
  var state = str(j.state, 24)
  var start = num(j.started_at, num(j.granted_at, 0))
  var enqueued = num(j.queued_at, num(j.created_at, 0))
  var measured = j.measured_gb === null || j.measured_gb === undefined ? -1 : nonNeg(j.measured_gb)
  var reserved = nonNeg(res.mem_gb)
  var eta = num(j.eta, 0)
  var etaInS = queued && eta > now ? Math.max(0, eta - now) : -1
  var memRatio = measured >= 0 && reserved > 0 ? Math.min(1, Math.max(0, measured / reserved)) : -1
  var rawPrio = num(j.eff_prio, num(j.prio, -1))
  var effPrio = rawPrio >= 0 ? Math.min(1000, Math.round(rawPrio)) : -1
  return {
    id: id,
    safeId: safeLeaseId(id),
    name: str(j.name, NAME_LEN) || id,
    machine: str(j.machine, NAME_LEN),
    kind: str(j.kind, 32),
    effPrio: effPrio,
    state: state,
    paused: state.indexOf("paused") === 0,
    elapsedS: !queued && start > 0 ? Math.max(0, now - start) : -1,
    waitedS: queued && enqueued > 0 ? Math.max(0, now - enqueued) : 0,
    eta: eta,
    etaInS: etaInS,
    estMin: nonNeg(j.est_min),
    measuredGb: measured,
    reservedGb: reserved,
    memRatio: memRatio,
    memOver: measured > reserved && reserved > 0,
    waitReason: str(j.wait_reason, REASON_LEN),
    waitCause: str(j.wait_cause, 24)
  }
}

function parseMachine(name, raw) {
  var m = obj(raw)
  var mem = obj(m.mem)
  var cpuRaw = obj(m.cpu)
  var pause = obj(m.pause_trigger)
  var link = obj(m.link)

  var loadArr = arr(cpuRaw.load)
  var cpuLoad = loadArr.length > 0 && typeof loadArr[0] === "number" && isFinite(loadArr[0]) && loadArr[0] >= 0
    ? loadArr[0] : null
  var cpu = {
    reserved: nonNeg(cpuRaw.reserved),
    cap: nonNeg(cpuRaw.cap),
    load: cpuLoad
  }

  var holds = []
  var rawHolds = arr(m.holds)
  for (var i = 0; i < rawHolds.length && holds.length < MAX_HOLDS; i++) {
    var h = obj(rawHolds[i])
    holds.push({ kind: str(h.kind, 16), reason: str(h.reason, REASON_LEN) })
  }

  var gpus = []
  var rawGpus = arr(m.gpus)
  var gpuNameCounts = {}
  for (var g = 0; g < rawGpus.length && gpus.length < MAX_GPUS; g++) {
    var gp = obj(rawGpus[g])
    var usedMb = nonNeg(gp.used_mb)
    var totalMb = nonNeg(gp.total_mb)
    var cleanGpuName = str(gp.name, LABEL_LEN).replace(/^(NVIDIA|AMD|Intel)\s+(GeForce\s+|Radeon\s+)?/i, "")
    var gpuId = str(gp.id, 16)
    gpuNameCounts[cleanGpuName] = (gpuNameCounts[cleanGpuName] || 0) + 1
    gpus.push({
      id: gpuId,
      name: cleanGpuName,
      displayName: cleanGpuName,
      util: Math.min(100, nonNeg(gp.util)),
      usedMb: usedMb,
      totalMb: totalMb,
      vramRatio: totalMb > 0 ? Math.min(1, Math.max(0, usedMb / totalMb)) : 0
    })
  }
  for (var g2 = 0; g2 < gpus.length; g2++) {
    if (gpuNameCounts[gpus[g2].name] > 1 && gpus[g2].id !== "") {
      gpus[g2].displayName = gpus[g2].name !== "" ? gpus[g2].id + " · " + gpus[g2].name : gpus[g2].id
    } else if (gpus[g2].displayName === "" && gpus[g2].id !== "") {
      gpus[g2].displayName = gpus[g2].id
    }
  }

  var manual = 0
  var pausedByHold = false
  for (var k = 0; k < holds.length; k++) {
    if (holds[k].kind === "pause") pausedByHold = true
    else manual++
  }

  var errors = arr(link.errors)
  var total = nonNeg(mem.total_gb)
  var cap = nonNeg(mem.cap_gb)
  return {
    name: name,
    safeName: safeMachineName(name),
    reachable: m.reachable !== false,
    note: str(m.note, REASON_LEN),
    linkError: errors.length > 0 ? str(String(errors[0]), REASON_LEN) : "",
    memTotalGb: total,
    memCapGb: cap > 0 ? cap : total,
    memReservedGb: nonNeg(mem.reserved_gb),
    memUnmanagedGb: nonNeg(mem.unmanaged_gb),
    memFreeGb: nonNeg(mem.free_gb),
    hasMem: total > 0 || cap > 0,
    cpu: cpu,
    hasCpu: cpu.cap > 0,
    gpus: gpus,
    holds: holds,
    held: manual > 0,
    paused: pause.active === true || pausedByHold,
    pausedBy: str(pause.what, LABEL_LEN),
    running: 0,
    queued: 0
  }
}

// Returns the view model for `text`, the raw stdout (and stderr) of the CLI.
// `nowS` is the local clock in seconds, used when the broker sends none.
function parse(text, nowS, longWaitS) {
  if (typeof text !== "string" || text.length === 0) return emptyModel("")
  if (text.length > MAX_OUTPUT) return emptyModel("output too large")
  var data
  try { data = JSON.parse(text) } catch (e) {
    // Not JSON: the CLI printed an error. Keep its first line for the popup.
    return emptyModel(str(text.split("\n")[0], REASON_LEN))
  }
  data = obj(data)
  if (Object.keys(obj(data.machines)).length === 0 && !("machines" in data)) return emptyModel(str(String(data.error || ""), REASON_LEN))

  var now = num(data.now, nowS)
  var model = emptyModel("")
  model.up = true
  model.configError = str(typeof data.config_error === "string" ? data.config_error : "", REASON_LEN)

  var byName = {}
  var rawMachines = obj(data.machines)
  var names = Object.keys(rawMachines)
  for (var i = 0; i < names.length && model.machines.length < MAX_MACHINES; i++) {
    var machine = parseMachine(str(names[i], NAME_LEN), rawMachines[names[i]])
    if (machine.name === "") continue
    model.machines.push(machine)
    byName[machine.name] = machine
  }

  // Model lanes (e.g. claude, codex).
  var rawLanes = obj(data.lanes)
  var laneNames = Object.keys(rawLanes)
  for (var li = 0; li < laneNames.length && model.lanes.length < MAX_LANES; li++) {
    var lname = str(laneNames[li], 24)
    if (lname === "") continue
    var lobj = obj(rawLanes[laneNames[li]])
    var lused = nonNeg(lobj.used)
    var lcap = nonNeg(lobj.cap)
    if (lcap <= 0 && lused <= 0) continue
    model.lanes.push({ name: lname, used: lused, cap: lcap, full: lcap > 0 && lused >= lcap })
    if (lused > 0) model.lanesActive = true
  }

  // A machine held through the top-level list only (an older broker).
  var topHolds = arr(data.manual_holds)
  for (var t = 0; t < topHolds.length && t < MAX_MACHINES; t++) {
    var th = obj(topHolds[t])
    var tm = byName[str(th.machine, NAME_LEN)]
    if (tm && tm.holds.length === 0) {
      tm.holds.push({ kind: "manual", reason: str(th.reason, REASON_LEN) })
      tm.held = true
    }
  }

  var rawRunning = arr(data.running)
  for (var r = 0; r < rawRunning.length && model.running.length < MAX_JOBS; r++) {
    var job = parseJob(rawRunning[r], now, false)
    model.running.push(job)
  }
  var rawQueue = arr(data.queue)
  for (var q = 0; q < rawQueue.length && model.queue.length < MAX_JOBS; q++) {
    var qj = parseJob(rawQueue[q], now, true)
    model.queue.push(qj)
  }
  // The bar counts what the broker reports, not just what fits the lists.
  model.runningCount = Math.max(rawRunning.length, 0)
  model.queuedCount = Math.max(rawQueue.length, 0)

  for (var a = 0; a < rawRunning.length; a++) {
    var rm = byName[str(obj(rawRunning[a]).machine, NAME_LEN)]
    if (rm) rm.running++
  }
  for (var b = 0; b < rawQueue.length; b++) {
    var qm = byName[str(obj(rawQueue[b]).machine, NAME_LEN)]
    if (qm) qm.queued++
  }
  for (var c = 0; c < model.queue.length; c++)
    if (model.queue[c].waitedS > model.maxWaitS) model.maxWaitS = model.queue[c].waitedS
  for (var d = 0; d < model.machines.length; d++) {
    if (model.machines[d].held) model.heldCount++
    if (model.machines[d].paused) model.pausedCount++
    if (!model.machines[d].reachable) model.unreachCount++
  }
  model.longWait = longWaitS > 0 && model.maxWaitS >= longWaitS
  return model
}

// "45s", "12m", "1h 05m" as number parts; the caller picks the translated format.
function durationParts(seconds) {
  var s = Math.max(0, Math.floor(seconds))
  if (s < 60) return { unit: "s", a: s, b: 0 }
  var m = Math.floor(s / 60)
  if (m < 60) return { unit: "m", a: m, b: 0 }
  return { unit: "h", a: Math.floor(m / 60), b: m % 60 }
}

// Splits the memory of a machine into bar fractions of its capacity.
function memFractions(machine) {
  var basis = machine.memCapGb > 0 ? machine.memCapGb : 1
  var reserved = Math.min(1, machine.memReservedGb / basis)
  var unmanaged = Math.min(1 - reserved, machine.memUnmanagedGb / basis)
  return { reserved: reserved, unmanaged: unmanaged }
}
