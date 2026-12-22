// The link to a home hub (docs/design.md, "The home hub"). The hub reads
// the devices at home and sends their state, sealed, to the relay of the
// app (relay.js). This page reads the state from the relay and opens it
// with the key of the hub. The key stays on the device: the relay and the
// server never see it.
//
// The key of the hub (K) is 32 random bytes, in a pairing code:
// "dh1_" and the base64url of K. From K, with HKDF-SHA256 and no salt:
// - the seal key (info "diy-hub seal", 32 bytes): AES-256-GCM;
// - the write key (info "diy-hub write", 32 bytes), in base64url: the hub
//   proves to the relay that it has K;
// - the home: the first 22 characters of the base64url of the SHA-256 of
//   the write key (as text). The relay checks the write key with it, and
//   cannot find K or the seal key from it.
//
// A sealed state: the version (1), a nonce (12 bytes), and the
// ciphertext with its tag. The additional data is the home (as text). The
// state is JSON: {"v": 1, "t": the time in Unix milliseconds,
// "stations": [...]}, each station as the relay of Pecron gives it.

export const PREFIX = "dh1_"
// The time after which the state of a station is old: the station then
// shows as not online, with its last numbers.
export const STALE = 120_000
// The most stations, and the longest code.
export const MAX_STATIONS = 100
const CODE = /^dh1_[A-Za-z0-9_-]{43}$/

const encoder = new TextEncoder()

export function base64url(bytes) {
  let text = ""
  for (const byte of bytes) text += String.fromCharCode(byte)
  return btoa(text).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "")
}

export function fromBase64url(text) {
  const plain = atob(text.replaceAll("-", "+").replaceAll("_", "/"))
  return Uint8Array.from(plain, (c) => c.charCodeAt(0))
}

// The pairing code of a value of the form: the code, or a link of the
// page of the hub with the code after "#hub=".
export function clean(value) {
  if (typeof value !== "string") return null
  const text = value.trim()
  const at = text.indexOf("#hub=")
  return at >= 0 ? text.slice(at + 5) : text
}

export const validCode = (code) => typeof code === "string" && CODE.test(code)

// The keys of a code: {home, write, seal (a CryptoKey)}.
export async function keys(subtle, code) {
  const secret = await subtle.importKey("raw", fromBase64url(code.slice(PREFIX.length)), "HKDF", false, ["deriveBits"])
  const derive = (info) =>
    subtle.deriveBits({name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: encoder.encode(info)}, secret, 256)
  const write = base64url(new Uint8Array(await derive("diy-hub write")))
  const seal = await subtle.importKey("raw", await derive("diy-hub seal"), "AES-GCM", false, ["encrypt", "decrypt"])
  const hash = new Uint8Array(await subtle.digest("SHA-256", encoder.encode(write)))
  return {home: base64url(hash).slice(0, 22), write, seal}
}

// Opens a sealed state: the JSON, or null.
export async function open(subtle, k, bytes) {
  if (!(bytes instanceof Uint8Array) || bytes.length < 1 + 12 + 16 || bytes[0] !== 1) return null
  try {
    const plain = await subtle.decrypt(
      {name: "AES-GCM", iv: bytes.slice(1, 13), additionalData: encoder.encode(k.home)},
      k.seal,
      bytes.slice(13),
    )
    return JSON.parse(new TextDecoder().decode(plain))
  } catch {
    return null
  }
}

// Seals a command for the hub (tools/diy-hub/command.go): the version (1),
// a nonce (12 bytes), the ciphertext and its tag. The additional data is
// the home and "/command", so that a sealed state never opens as a command.
export async function sealCommand(subtle, k, command, nonce = crypto.getRandomValues(new Uint8Array(12))) {
  const cipher = new Uint8Array(await subtle.encrypt(
    {name: "AES-GCM", iv: nonce, additionalData: encoder.encode(`${k.home}/command`)},
    k.seal,
    encoder.encode(JSON.stringify(command)),
  ))
  return new Uint8Array([1, ...nonce, ...cipher])
}

// The most states of changes of the parts of stations that the page reads
// (tools/diy-hub/command.go).
export const MAX_CONTROLS = 16
// The most rules of a hub (tools/diy-hub/rules.go).
export const MAX_RULES = 24
// The objects of a list, each with its time (t) in the words of the
// browser (when).
const timed = (list) =>
  (Array.isArray(list) ? list : [])
    .filter((item) => item !== null && typeof item === "object")
    .map((item) => ({...item, when: when(item.t)}));

// The most watches of a hub (tools/diy-hub/watch.go).
export const MAX_WATCH = 8

// The most devices of a scan of the network (tools/diy-hub/scan.go).
export const MAX_SCAN = 40

// A time of the hub (Unix milliseconds) in the words of the time zone of
// the browser, for example "Dec 22, 7:05 AM", or null.
export const when = (t) => typeof t === "number" && Number.isFinite(t)
  ? new Date(t).toLocaleString([], {month: "short", day: "numeric", hour: "numeric", minute: "2-digit"})
  : null

// The part of a state about the hub: its version, the state of the last
// command of a page (setup), the states of the last changes of the parts
// of stations (controls), and the rules of the person with their states
// (rules, rule_states), the watches of devices from the router, with
// their times in the words of the browser (watch), and the last scan of
// the network of the router (scan). Only the parts that the
// page uses. The LiveView checks each part (DIYWeb.MakerLink.read_hub/1).
export function hubOf(state) {
  const hub = state?.hub
  if (!hub || typeof hub !== "object") return null
  const setup = hub.setup && typeof hub.setup === "object" ? hub.setup : null
  const controls = (Array.isArray(hub.controls) ? hub.controls : []).slice(-MAX_CONTROLS)
    .filter((control) => control !== null && typeof control === "object")
    .map((control) => ({
      id: String(control.id ?? ""),
      state: String(control.state ?? ""),
      error: typeof control.error === "string" ? control.error : null,
    }))
  const objects = (list) => (Array.isArray(list) ? list : []).slice(0, MAX_RULES)
    .filter((one) => one !== null && typeof one === "object")
  return {
    version: typeof hub.version === "string" ? hub.version : null,
    controls,
    rules: objects(hub.rules),
    rule_states: objects(hub.rule_states),
    watch: objects(hub.watch).slice(0, MAX_WATCH).map((watch) => ({
      ...watch,
      when: when(watch.last?.t),
      events: timed(watch.events),
      kept: timed(watch.kept),
    })),
    scan: hub.scan && typeof hub.scan === "object"
      ? {
        when: when(hub.scan.t),
        devices: (Array.isArray(hub.scan.devices) ? hub.scan.devices : []).slice(0, MAX_SCAN)
          .filter((device) => device !== null && typeof device === "object"),
      }
      : null,
    setup: setup && {
      id: String(setup.id ?? ""),
      cmd: String(setup.cmd ?? ""),
      state: String(setup.state ?? ""),
      error: typeof setup.error === "string" ? setup.error : null,
      devices: (Array.isArray(setup.devices) ? setup.devices : []).slice(0, MAX_STATIONS).map((device) => ({
        key: String(device?.key ?? ""),
        name: String(device?.name ?? ""),
        model: String(device?.model ?? ""),
        ok: device?.ok === true,
        note: typeof device?.note === "string" ? device.note : null,
        linked: device?.linked === true,
        watched: device?.watched === true,
      })),
    },
  }
}

// The stations of a state. A state that is old makes each station not
// online: the page then tells that the numbers are the last numbers.
export function stationsOf(state, now) {
  if (!state || state.v !== 1 || !Array.isArray(state.stations) || state.stations.length > MAX_STATIONS) return null
  if (typeof state.t !== "number") return null
  const old = now - state.t > STALE
  return state.stations.map((station) =>
    station !== null && typeof station === "object" ? {...station, online: station.online === true && !old} : station,
  )
}

// The cloud of a hub, for the link to a maker (maker_link.js): the same
// answers as a call of the relay of Pecron. control() asks the hub to
// change a part of a station: the AC or DC outlets (on is true or false),
// or the speed of the AC charge (on is the speed in %). Its answer has the
// id of the command: the state of the hub tells the end of the change
// with the same id (hubOf). update() asks the hub, through the relay, to update itself:
// the hub takes only a release of the app (tools/diy-hub/update.go).
// command() sends a command, for example the devices of an account to
// link (tools/diy-hub/command.go).
export function hubCloud(deps, code) {
  let derived = null
  const keysOf = () => (derived ??= keys(deps.subtle, code))
  return {
    async stations(signal) {
      const k = await keysOf()
      const response = await deps.fetch(`/hub/${k.home}`, {credentials: "omit", cache: "no-store", signal}).catch(() => null)
      if (!response) return {ok: false, error: signal?.aborted ? "timeout" : "offline"}
      // The hub sent no state since the relay started.
      if (response.status === 204) return {ok: false, error: "unreachable"}
      if (!response.ok) return {ok: false, error: "failed"}
      const bytes = new Uint8Array(await response.arrayBuffer())
      const state = await open(deps.subtle, k, bytes)
      // A state that the key does not open: a different key.
      if (!state) return {ok: false, error: "token"}
      const stations = stationsOf(state, deps.now())
      return stations ? {ok: true, body: {stations, hub: hubOf(state)}} : {ok: false, error: "failed"}
    },
    control(device, _name, part, on, signal) {
      const value = part === "charge" ? {value: on} : {on}
      return this.command({cmd: "control", keys: [device], part, ...value}, signal)
    },
    // Sends a command to the hub, sealed, through the relay. A command
    // has an id and the time of the page: the hub runs each id one time,
    // and only a recent one.
    async command(command, signal) {
      const k = await keysOf()
      const id = deps.id()
      const body = await sealCommand(deps.subtle, k, {...command, id, t: deps.now()})
      const response = await deps.fetch(`/hub/${k.home}/command`, {
        method: "POST",
        headers: {authorization: `Bearer ${k.write}`},
        body,
        credentials: "omit",
        cache: "no-store",
        signal,
      }).catch(() => null)
      if (!response) return {ok: false, error: signal?.aborted ? "timeout" : "offline"}
      if (response.status === 403) return {ok: false, error: "token"}
      // The id of the command: the state of the hub tells its end with it.
      return response.ok ? {ok: true, id} : {ok: false, error: "failed"}
    },
    async update(signal) {
      const k = await keysOf()
      const response = await deps.fetch(`/hub/${k.home}/update`, {
        method: "POST",
        headers: {authorization: `Bearer ${k.write}`},
        credentials: "omit",
        cache: "no-store",
        signal,
      }).catch(() => null)
      if (!response) return {ok: false, error: signal?.aborted ? "timeout" : "offline"}
      if (response.status === 403) return {ok: false, error: "token"}
      return response.ok ? {ok: true} : {ok: false, error: "failed"}
    },
  }
}
