// The tests of assets/js/top.js: a new page starts at its top.
import {test} from "node:test"
import assert from "node:assert/strict"
import {topHook, COVER_MAX, RESTORED} from "../../assets/js/top.js"

const hookOn = (page, scrollY = 0) => {
  const scrolls = []
  const attrs = {"data-page": page}
  const view = {scrollY, scrollTo: (x, y) => scrolls.push([x, y])}
  const el = {getAttribute: (name) => attrs[name], ownerDocument: {defaultView: view}}
  const hook = Object.assign({el}, topHook)
  hook.mounted()
  return {hook, scrolls, view, go: (next) => { attrs["data-page"] = next; hook.updated() }}
}

test("a new page goes to the top; the same page keeps its scroll", () => {
  const {hook, scrolls, go} = hookOn("front::")
  hook.updated()
  assert.deepEqual(scrolls, [])
  go("inside::")
  assert.deepEqual(scrolls, [[0, 0]])
  hook.updated()
  assert.deepEqual(scrolls, [[0, 0]])
})

test("a reconnect shows the page load, and the same page gets its scroll back", () => {
  const {scrolls, view, go} = hookOn("settings::", 900)
  go("load")
  // The short page "load" moves the window to the top.
  view.scrollY = 0
  go("load")
  go("settings::")
  assert.deepEqual(scrolls, [[0, 900]])
  // After the scroll came back, a patch of the same page changes nothing.
  go("settings::")
  assert.deepEqual(scrolls, [[0, 900]])
})

test("after the page load, a different page still starts at its top", () => {
  const {scrolls, go} = hookOn("settings::", 500)
  go("load")
  go("inside::")
  assert.deepEqual(scrolls, [[0, 0]])
})

test("the first page load, then the first page: the top", () => {
  const {scrolls, go} = hookOn("load", 0)
  go("front::")
  assert.deepEqual(scrolls, [[0, 0]])
})

// A fake page for the cover: a root with the hook, a body, and timers.
const coverPage = (page, scrollY = 0, {root = true} = {}) => {
  const timers = []
  const body = []
  const rootAttrs = new Set()
  const documentElement = {
    setAttribute: (name) => rootAttrs.add(name),
    removeAttribute: (name) => rootAttrs.delete(name),
  }
  const view = {scrollY, scrollTo: () => {}, setTimeout: (f, ms) => timers.push([f, ms])}
  const doc = {
    defaultView: view,
    documentElement,
    body: {append: (el) => body.push(el)},
    createElement: () => {
      const attrs = {}
      const kids = []
      return {
        attrs, kids,
        setAttribute: (name, value) => { attrs[name] = value },
        append: (el) => kids.push(el),
        remove() { body.splice(body.indexOf(this), 1) },
      }
    },
  }
  const copy = {style: {}, removed: [], removeAttribute(name) { this.removed.push(name) }}
  const live = {cloneNode: (deep) => (assert.equal(deep, true), copy)}
  const attrs = {"data-page": page}
  const el = {
    getAttribute: (name) => attrs[name], ownerDocument: doc,
    closest: (selector) => (assert.equal(selector, "[data-phx-session]"), root ? live : null),
  }
  const hook = Object.assign({el}, topHook)
  hook.mounted()
  return {hook, body, copy, timers, rootAttrs, go: (next) => { attrs["data-page"] = next; hook.updated() }}
}

test("while the link is down, a copy of the page covers it until the page comes back", () => {
  const p = coverPage("inside::", 700)
  p.hook.disconnected()
  assert.equal(p.body.length, 1)
  const [cover] = p.body
  assert.equal(cover.className, "page-cover")
  assert.equal(cover.attrs["aria-hidden"], "true")
  assert.deepEqual(cover.kids, [p.copy])
  assert.deepEqual(p.copy.removed, ["id"])
  assert.equal(p.copy.style.top, "-700px")
  // A second disconnect keeps the one cover.
  p.hook.disconnected()
  assert.equal(p.body.length, 1)
  // The reconnect: the page load keeps the cover; the page takes it away.
  p.hook.reconnected()
  p.go("load")
  assert.equal(p.body.length, 1)
  p.go("inside::")
  assert.equal(p.body.length, 0)
  // The root tells the stage, for a short time, that the page came back.
  assert.equal(p.rootAttrs.has("data-restored"), true)
  const [, [unmark, ms]] = p.timers
  assert.equal(ms, RESTORED)
  unmark()
  assert.equal(p.rootAttrs.has("data-restored"), false)
  // The timer of the reconnect finds no cover.
  const [[late, max]] = p.timers
  assert.equal(max, COVER_MAX)
  late()
  assert.equal(p.body.length, 0)
})

test("a cover that the page does not take away goes after COVER_MAX", () => {
  const p = coverPage("inside::")
  p.hook.disconnected()
  p.hook.reconnected()
  p.timers[0][0]()
  assert.equal(p.body.length, 0)
  // A reconnect with no cover sets no timer.
  p.hook.reconnected()
  assert.equal(p.timers.length, 2)
})

test("no cover on the page load, or with no root", () => {
  const p = coverPage("load")
  p.hook.disconnected()
  assert.equal(p.body.length, 0)
  const q = coverPage("inside::", 0, {root: false})
  q.hook.disconnected()
  assert.equal(q.body.length, 0)
})
