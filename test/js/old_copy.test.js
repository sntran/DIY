// The tests of assets/js/old_copy.js: the link that keeps a file of the old
// copy of the build.
import {test} from "node:test"
import assert from "node:assert/strict"
import {resolveObjectURL} from "node:buffer"
import fc from "fast-check"
import {IDBFactory} from "fake-indexeddb"
import {BACKUP, STORE, indexedStore, open, refusedStore} from "../../assets/js/device.js"
import {fileOf, oldCopyHook} from "../../assets/js/old_copy.js"

// The hook on its element, hidden at the start.
function hookOn(store) {
  const link = {href: ""}
  const el = {hidden: true, querySelector: (name) => (name === "a" ? link : null)}
  return Object.assign({el, link}, oldCopyHook(store))
}

async function put(factory, value) {
  const db = await open(factory)
  await new Promise((resolve) => {
    const tx = db.transaction(STORE, "readwrite")
    if (value === null) tx.objectStore(STORE).delete(BACKUP)
    else tx.objectStore(STORE).put(value, BACKUP)
    tx.oncomplete = resolve
  })
  db.close()
}

const text = (url) => resolveObjectURL(url)?.text()

test("the link shows when the device has a copy, and its file is the copy", async () => {
  const factory = new IDBFactory()
  const hook = hookOn(indexedStore(factory))
  await hook.mounted()
  assert.equal(hook.el.hidden, true)
  assert.equal(hook.link.href, "")

  // A save makes a copy. A later copy replaces it.
  await put(factory, "not a build")
  await hook.updated()
  assert.equal(hook.el.hidden, false)
  const first = hook.link.href
  assert.equal(await text(first), "not a build")
  assert.equal(resolveObjectURL(first).type, "application/json")

  await put(factory, "a different one")
  await hook.updated()
  assert.equal(await text(hook.link.href), "a different one")
  assert.equal(resolveObjectURL(first), undefined)

  // The user removes the data of the site.
  const last = hook.link.href
  await put(factory, null)
  await hook.updated()
  assert.equal(hook.el.hidden, true)
  assert.equal(resolveObjectURL(last), undefined)
})

test("the file goes from the memory with the element", async () => {
  const factory = new IDBFactory()
  await put(factory, "not a build")
  const hook = hookOn(indexedStore(factory))
  await hook.mounted()
  hook.destroyed()
  assert.equal(resolveObjectURL(hook.link.href), undefined)
})

test("with no copy that the browser can read, the element stays hidden", async () => {
  for (const store of [refusedStore("no"), {read: () => Promise.reject(new Error("no"))}]) {
    const hook = hookOn(store)
    await hook.mounted()
    assert.equal(hook.el.hidden, true)
    hook.destroyed()
  }
})

test("the file has each text, and the JSON of a different value", async () => {
  await fc.assert(fc.asyncProperty(fc.string({unit: "grapheme"}), async (one) => {
    assert.equal(await fileOf(one).text(), one)
  }))
  await fc.assert(fc.asyncProperty(fc.dictionary(fc.string(), fc.integer()), async (one) => {
    assert.deepEqual(JSON.parse(await fileOf(one).text()), {...one})
  }))
})
