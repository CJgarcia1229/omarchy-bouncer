// Run: node dev/tests/model.test.mjs   (pure logic; no Quickshell needed)
import fs from "node:fs"
import vm from "node:vm"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import path from "node:path"
import { fileURLToPath } from "node:url"

const here = path.dirname(fileURLToPath(import.meta.url))
const root = path.join(here, "..", "..")
const ctx = {}
vm.createContext(ctx)
vm.runInContext(fs.readFileSync(path.join(root, "plugin/dev.bouncer.status/Model.js"), "utf8").replace(".pragma library", ""), ctx)
const M = ctx

const fake = (name) => execFileSync(path.join(root, "dev/bouncer"), ["status"], { env: { ...process.env, BOUNCER_FIXTURE: name } }).toString()
const now = Date.now() / 1000

let m = M.parse(fake("busy"), now, 600)
assert.equal(m.up, true)
assert.equal(m.runningCount, 3); assert.equal(m.queuedCount, 2)
assert.equal(m.machines.length, 2)
const ws = m.machines.find(x => x.name === "workstation")
const gb = m.machines.find(x => x.name === "gpu-box")
assert.equal(ws.running, 2)
assert.equal(ws.cpu.reserved, 6); assert.equal(ws.cpu.cap, 12); assert.equal(ws.cpu.load, 3.1)
assert.equal(ws.hasCpu, true)
assert.ok(gb.gpus[0].vramRatio > 0.7 && gb.gpus[0].vramRatio < 0.8)
assert.equal(gb.gpus[0].id, "gpu0")
assert.equal(gb.gpus[0].displayName, "RTX 4070")
assert.equal(m.heldCount, 0); assert.equal(m.pausedCount, 0); assert.equal(m.unreachCount, 0); assert.equal(m.longWait, false)

// Lanes
assert.equal(m.lanes.length, 2)
assert.equal(m.lanesActive, true)
assert.equal(JSON.stringify(m.lanes[0]), JSON.stringify({ name: "claude", used: 1, cap: 1, full: true }))
assert.equal(JSON.stringify(m.lanes[1]), JSON.stringify({ name: "codex", used: 1, cap: 2, full: false }))

// Jobs: id, safeId, kind, effPrio, etaInS, estMin, memRatio
assert.equal(m.running[0].id, "L0041")
assert.equal(m.running[0].safeId, true)
assert.equal(m.running[0].kind, "build")
assert.equal(m.running[0].effPrio, 50)
assert.equal(m.running[0].estMin, 15)
assert.ok(m.running[0].memRatio > 0.82 && m.running[0].memRatio < 0.83)
assert.equal(m.running[0].memOver, false)
assert.ok(m.running[0].elapsedS > 700 && m.running[0].elapsedS < 800)

assert.ok(m.queue[0].name.length <= 64)
assert.equal(m.queue[0].id, "L0044")
assert.equal(m.queue[0].safeId, true)
assert.ok(m.queue[0].etaInS > 500 && m.queue[0].etaInS <= 610)
assert.equal(m.queue[0].memRatio, -1)

m = M.parse(fake("long-wait"), now, 600); assert.equal(m.longWait, true)
m = M.parse(fake("held"), now, 600); assert.equal(m.heldCount, 1)
assert.equal(m.machines[0].holds[0].reason, "recording a demo")
m = M.parse(fake("paused"), now, 600); assert.equal(m.pausedCount, 1)
assert.equal(m.machines.find(x => x.name === "gpu-box").pausedBy, "eldenring.exe")
assert.equal(m.running.find(x => x.id === "L0042").paused, true)
m = M.parse(fake("unreachable"), now, 600)
assert.equal(m.machines.find(x => x.name === "gpu-box").reachable, false)
assert.equal(m.unreachCount, 1)
m = M.parse(fake("idle"), now, 600)
assert.equal(m.runningCount, 0); assert.equal(m.up, true); assert.equal(m.lanesActive, false)

// Windows machine (null/empty cpu.load), ETA in the past, measured > reserved, missing mem.
m = M.parse(JSON.stringify({
  now: 1000,
  machines: {
    winbox: {
      reachable: true,
      cpu: { reserved: 2, cap: 8, load: null },
      gpus: [{ name: "AMD Radeon RX 7900", util: 150, used_mb: 20000, total_mb: 16000 }]
    },
    winbox2: {
      reachable: true,
      cpu: { reserved: 0, cap: 4, load: [] },
      gpus: [
        { id: "gpu0", name: "NVIDIA GeForce RTX 4090", util: 50, used_mb: 8000, total_mb: 24576 },
        { id: "gpu1", name: "NVIDIA GeForce RTX 4090", util: 10, used_mb: 1000, total_mb: 24576 }
      ]
    }
  },
  lanes: Object.fromEntries(Array.from({ length: 12 }, (_, i) => ["lane" + i, { used: i % 2, cap: 2 }])),
  running: [
    { id: "L1", name: "over-mem", machine: "winbox", state: "running", res: { mem_gb: 4 }, measured_gb: 5.5, eff_prio: 75, est_min: 30 },
    { id: "--evil", name: "bad-id", machine: "winbox", state: "running", res: { mem_gb: 0 }, measured_gb: 1.0 }
  ],
  queue: [
    { id: "L2", name: "past-eta", machine: "winbox", state: "queued", eta: 900, res: { mem_gb: 2 } },
    { id: "L3", name: "future-eta", machine: "winbox", state: "queued", eta: 1420, res: { mem_gb: 2 } }
  ]
}), 1000, 600)
assert.equal(m.machines[0].cpu.load, null)
assert.equal(m.machines[1].cpu.load, null)
assert.equal(m.machines[0].gpus[0].util, 100)
assert.equal(m.machines[0].gpus[0].vramRatio, 1)
assert.equal(m.machines[0].gpus[0].name, "RX 7900")
assert.equal(m.machines[1].gpus[0].id, "gpu0")
assert.equal(m.machines[1].gpus[0].displayName, "gpu0 · RTX 4090")
assert.equal(m.machines[1].gpus[1].displayName, "gpu1 · RTX 4090")
assert.equal(m.lanes.length, 8)
assert.equal(m.running[0].memRatio, 1)
assert.equal(m.running[0].memOver, true)
assert.equal(m.running[0].effPrio, 75)
assert.equal(m.running[1].safeId, false)
assert.equal(m.running[1].memRatio, -1)
assert.equal(m.queue[0].etaInS, -1)
assert.equal(m.queue[1].etaInS, 420)

// Down, garbage, empty, hostile.
assert.equal(M.parse("bouncer: connection refused\n", now, 600).up, false)
assert.equal(M.parse("bouncer: connection refused\n", now, 600).error, "bouncer: connection refused")
assert.equal(M.parse("", now, 600).up, false)
assert.equal(M.parse("null", now, 600).up, false)
assert.equal(M.parse("[1,2]", now, 600).up, false)
assert.equal(M.parse("x".repeat(M.MAX_OUTPUT + 1), now, 600).up, false)
m = M.parse(JSON.stringify({ machines: { a: null, b: { mem: "x", gpus: "no", holds: [5, { reason: 7 }] } }, running: [null, 3, {}], queue: "nope" }), now, 600)
assert.equal(m.up, true); assert.equal(m.machines.length, 2); assert.equal(m.runningCount, 3)
const hostile = '<img src="https://example.invalid/t">'.repeat(100) + "\u202e\n\u0007"
m = M.parse(JSON.stringify({ machines: { w: { holds: [{ kind: "manual", reason: hostile }] } } }), now, 600)
assert.ok(m.machines[0].holds[0].reason.length <= 280)
assert.ok(!/[\u0000-\u001f\u202e]/.test(m.machines[0].holds[0].reason))
assert.equal(M.safeMachineName("--help"), false)
assert.equal(M.safeMachineName("gpu-box"), true)
assert.equal(M.safeMachineName(null), false)
assert.equal(M.safeLeaseId("--stop"), false)
assert.equal(M.safeLeaseId("L0042"), true)
assert.equal(M.safeLeaseId(null), false)
assert.equal(M.safeLeaseId(""), false)
assert.equal(M.parse(JSON.stringify({ machines: Object.fromEntries(Array.from({ length: 40 }, (_, i) => ["m" + i, {}])) }), now, 600).machines.length, 16)
assert.equal(JSON.stringify(M.durationParts(3900)), JSON.stringify({ unit: "h", a: 1, b: 5 }))
console.log("model tests ok")
