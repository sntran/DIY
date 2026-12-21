// The tests of assets/js/top.js: a new page starts at its top.
import {test} from "node:test"
import assert from "node:assert/strict"
import {topHook} from "../../assets/js/top.js"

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
