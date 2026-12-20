// The tests of assets/js/van_planner.js: the planner of the van in a frame.
import {test} from "node:test"
import assert from "node:assert/strict"
import {vanPlannerHook, WAIT} from "../../assets/js/van_planner.js"

const ORIGIN = "https://diy.test"

function setup(plan = '{"seats":{"a":1}}') {
  const posted = []
  const pushed = []
  const listeners = {}
  const timers = new Map()
  let next = 1
  const frameWin = {postMessage: (data, origin) => posted.push([data, origin])}
  const frame = {contentWindow: frameWin, style: {}}
  const win = {
    location: {origin: ORIGIN},
    addEventListener: (type, fn) => (listeners[type] = fn),
    removeEventListener: (type, fn) => listeners[type] === fn && delete listeners[type],
    setTimeout: (fn, ms) => {
      assert.equal(ms, WAIT)
      timers.set(next, fn)
      return next++
    },
    clearTimeout: (id) => timers.delete(id),
  }
  const attrs = {"data-van": "i1", "data-plan": plan}
  const el = {
    getAttribute: (name) => attrs[name],
    querySelector: (sel) => (assert.equal(sel, "iframe"), frame),
    ownerDocument: {defaultView: win},
  }
  const hook = Object.assign({el, pushEvent: (name, payload) => pushed.push([name, payload])}, vanPlannerHook)
  hook.mounted()
  const say = (data, from = frameWin, origin = ORIGIN) => listeners.message({data, source: from, origin})
  const run = () => {
    const fns = [...timers.values()]
    timers.clear()
    fns.forEach((fn) => fn())
  }
  return {hook, attrs, frame, posted, pushed, listeners, timers, say, run}
}

test("the frame gets the plan of the van when it is ready", () => {
  const t = setup()
  t.say({type: "diy-van-ready"})
  assert.deepEqual(t.posted, [[{type: "diy-van-plan", plan: {seats: {a: 1}}}, ORIGIN]])
})

test("a van with no plan gives null", () => {
  const t = setup("null")
  t.say({type: "diy-van-ready"})
  assert.deepEqual(t.posted, [[{type: "diy-van-plan", plan: null}, ORIGIN]])
})

test("a plan before ready, and the same plan again, do not go to the server", () => {
  const t = setup()
  t.say({type: "diy-van-plan", plan: {start: true}})
  t.run()
  assert.deepEqual(t.pushed, [])
  t.say({type: "diy-van-ready"})
  t.say({type: "diy-van-plan", plan: {seats: {a: 1}}})
  t.run()
  assert.deepEqual(t.pushed, [])
})

test("a change goes to the server once, after the wait", () => {
  const t = setup()
  t.say({type: "diy-van-ready"})
  t.say({type: "diy-van-plan", plan: {seats: {a: 2}}})
  t.say({type: "diy-van-plan", plan: {seats: {a: 3}}})
  assert.equal(t.timers.size, 1)
  t.run()
  assert.deepEqual(t.pushed, [["van_plan", {van: "i1", plan: {seats: {a: 3}}}]])
})

test("messages of other windows, other origins and other kinds do nothing", () => {
  const t = setup()
  t.say({type: "diy-van-ready"}, {})
  t.say({type: "diy-van-ready"}, t.frame.contentWindow, "https://other.test")
  t.say(null)
  t.say("text")
  t.say({type: "other"})
  t.say({type: "diy-van-height", h: "9"})
  t.say({type: "diy-van-height", h: 0})
  assert.deepEqual(t.posted, [])
  assert.deepEqual(t.frame.style, {})
})

test("the frame gets the height of its page", () => {
  const t = setup()
  t.say({type: "diy-van-height", h: 1234.2})
  assert.equal(t.frame.style.height, "1235px")
})

test("another van: a waiting change goes first, then the frame gets the plan of the new van", () => {
  const t = setup()
  t.hook.updated()
  assert.deepEqual(t.posted, [])
  t.attrs["data-van"] = "i2"
  t.attrs["data-plan"] = "null"
  t.hook.updated()
  assert.deepEqual(t.posted, [])
  t.say({type: "diy-van-ready"})
  t.say({type: "diy-van-plan", plan: {x: 1}})
  t.attrs["data-van"] = "i3"
  t.attrs["data-plan"] = '{"y":2}'
  t.hook.updated()
  assert.deepEqual(t.pushed, [["van_plan", {van: "i2", plan: {x: 1}}]])
  assert.deepEqual(t.posted.at(-1), [{type: "diy-van-plan", plan: {y: 2}}, ORIGIN])
  assert.equal(t.timers.size, 0)
})

test("a change that waits goes to the server when the page goes", () => {
  const t = setup()
  t.say({type: "diy-van-ready"})
  t.say({type: "diy-van-plan", plan: {z: 1}})
  t.hook.destroyed()
  assert.deepEqual(t.pushed, [["van_plan", {van: "i1", plan: {z: 1}}]])
  assert.equal(t.listeners.message, undefined)
  t.hook.destroyed()
  assert.equal(t.pushed.length, 1)
})
