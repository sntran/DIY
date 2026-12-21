// The relay of a home hub (docs/design.md, "The home hub"). A hub at home
// sends the state of its devices to the relay. A page of the app reads it.
// The state is sealed (AES-GCM) with a key that only the hub and the
// devices of the person have: the relay cannot read it.
//
// - POST /hub/<home>: the hub sends a sealed state. It proves that it has
//   the key: its write key hashes to the id of the home. The answer tells
//   if a page read the state in the last WATCH_WINDOW, so that the hub
//   sends less when nobody looks.
// - GET /hub/<home>: a page reads the last sealed state.
// - POST /hub/<home>/update: a page asks the hub to update itself, with
//   the write key, which it makes from the pairing code. The next answer
//   to the hub tells it (update: true). The hub takes only a release of
//   the repository, so the relay can only ask it to look.
// - POST /hub/<home>/command: a page sends a command to the hub (for
//   example the devices of an account to link), sealed with the key of
//   the hub, with the write key. The next answer to the hub has the
//   commands that wait (commands: [base64url]). The relay cannot read
//   them, keeps MAX_COMMANDS at most, and keeps them in memory only.
//
// One Durable Object for each home keeps the last state in its memory
// only: never in its storage. A new deploy, or an object that Cloudflare
// stops, loses it, and the next state of the hub comes in a few seconds.

// The id of a home: 22 characters of base64url (16 bytes and 4 bits of a
// SHA-256 hash).
export const HOME = /^[A-Za-z0-9_-]{22}$/
// The longest sealed state, the shortest time between two states of a
// hub, and the time that a read of a page counts as a page that looks.
export const MAX_STATE = 64 * 1024
export const MIN_GAP = 1_000
export const WATCH_WINDOW = 60_000
// The longest sealed command, and the most commands that wait for the hub.
export const MAX_COMMAND = 8 * 1024
export const MAX_COMMANDS = 8

const json = (status, body) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {"content-type": "application/json", "cache-control": "no-store"},
  })

const base64url = (bytes) =>
  btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "")

// The id of the home of a write key (base64url): the first 22 characters
// of the base64url of its SHA-256 hash.
export async function homeOf(writeKey, subtle = crypto.subtle) {
  const hash = new Uint8Array(await subtle.digest("SHA-256", new TextEncoder().encode(writeKey)))
  return base64url(hash).slice(0, 22)
}

// The route of the Worker: a request of /hub/<home> goes to the object of
// the home. Else null, and the app serves the request.
export function route(request, env) {
  const match = new URL(request.url).pathname.match(/^\/hub\/([^/]*)(?:\/update|\/command)?$/)
  if (!match) return null
  if (!HOME.test(match[1])) return Promise.resolve(json(404, {error: "home"}))
  const stub = env.HUB.get(env.HUB.idFromName(match[1]))
  return stub.fetch(request)
}

// The object of one home.
export class HubRelay {
  constructor(ctx, env, deps = {}) {
    this.now = deps.now ?? (() => Date.now())
    this.subtle = deps.subtle ?? crypto.subtle
    this.state = null // the last sealed state (bytes), in memory only
    this.sent = -Infinity // the time of the last state of the hub
    this.read = -Infinity // the time of the last read of a page
    this.ask = false // a page asked the hub to update
    this.commands = [] // the sealed commands of the pages, in base64url
  }

  async fetch(request) {
    const [, , home, action] = new URL(request.url).pathname.split("/")
    if (action === "update") {
      if (request.method !== "POST") return json(405, {error: "method"})
      if (!(await this.allowed(request, home))) return json(403, {error: "key"})
      this.ask = true
      return json(202, {asked: true})
    }
    if (action === "command") {
      if (request.method !== "POST") return json(405, {error: "method"})
      if (!(await this.allowed(request, home))) return json(403, {error: "key"})
      const body = new Uint8Array(await request.arrayBuffer())
      if (body.length === 0 || body.length > MAX_COMMAND) return json(413, {error: "big"})
      if (this.commands.length >= MAX_COMMANDS) return json(429, {error: "full"})
      this.commands.push(base64url(body))
      return json(202, {queued: true})
    }
    if (request.method === "GET") return this.get()
    if (request.method === "POST") return this.post(request, home)
    return json(405, {error: "method"})
  }

  // The write key of the request hashes to the home.
  async allowed(request, home) {
    const auth = request.headers.get("authorization") ?? ""
    const key = auth.startsWith("Bearer ") ? auth.slice(7) : ""
    return Boolean(key) && key.length <= 100 && (await homeOf(key, this.subtle)) === home
  }

  get() {
    this.read = this.now()
    if (!this.state) return new Response(null, {status: 204, headers: {"cache-control": "no-store"}})
    return new Response(this.state, {
      headers: {"content-type": "application/octet-stream", "cache-control": "no-store"},
    })
  }

  async post(request, home) {
    if (!(await this.allowed(request, home))) return json(403, {error: "key"})
    const now = this.now()
    if (now - this.sent < MIN_GAP) return json(429, {error: "fast"})
    const length = Number(request.headers.get("content-length"))
    if (length > MAX_STATE) return json(413, {error: "big"})
    const body = new Uint8Array(await request.arrayBuffer())
    if (body.length === 0 || body.length > MAX_STATE) return json(413, {error: "big"})
    this.state = body
    this.sent = now
    const update = this.ask
    const commands = this.commands
    this.ask = false
    this.commands = []
    return json(200, {watched: now - this.read < WATCH_WINDOW, update, commands})
  }
}
