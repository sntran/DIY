// The direct link to the cloud of the maker of a power station, for a
// person with no Home Assistant. The design tells it ("The direct link to
// a maker"). The token or the keys of the person stay on the device
// (IndexedDB). A page cannot call the cloud of Pecron: each call goes
// through the relay of the app (DIYWeb.RelayController), and the relay
// keeps no token. The page calls the cloud of EcoFlow directly
// (ecoflow.js): the keys never go to the server of the app.
//
// The hook reads the stations of the account (a poll) at the start, and
// then each POLL_WAIT while the page shows. A switch of the page sends a
// control of the AC or DC outlets of a station. Six rules come from the
// TLA+ model specs/MakerLink.tla:
// - The generation: a new token or a disconnect starts a new generation.
//   An answer of an old generation changes nothing.
// - One poll at a time: a timer while a poll waits does nothing. The next
//   timer polls.
// - A poll after a control: the end of a control starts a poll. While a
//   poll waits, it marks a poll "again" for the end of that poll.
// - The timeout: the wait for an answer, also for its body, ends after
//   ANSWER_WAIT. The hook never waits for ever (the property Live).
// - The end after the poll: the end of a control with no error goes to
//   the LiveView after the answer of the next poll (EndNew). Until then,
//   the switch waits: it does not show the state from before the control.
//   An end with an error goes at once.
// - The wait for the station (EcoFlow): a station of EcoFlow can apply a
//   command after its answer. The end of a control with no error waits
//   APPLY_WAIT, and then goes with the next poll. The model takes that the
//   station applies the command in this wait. A slower station shows the
//   state from before the control until a later poll.
//
// The hook tells the LiveView (DIYWeb.MakerLink): "maker:status" (the
// state of the link), "maker:stations" (the stations of the account) and
// "maker:control_done" (the end of a control).

import {ecoflowCloud, family, HOSTS} from "./ecoflow.js"
import {clean as cleanHub, hubCloud, validCode} from "./hub.js"

// The wait for a station of EcoFlow to apply a command. The client
// TarasKhust/ecoflow-api-mqtt waits 3 seconds before it reads the state
// again.
export const APPLY_WAIT = 3_000
// The wait between two reads of a home hub: the hub sends its state each
// few seconds (docs/design.md, "The home hub").
export const HUB_POLL_WAIT = 5_000
// The longest wait for a home hub to tell the end of a change: the hub
// gets the command at its next send, and then reads the station again.
export const HUB_CONTROL_WAIT = 90_000
// The errors of a change that a hub tells (tools/diy-hub/control.go), as
// the errors of the page.
const HUB_ERRORS = {refused: "refused", unchanged: "unchanged", unknown: "unknown", offline: "station", busy: "station"}
// The makers. Pecron: the path of the relay, and the start of a token of
// its portal ("phk_"). EcoFlow: its cloud for the page (ecoflow.js), with
// the region and the two keys of the person, and the wait for a station.
// A home hub (hub.js): its sealed state on the relay of the app, opened on
// the page with the pairing code of the hub.
export const MAKERS = {
  pecron: {relay: "/relay/pecron", prefix: "phk_"},
  ecoflow: {cloud: ecoflowCloud, settle: APPLY_WAIT, valid: validKeys},
  hub: {cloud: hubCloud, valid: validCode, clean: cleanHub, poll: HUB_POLL_WAIT, update: true},
}
// The wait between two polls, and the longest wait for an answer.
export const POLL_WAIT = 30_000
export const ANSWER_WAIT = 20_000
// The database of the tokens, and the channel of the news of the tabs.
export const DB = "diy-makers"
export const STORE = "tokens"
export const CHANNEL = "diy.makers"
// The longest token.
export const MAX_TOKEN = 512

// A key: printable characters with no space.
const validKey = (key) => typeof key === "string" && key.length <= MAX_TOKEN && /^[\x21-\x7e]+$/.test(key)

// The keys of EcoFlow: a region of HOSTS, an access key and a secret key.
function validKeys(token) {
  return token !== null && typeof token === "object" && Object.hasOwn(HOSTS, token.region) &&
    validKey(token.accessKey) && validKey(token.secretKey)
}

// True for a token of a maker. A token of Pecron has its start, then more
// characters. The keys of EcoFlow and the pairing code of a hub have their
// own check (valid).
export function validToken(maker, token) {
  if (MAKERS[maker].valid) return MAKERS[maker].valid(token)
  return validKey(token) && token.startsWith(MAKERS[maker].prefix) && token.length > MAKERS[maker].prefix.length
}

// The value of the form of a card, with no spaces at the two ends.
const cleaned = (value) => typeof value === "string" ? value.trim()
  : value !== null && typeof value === "object"
    ? {region: value.region, accessKey: value.accessKey?.trim(), secretKey: value.secretKey?.trim()}
    : null

// Two tokens are the same: the store gives a new object for each read.
const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null)

export class MakerLink {
  // deps: the maker, the store of the tokens, fetch, and push (to the
  // LiveView). Also notify (the news for the other tabs), visible (the
  // page shows), and the timers. For EcoFlow, also subtle (WebCrypto),
  // nonce() and now(). For a home hub, also id() (the id of a command).
  constructor(deps) {
    Object.assign(this, deps)
    this.relay = MAKERS[this.maker].relay
    this.cloud = MAKERS[this.maker].cloud
    this.settle = MAKERS[this.maker].settle ?? 0
    this.pollWait = MAKERS[this.maker].poll ?? POLL_WAIT
    this.token = null
    this.generation = 0
    this.busy = false
    this.again = false
    this.waiting = false
    this.timer = null
    this.state = "loading"
    this.error = null
    this.stations = null
    this.stopped = false
    this.ends = []
    // The calls that wait for an answer, and the region of the last keys.
    this.calls = new Set()
    this.region = null
    // The changes that a home hub has to tell the end of: id -> {end, at}.
    this.hubWaits = new Map()
    // The last sign-in of a hub to the account of a maker, until the hub
    // tells its end: {id, email, password}. The password stays in this
    // memory only, for the browser to keep it after a good sign-in.
    this.signIn = null
  }

  // Reads the token of the store, and starts the link.
  async start() {
    const generation = this.generation
    const token = await this.read()
    if (generation === this.generation) this.use(token)
  }

  // The token of the store. A value that is not a token is no token (for
  // example a value of a different version of the app). It goes to no
  // host, and it goes from the store.
  async read() {
    try {
      const token = await this.store.get(this.maker)
      if (token === null || validToken(this.maker, token)) return token
      await this.store.delete(this.maker)
      return null
    } catch {
      return null
    }
  }

  // A new generation, with a token or with none (a disconnect). The calls
  // of the old generation stop, and the page forgets its stations. A
  // stopped link (a page that goes) does nothing.
  use(token) {
    if (this.stopped) return
    this.generation += 1
    this.stopCalls()
    this.signIn = null
    this.token = token
    if (token?.region) this.region = token.region
    this.busy = false
    this.again = false
    this.waiting = false
    this.ends = []
    this.hubWaits = new Map()
    this.clearTimer(this.timer)
    this.timer = null
    this.stations = null
    this.push("maker:stations", {maker: this.maker, stations: null})
    if (token) {
      this.status("connecting")
      this.poll()
    } else {
      this.status("none")
    }
  }

  status(state, error = null) {
    this.state = state
    this.error = error
    this.push("maker:status", this.statusPayload())
  }

  // The state of the link. For EcoFlow, it also has the region of the last
  // keys (not a key), so that the form shows it again.
  statusPayload() {
    const payload = {maker: this.maker, state: this.state, error: this.error}
    return this.cloud ? {...payload, region: this.region} : payload
  }

  // The key Connect, with the token or the keys of the form. The fields
  // go empty.
  async connect(value) {
    const token = (MAKERS[this.maker].clean ?? cleaned)(value)
    if (!validToken(this.maker, token)) return this.status(this.token ? this.state : "none", "format")
    try {
      await this.store.put(this.maker, token)
    } catch {
      return this.status(this.token ? this.state : "none", "storage")
    }
    this.use(token)
    this.notify()
  }

  async disconnect() {
    try {
      await this.store.delete(this.maker)
    } catch {
      // The token stays in the store, but this tab forgets it.
    }
    this.use(null)
    this.notify()
  }

  // A different tab changed the token.
  async news() {
    const token = await this.read()
    if (!same(token, this.token)) this.use(token)
  }

  // Reads the stations, one poll at a time. The next poll comes after
  // POLL_WAIT, when the page shows. A refused token stops the polls.
  async poll() {
    if (!this.token || this.busy) return
    this.clearTimer(this.timer)
    this.timer = null
    this.busy = true
    const generation = this.generation
    // The ends of the controls before this poll go after its answer. When
    // the poll fails, they go too, and the page tells that it has no link.
    const ends = this.ends
    this.ends = []
    const answer = this.cloud
      ? await this.direct((cloud, signal) => cloud.stations(signal, this.stations))
      : await this.call("GET", "/stations")
    if (generation !== this.generation) return
    if (answer.ok && Array.isArray(answer.body?.stations)) {
      this.stations = answer.body.stations
      this.push("maker:stations", {maker: this.maker, stations: this.stations})
      // A home hub tells its version and the state of the last command.
      if (answer.body.hub !== undefined) {
        this.push("maker:hub", {maker: this.maker, hub: answer.body.hub})
        this.signedIn(answer.body.hub)
      }
      this.status("connected")
    } else {
      this.status(answer.error === "token" ? "refused" : "offline", answer.error ?? "failed")
    }
    ends.forEach((end) => this.push("maker:control_done", end))
    this.hubEnds(answer.ok ? answer.body?.hub?.controls : null)
    this.busy = false
    if (this.again) {
      this.again = false
      return this.poll()
    }
    // A refused token, and a page that cannot sign ("crypto"), stop the
    // polls: a new try cannot work.
    if (this.state !== "refused" && this.error !== "crypto") this.timer = this.setTimer(() => this.tick(), this.pollWait)
  }

  // The changes that a home hub tells the end of (hubOf of hub.js) go to
  // the LiveView, after the stations of the same poll. A change with no
  // end after HUB_CONTROL_WAIT ends with "timeout".
  hubEnds(controls) {
    for (const [id, wait] of this.hubWaits) {
      const control = Array.isArray(controls) ? controls.find((one) => one.id === id) : null
      let error
      if (control?.state === "done") error = null
      else if (control?.state === "failed") error = HUB_ERRORS[control.error] ?? "failed"
      else if (this.now() - wait.at > HUB_CONTROL_WAIT) error = "timeout"
      else continue
      this.hubWaits.delete(id)
      this.push("maker:control_done", {...wait.end, error})
    }
  }

  // The timer: a poll when the page shows. Else the poll waits for the
  // page (shown()).
  tick() {
    this.timer = null
    if (this.visible()) this.poll()
    else this.waiting = true
  }

  shown() {
    if (!this.waiting) return
    this.waiting = false
    this.poll()
  }

  // Turns the AC or DC outlets of a station on or off. A poll reads the new
  // state, and the end goes to the LiveView with it. For EcoFlow, that poll
  // starts APPLY_WAIT after the answer. The maker can refuse the token for a
  // control ("denied"), and the token can still read. On the portal of
  // Pecron, the person can turn off the controls (the option "Allow HA to
  // send control commands"). So the poll tells if the maker refuses the
  // token. A home hub tells the end of a change in a later state: the end
  // waits for it (hubEnds). For a hub, on can be the speed of the AC charge
  // (the part "charge").
  async control(device, part, on) {
    const generation = this.generation
    if (!this.token) return this.push("maker:control_done", {maker: this.maker, device, part, error: "failed"})
    const name = family(this.stations?.find((station) => station.id === device)?.model)
    const answer = this.cloud
      ? await this.direct((cloud, signal) => cloud.control(device, name, part, on, signal))
      : await this.call("POST", `/command/${encodeURIComponent(device)}`, {part, on})
    if (generation !== this.generation) return
    const error = answer.ok ? null : answer.error === "token" ? "denied" : answer.error
    const end = {maker: this.maker, device, part, error}
    if (error) {
      this.push("maker:control_done", end)
      this.after(null)
    } else if (answer.id) {
      this.hubWaits.set(answer.id, {end, at: this.now()})
      this.after(null)
    } else if (this.settle) {
      this.setTimer(() => { if (generation === this.generation) this.after(end) }, this.settle)
    } else {
      this.after(end)
    }
  }

  // Asks a home hub to update itself (hub.js). The end goes to the
  // LiveView ("maker:update_done"). It does not change the polls.
  async update() {
    const generation = this.generation
    const answer = this.token && MAKERS[this.maker].update
      ? await this.direct((cloud, signal) => cloud.update(signal))
      : {ok: false, error: "failed"}
    if (generation !== this.generation) return
    this.push("maker:update_done", {maker: this.maker, error: answer.ok ? null : answer.error})
  }

  // Sends a command to a home hub (hub.js): a sign-in to the account of a
  // maker, or the devices to link or to unlink. The end goes to the
  // LiveView ("maker:command_done"), and the next polls show what the hub
  // did ("maker:hub"). A poll comes soon after.
  async command(command) {
    const generation = this.generation
    // The page shows that the command goes, also for a sign-in, which goes
    // to the hook only (the LiveView never has the password).
    this.push("maker:command_start", {maker: this.maker, cmd: command.cmd})
    const answer = this.token && MAKERS[this.maker].update
      ? await this.direct((cloud, signal) => cloud.command(command, signal))
      : {ok: false, error: "failed"}
    if (generation !== this.generation) return
    // The id of a command that went: the page waits for the hub to tell
    // its end (the part "setup" of the state, with the same id).
    const end = {maker: this.maker, cmd: command.cmd, error: answer.ok ? null : answer.error}
    this.push("maker:command_done", answer.ok ? {...end, id: answer.id} : end)
    if (command.cmd === "sign_in") {
      this.signIn = answer.ok ? {id: answer.id, email: command.email, password: command.password} : null
    }
    if (answer.ok) this.after(null)
  }

  // The end of a sign-in of the hub, in its state. After a good sign-in,
  // the browser offers to keep the email and the password in its password
  // manager (saveSignIn), so it fills them the next time. The hub and the
  // server of the app never keep the password. After the end, the page
  // forgets the password.
  signedIn(hub) {
    const setup = hub?.setup
    if (!this.signIn || setup?.id !== this.signIn.id || !["done", "failed"].includes(setup.state)) return
    if (setup.state === "done") this.saveSignIn?.(this.signIn.email, this.signIn.password)
    this.signIn = null
  }

  // After a control: its end (with no error) waits for the next poll. A
  // poll starts, or a poll "again" while a poll waits.
  after(end) {
    if (end) this.ends.push(end)
    if (this.busy) this.again = true
    else this.poll()
  }

  // The wait for the answer of a call (run). It ends after ANSWER_WAIT, or
  // when a new generation starts: the signal then stops the call, also the
  // body of its answer. Then the answer is the error "timeout".
  async wait(run) {
    const abort = new AbortController()
    const timer = this.setTimer(() => abort.abort(), ANSWER_WAIT)
    this.calls.add(abort)
    const answer = await run(abort.signal)
    this.clearTimer(timer)
    this.calls.delete(abort)
    return abort.signal.aborted ? {ok: false, error: "timeout"} : answer
  }

  stopCalls() {
    this.calls.forEach((abort) => abort.abort())
    this.calls.clear()
  }

  // A call of the relay, with the token. It gives {ok, body} or {ok: false,
  // error}. The errors: "token" (the maker refuses the token), "unreachable"
  // (no answer of the maker), "offline" (no answer of the relay), "timeout"
  // and "failed".
  call(method, path, body = null) {
    return this.wait(async (signal) => {
      const response = await this.fetch(this.relay + path, {
        method,
        headers: {authorization: `Bearer ${this.token}`, ...(body ? {"content-type": "application/json"} : {})},
        body: body ? JSON.stringify(body) : undefined,
        credentials: "omit",
        cache: "no-store",
        signal,
      }).catch(() => null)
      const json = response ? await response.json().catch(() => null) : null
      if (!response) return {ok: false, error: "offline"}
      if (response.ok) return {ok: true, body: json}
      return {ok: false, error: ["token", "unreachable"].includes(json?.error) ? json.error : "failed"}
    })
  }

  // A call of the cloud of the maker (EcoFlow), from the page, with the
  // keys. It has the same wait as a call of the relay, and the same
  // answers. With no WebCrypto (a page with no https), the page cannot
  // sign a request ("crypto"). A call that throws an error is "failed".
  direct(run) {
    if (!this.subtle) return Promise.resolve({ok: false, error: "crypto"})
    const cloud = this.cloud({fetch: this.fetch, subtle: this.subtle, nonce: this.nonce, now: this.now, id: this.id}, this.token)
    return this.wait((signal) => run(cloud, signal).catch(() => ({ok: false, error: "failed"})))
  }

  // A new LiveView (after a reconnect) gets the state and the stations.
  report() {
    this.push("maker:status", this.statusPayload())
    this.push("maker:stations", {maker: this.maker, stations: this.stations})
  }

  stop() {
    this.stopped = true
    this.generation += 1
    this.stopCalls()
    this.signIn = null
    this.clearTimer(this.timer)
    this.timer = null
  }
}

// The store of the tokens in IndexedDB: one token for each maker.
export function tokenStore(factory) {
  let connection = null
  const connect = () => {
    if (!connection) {
      connection = new Promise((resolve, reject) => {
        const request = factory.open(DB, 1)
        request.onupgradeneeded = () => request.result.createObjectStore(STORE)
        request.onsuccess = () => {
          request.result.onclose = () => { connection = null }
          resolve(request.result)
        }
        request.onerror = () => reject(request.error)
      })
      connection.catch(() => { connection = null })
    }
    return connection
  }
  const run = (mode, act) => connect().then((db) => new Promise((resolve, reject) => {
    const tx = db.transaction(STORE, mode)
    const request = act(tx.objectStore(STORE))
    tx.oncomplete = () => resolve(request.result ?? null)
    tx.onabort = () => reject(tx.error)
  }))
  return {
    get: (maker) => run("readonly", (store) => store.get(maker)),
    put: (maker, token) => run("readwrite", (store) => store.put(token, maker)),
    delete: (maker) => run("readwrite", (store) => store.delete(maker)),
    // Closes the connection, when the page goes.
    close: () => {
      const open = connection
      connection = null
      open?.then((db) => db.close(), () => {})
    },
  }
}

// The hook of the page: one link for each maker. The key Connect of a card
// sends the DOM event "maker:connect" (JS.dispatch/1) with its form: the
// token goes to the hook, not to the LiveView.
export function makerLinkHook(deps) {
  return {
    mounted() {
      const parts = deps()
      this.parts = parts
      const push = (event, payload) => this.pushEvent(event, payload, () => {})
      this.links = Object.fromEntries(Object.keys(MAKERS).map((maker) =>
        [maker, new MakerLink({...parts, maker, push, notify: () => parts.notify(maker)})]))
      const link = (maker) => this.links[maker]
      this.handleEvent("maker:disconnect", ({maker}) => link(maker)?.disconnect())
      this.handleEvent("maker:update", ({maker}) => link(maker)?.update())
      // The devices to link to a hub, to unlink, to give a new key, or to
      // watch from the router (the LiveView has no secret of them: their
      // device keys only).
      this.handleEvent("maker:hub_command", ({cmd, keys}) => {
        if (["link", "unlink", "new_key", "watch", "unwatch"].includes(cmd) && Array.isArray(keys)) {
          link("hub").command({cmd, keys: keys.filter((key) => typeof key === "string")})
        }
        // The scan of the network of the router: no keys.
        if (cmd === "scan") link("hub").command({cmd})
      })
      // The rules of the person for a hub: the LiveView checks them, and the
      // hub checks them again (tools/diy-hub/rules.go).
      // A rule with no time zone gets the time zone of the browser, for its
      // conditions of time.
      this.handleEvent("maker:hub_rules", ({rules}) => {
        if (!Array.isArray(rules)) return
        const tz = parts.timeZone?.() ?? null
        link("hub").command({cmd: "rules", rules: rules.map((rule) => rule?.tz ? rule : {...rule, tz})})
      })
      this.handleEvent("maker:control", ({maker, device, part, on, value}) => {
        if (typeof device !== "string") return
        if (["ac", "dc"].includes(part)) link(maker)?.control(device, part, on === true)
        // The speed of the AC charge: only a home hub changes it.
        else if (part === "charge" && maker === "hub" && Number.isInteger(value) && value >= 0 && value <= 100 && value % 10 === 0) {
          link(maker).control(device, part, value)
        }
      })
      this.unlisten = parts.listen({
        connect: (maker, token) => link(maker)?.connect(token),
        // The sign-in to the account of a maker for a hub: the password
        // goes to the hub, sealed, never to the LiveView.
        signIn: (account) => link("hub").command({cmd: "sign_in", ...account}),
        news: (maker) => link(maker)?.news(),
        shown: () => Object.values(this.links).forEach((one) => one.shown()),
      })
      Object.values(this.links).forEach((one) => one.start())
      // A link of the page of a hub: /inside#hub=<pairing code> (or
      // /settings#hub= from an older hub). The code stays on the device
      // (the address after "#" goes to no server). The LiveView then opens
      // the home hub of the house ("maker:paired").
      const code = parts.pairing?.()
      if (code) {
        link("hub").connect(code)
        push("maker:paired", {})
      }
    },
    reconnected() { Object.values(this.links).forEach((one) => one.report()) },
    destroyed() {
      this.unlisten()
      Object.values(this.links).forEach((one) => one.stop())
      this.parts.close()
    },
  }
}

// The parts of the browser for the hook.
export function makerParts(window) {
  const channel = typeof window.BroadcastChannel === "function" ? new window.BroadcastChannel(CHANNEL) : null
  const store = tokenStore(window.indexedDB)
  return {
    store,
    // The page goes: the channel and the database close.
    close: () => {
      channel?.close()
      store.close()
    },
    fetch: (...args) => window.fetch(...args),
    subtle: window.crypto?.subtle,
    // The nonce of a request of EcoFlow: 6 random digits, as
    // TarasKhust/ecoflow-api-mqtt sends.
    nonce: () => String(100_000 + (window.crypto.getRandomValues(new Uint32Array(1))[0] % 900_000)),
    // The id of a command to a hub: 12 random bytes in hex.
    id: () => Array.from(window.crypto.getRandomValues(new Uint8Array(12)), (b) => b.toString(16).padStart(2, "0")).join(""),
    now: () => Date.now(),
    // The time zone of the browser (IANA), for the rules of a hub.
    timeZone: () => window.Intl?.DateTimeFormat().resolvedOptions().timeZone ?? null,
    // The pairing code of a hub in the address (#hub=…), once: the address
    // then goes back to the page with no code.
    pairing: () => {
      const hash = window.location.hash
      if (!hash.startsWith("#hub=")) return null
      window.history.replaceState(null, "", window.location.pathname + window.location.search)
      return hash.slice(5)
    },
    notify: (maker) => channel?.postMessage(maker),
    // The password manager of the browser keeps a sign-in that worked
    // (the Credential Management API, in Chrome and Edge). Another browser
    // keeps nothing.
    saveSignIn: (email, password) => {
      if (!window.PasswordCredential || !window.navigator?.credentials) return
      window.navigator.credentials.store(new window.PasswordCredential({id: email, password, name: email}))
        .catch(() => {})
    },
    visible: () => window.document.visibilityState !== "hidden",
    setTimer: (f, ms) => window.setTimeout(f, ms),
    clearTimer: (id) => window.clearTimeout(id),
    // The key Connect (with the form of its card), the news of the other
    // tabs, and the page that shows again.
    listen: ({connect, signIn, news, shown}) => {
      // The form of Pecron has a token. The form of EcoFlow has the region
      // and the two keys.
      const onConnect = (event) => {
        const field = (name) => event.target.elements.namedItem(name)
        const value = field("token") ? field("token").value
          : {region: field("region")?.value, accessKey: field("access_key")?.value, secretKey: field("secret_key")?.value}
        connect(event.target.dataset.maker, value)
        for (const name of ["token", "access_key", "secret_key"]) if (field(name)) field(name).value = ""
      }
      // The form of a hub: the account of a maker, for the hub to sign in.
      const onSignIn = (event) => {
        const field = (name) => event.target.elements.namedItem(name)
        signIn({maker: field("maker")?.value, region: field("region")?.value, email: field("email")?.value?.trim(),
          password: field("password")?.value})
        if (field("password")) field("password").value = ""
      }
      const onShown = () => { if (window.document.visibilityState !== "hidden") shown() }
      if (channel) channel.onmessage = (event) => news(event.data)
      window.addEventListener("maker:connect", onConnect)
      window.addEventListener("maker:hub_sign_in", onSignIn)
      window.document.addEventListener("visibilitychange", onShown)
      return () => {
        if (channel) channel.onmessage = null
        window.removeEventListener("maker:connect", onConnect)
        window.removeEventListener("maker:hub_sign_in", onSignIn)
        window.document.removeEventListener("visibilitychange", onShown)
      }
    },
  }
}
