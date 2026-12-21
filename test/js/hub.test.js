// The tests of the link to a home hub (assets/js/hub.js) and of its relay
// (relay.js).
import {test} from "node:test"
import assert from "node:assert/strict"
import {
  PREFIX, STALE, MAX_STATIONS, base64url, fromBase64url, clean, validCode, keys, open, stationsOf, hubCloud,
} from "../../assets/js/hub.js"
import {HOME, MAX_STATE, MIN_GAP, WATCH_WINDOW, homeOf, route, HubRelay} from "../../relay.js"

const subtle = globalThis.crypto.subtle
const encoder = new TextEncoder()

// The key 0, 1, …, 31. The values are the same in the tests of the hub
// (tools/diy-hub/seal_test.go): the hub and the page use the same keys.
const CODE = "dh1_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
const HOME_ID = "7-be9IvlVmwEfV37PjADM9"
const WRITE = "NxH5bhmVlh2weyhh6fI2dODwfPUE79VilLRLptM4syo"
// A state that the hub sealed with the nonce 100, 101, …, 111.
const SEALED =
  "016465666768696a6b6c6d6e6fbfc0bfb75dbf60c0b23fbb9c2dc21dade5d6415f3bf5ec920e681660e447373d86b3fd69eb55d30d93ec0468d685b3955a15713e240838"
const fromHex = (hex) => Uint8Array.from(hex.match(/../g), (byte) => parseInt(byte, 16))

async function seal(k, state, nonce = crypto.getRandomValues(new Uint8Array(12))) {
  const plain = encoder.encode(JSON.stringify(state))
  const cipher = new Uint8Array(
    await subtle.encrypt({name: "AES-GCM", iv: nonce, additionalData: encoder.encode(k.home)}, k.seal, plain),
  )
  return new Uint8Array([1, ...nonce, ...cipher])
}

test("the pairing code and its keys", async () => {
  assert.equal(PREFIX, "dh1_")
  assert.deepEqual([...fromBase64url(base64url(new Uint8Array([251, 255, 0, 62])))], [251, 255, 0, 62])
  assert.ok(validCode(CODE))
  for (const bad of [`${CODE}x`, CODE.slice(1), "dh1_" + "+".repeat(43), null, 5]) assert.equal(validCode(bad), false)
  assert.equal(clean(`  ${CODE}\n`), CODE)
  assert.equal(clean(`http://192.168.8.1:8787/pair#hub=${CODE}`), CODE)
  assert.equal(clean(5), null)

  const k = await keys(subtle, CODE)
  assert.equal(k.home, HOME_ID)
  assert.equal(k.write, WRITE)
  assert.ok(HOME.test(k.home))
  assert.equal(await homeOf(WRITE), HOME_ID)
  assert.deepEqual(await open(subtle, k, fromHex(SEALED)), {v: 1, t: 1797800000000, stations: []})
})

test("a sealed state that the key does not open", async () => {
  const k = await keys(subtle, CODE)
  const other = await keys(subtle, `dh1_${"B".repeat(43)}`)
  const sealed = await seal(other, {v: 1, t: 1, stations: []})
  assert.equal(await open(subtle, k, sealed), null)
  // The home is the additional data: a state of a different home fails.
  assert.equal(await open(subtle, {...k, home: "x".repeat(22)}, fromHex(SEALED)), null)
  const good = fromHex(SEALED)
  assert.equal(await open(subtle, k, good.slice(0, 20)), null)
  assert.equal(await open(subtle, k, new Uint8Array([2, ...good.slice(1)])), null)
  assert.equal(await open(subtle, k, [...good]), null)
})

test("the stations of a state", () => {
  const station = {id: "5037CD3A3B91", name: "F5000LFP", model: "F5000LFP", online: true, battery: 44}
  assert.deepEqual(stationsOf({v: 1, t: 1000, stations: [station, 5]}, 1000 + STALE), [station, 5])
  // An old state: each station is not online.
  assert.deepEqual(stationsOf({v: 1, t: 1000, stations: [station]}, 1001 + STALE), [{...station, online: false}])
  assert.deepEqual(stationsOf({v: 1, t: 0, stations: [{...station, online: "yes"}]}, 0), [{...station, online: false}])
  for (const bad of [
    null, {v: 2, t: 0, stations: []}, {v: 1, t: "0", stations: []}, {v: 1, t: 0, stations: {}},
    {v: 1, t: 0, stations: Array(MAX_STATIONS + 1).fill(station)},
  ]) {
    assert.equal(stationsOf(bad, 0), null, JSON.stringify(bad)?.slice(0, 60))
  }
})

test("the cloud of a hub: the answers", async () => {
  const k = await keys(subtle, CODE)
  const station = {id: "5037CD3A3B91", name: "F5000LFP", model: "F5000LFP", online: true, battery: 44, input: 401, output: 354}
  const state = await seal(k, {v: 1, t: 10_000, stations: [station]})
  let reply = null
  const calls = []
  const deps = {
    subtle,
    now: () => 10_000,
    fetch: async (url, options) => {
      calls.push([url, options])
      return reply()
    },
  }
  const cloud = hubCloud(deps, CODE)
  const bytes = (data, status = 200) => () => new Response(data, {status})

  reply = bytes(state)
  assert.deepEqual(await cloud.stations(), {ok: true, body: {stations: [station]}})
  assert.equal(calls[0][0], `/hub/${HOME_ID}`)
  assert.equal(calls[0][1].credentials, "omit")
  // The keys come one time.
  reply = bytes(null, 204)
  assert.deepEqual(await cloud.stations(), {ok: false, error: "unreachable"})
  reply = bytes("no", 500)
  assert.deepEqual(await cloud.stations(), {ok: false, error: "failed"})
  reply = bytes(new Uint8Array([1, 2, 3]))
  assert.deepEqual(await cloud.stations(), {ok: false, error: "token"})
  reply = bytes(await seal(k, {v: 9}))
  assert.deepEqual(await cloud.stations(), {ok: false, error: "failed"})
  reply = () => Promise.reject(new Error("offline"))
  assert.deepEqual(await cloud.stations(), {ok: false, error: "offline"})
  const abort = new AbortController()
  abort.abort()
  assert.deepEqual(await cloud.stations(abort.signal), {ok: false, error: "timeout"})
  assert.deepEqual(await cloud.control("5037CD3A3B91", "F5000LFP", "ac", true), {ok: false, error: "failed"})

  // An ask to update the hub, with the write key.
  calls.length = 0
  reply = () => new Response(JSON.stringify({asked: true}), {status: 202})
  assert.deepEqual(await cloud.update(), {ok: true})
  assert.equal(calls[0][0], `/hub/${HOME_ID}/update`)
  assert.equal(calls[0][1].method, "POST")
  assert.equal(calls[0][1].headers.authorization, `Bearer ${WRITE}`)
  assert.equal(calls[0][1].credentials, "omit")
  reply = bytes("no", 403)
  assert.deepEqual(await cloud.update(), {ok: false, error: "token"})
  reply = bytes("no", 500)
  assert.deepEqual(await cloud.update(), {ok: false, error: "failed"})
  reply = () => Promise.reject(new Error("offline"))
  assert.deepEqual(await cloud.update(), {ok: false, error: "offline"})
  assert.deepEqual(await cloud.update(abort.signal), {ok: false, error: "timeout"})
})

// A fake namespace of Durable Objects: one HubRelay for each name.
function namespace(deps) {
  const objects = new Map()
  return {
    idFromName: (name) => name,
    get: (id) => {
      if (!objects.has(id)) objects.set(id, new HubRelay({}, {}, deps))
      return objects.get(id)
    },
  }
}

test("the relay: the route", async () => {
  const env = {HUB: {idFromName: (name) => name, get: () => new HubRelay({}, {})}}
  assert.equal(route(new Request("https://diy.test/settings"), env), null)
  assert.equal(route(new Request("https://diy.test/hub/a/b"), env), null)
  const bad = await route(new Request("https://diy.test/hub/short"), env)
  assert.equal(bad.status, 404)
  assert.deepEqual(await bad.json(), {error: "home"})
  const empty = await route(new Request(`https://diy.test/hub/${HOME_ID}`), env)
  assert.equal(empty.status, 204)
})

test("the relay: a hub sends, a page reads", async () => {
  let now = 1_000_000
  const env = {HUB: namespace({now: () => now})}
  const url = `https://diy.test/hub/${HOME_ID}`
  const post = (body, key = WRITE) =>
    route(new Request(url, {method: "POST", body, headers: key === null ? {} : {authorization: `Bearer ${key}`}}), env)

  // The key of the hub must hash to the home.
  for (const key of [null, "", "x".repeat(101), "other"]) {
    const response = await post(new Uint8Array([1]), key)
    assert.equal(response.status, 403, String(key))
  }
  const bad = await route(new Request(url, {method: "POST", body: "x", headers: {authorization: "Basic x"}}), env)
  assert.equal(bad.status, 403)
  assert.equal((await route(new Request(url, {method: "PUT"}), env)).status, 405)

  // Nobody reads: the hub can send less.
  let response = await post(fromHex(SEALED))
  assert.equal(response.status, 200)
  assert.deepEqual(await response.json(), {watched: false, update: false})
  assert.equal(response.headers.get("cache-control"), "no-store")

  // A page reads the last state.
  now += 10
  response = await route(new Request(url), env)
  assert.equal(response.status, 200)
  assert.deepEqual(new Uint8Array(await response.arrayBuffer()), fromHex(SEALED))

  // Too fast, too big, empty.
  assert.equal((await post(fromHex(SEALED))).status, 429)
  now += MIN_GAP
  assert.equal((await post(new Uint8Array(MAX_STATE + 1))).status, 413)
  assert.equal((await post(new Uint8Array())).status, 413)
  const stream = new ReadableStream({start(c) { c.enqueue(new Uint8Array(MAX_STATE + 1)); c.close() }})
  const big = await route(new Request(url, {method: "POST", body: stream, duplex: "half", headers: {authorization: `Bearer ${WRITE}`}}), env)
  assert.equal(big.status, 413)
  const told = await route(new Request(url, {method: "POST", body: "x", headers: {authorization: `Bearer ${WRITE}`, "content-length": String(MAX_STATE + 1)}}), env)
  assert.equal(told.status, 413)

  // A page read the state a short time ago: the hub sends more.
  response = await post(new Uint8Array([1, 2]))
  assert.deepEqual(await response.json(), {watched: true, update: false})
  now += WATCH_WINDOW + MIN_GAP
  response = await post(new Uint8Array([1, 3]))
  assert.deepEqual(await response.json(), {watched: false, update: false})

  // A page asks the hub to update: the next answer to the hub tells it,
  // one time. The ask needs the write key.
  const ask = (key = WRITE, method = "POST") =>
    route(new Request(`${url}/update`, {method, headers: key === null ? {} : {authorization: `Bearer ${key}`}}), env)
  assert.equal((await ask("other")).status, 403)
  assert.equal((await ask(null)).status, 403)
  assert.equal((await ask(WRITE, "GET")).status, 405)
  response = await ask()
  assert.equal(response.status, 202)
  assert.deepEqual(await response.json(), {asked: true})
  now += MIN_GAP
  assert.deepEqual(await (await post(new Uint8Array([1, 4]))).json(), {watched: false, update: true})
  now += MIN_GAP
  assert.deepEqual(await (await post(new Uint8Array([1, 5]))).json(), {watched: false, update: false})
})
