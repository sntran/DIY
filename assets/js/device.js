// The build stays on the device: in IndexedDB, in the browser of the user.
// The server keeps no copy. The LiveView of the page holds the build while
// the page is open, and sends each new build to this hook.
//
// The protocol (docs/design.md, "The build on the device", and the TLA+
// model specs/Device.tla):
//
// - At the mount and after each reconnect, the hook reads the store and
//   sends the text and its stamp ("device:restore"). The read waits for the
//   saves before it, and a new read replaces an old one. failed is true when
//   the read failed: then the LiveView does not know what the store has.
// - After each change, the LiveView sends "device:save" with the new text,
//   the base (the stamp of the stored build that the change comes from) and
//   its epoch. The hook takes the saves in order. For each one, it reads and
//   writes in one transaction (compare and set): it writes only if the
//   stored stamp is the base. Else it sends "device:conflict" with the
//   stored text, its stamp and the epoch of the save.
// - In the transaction of a write, the hook tells the other tabs with a
//   BroadcastChannel. The hook of each other tab then reads the store in
//   its queue, and sends "device:changed" with that build. IndexedDB runs
//   that read after the write. After the write, the hook sends
//   "device:saved". copy is true when the hook kept a copy of the stored
//   text and the LiveView did not ask for it.
// - When a save fails, the hook sends "device:error" with the base of that
//   save: the next save comes from the same stored build.
//
// The hook sends what it sees of the store in the order that it sees it: a
// conflict goes at once, in the transaction, before a different tab can
// write. IndexedDB runs the transactions of all the tabs one at a time, so
// the compare and set is atomic. (localStorage is not: each process of
// the browser can keep its own copy.)

export const DB = "diy"
export const STORE = "build"
export const KEY = "build"
export const BACKUP = "backup"
export const CHANNEL = "diy.build"

// The server closes the connection for a frame of more than 1 MiB
// (max_frame_size in lib/diy_web/endpoint.ex), and the Worker gives it each
// message as one frame. MAX_TEXT is the largest size of a stored text in a
// message, in bytes: it leaves some space for the other parts of the message.
export const MAX_TEXT = 1000 * 1000

// The form of a stamp. The app makes stamps of 16 of these characters.
const STAMP = /^[\w-]{1,64}$/

// Half of a character pair: the server cannot decode a message with it.
const HALF = /\p{Surrogate}/u

// The stamp of a stored text: "" for no text, or for a text with no stamp.
// A value with a different form is not a stamp of the app.
export function stampOf(text) {
  if (typeof text !== "string") return ""
  try {
    const build = JSON.parse(text)
    const stamp = build && build.stamp
    return typeof stamp === "string" && STAMP.test(stamp) ? stamp : ""
  } catch {
    return ""
  }
}

// The stored value for a message to the LiveView: the text, or null for an
// empty store. false tells that the LiveView cannot read the value: it is
// not a text, or the server does not take a message with it. Without this
// rule, the server closes the connection, and the page connects again with
// the same message, with no end.
export function textOf(stored) {
  if (stored === null) return null
  if (typeof stored !== "string" || HALF.test(stored)) return false
  return new TextEncoder().encode(JSON.stringify(stored)).length <= MAX_TEXT ? stored : false
}

const message = (error) => String(error && error.message || error)

// Opens the database of the build.
export function open(factory) {
  return new Promise((resolve, reject) => {
    const request = factory.open(DB, 1)
    request.onupgradeneeded = () => request.result.createObjectStore(STORE)
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
}

// The store of the build in IndexedDB: read() gives the stored text, or the
// value of a different key (BACKUP: the old copy). save(message, report,
// notify) does the compare and set. report gets the result at the time of
// the observation: {conflict, stamp} in the transaction, {saved, copy} or
// {error, stamp} at its end. copy: the store kept a copy of the stored text,
// and the message did not ask for it. notify runs in the transaction of a
// write.
//
// The store opens the database at the first use. The browser closes it
// when the user removes the data of the site: then the store opens it
// again, one time for each operation. The store closes the connection when
// a newer version of the app opens the database with a new version, so
// that the new version does not wait for this tab.
export function indexedStore(factory) {
  let connection = null

  const connect = () => {
    if (!connection) {
      connection = open(factory).then((db) => {
        db.onclose = () => { connection = null }
        db.onversionchange = () => {
          db.close()
          connection = null
        }
        return db
      })
      connection.catch(() => { connection = null })
    }
    return connection
  }

  // Runs task(db). A closed database gives InvalidStateError: then open it
  // again, and run the task one more time.
  const run = (task) => connect().then((db) => {
    try {
      return task(db)
    } catch (error) {
      if (error && error.name === "InvalidStateError") {
        connection = null
        return connect().then(task)
      }
      throw error
    }
  })

  return {
    connection: connect,

    read(key = KEY) {
      return run((db) => {
        const request = db.transaction(STORE, "readonly").objectStore(STORE).get(key)
        return new Promise((resolve, reject) => {
          request.onsuccess = () => resolve(request.result === undefined ? null : request.result)
          request.onerror = () => reject(request.error)
        })
      })
    },

    save({text, base, backup}, report, notify = () => {}) {
      let copy = false
      let done = false
      const end = (result) => {
        if (!done) {
          done = true
          report(result)
        }
      }
      return run((db) => {
        const tx = db.transaction(STORE, "readwrite")
        return new Promise((resolve) => {
          const store = tx.objectStore(STORE)
          const get = store.get(KEY)
          get.onsuccess = () => {
            const stored = get.result === undefined ? null : get.result
            const stamp = stampOf(stored)
            if (stamp !== base) {
              end({conflict: stored, stamp})
              return
            }
            // A text with no stamp has the base of an empty store. When the
            // read at the start failed, the LiveView does not know it. So
            // the hook always keeps a copy of it, and tells the LiveView.
            copy = stored !== null && !backup && stamp === ""
            if (stored !== null && (backup || copy)) store.put(stored, BACKUP)
            store.put(text, KEY)
            notify()
          }
          // After a conflict, end() has its result already.
          tx.oncomplete = () => {
            end({saved: stampOf(text), copy})
            resolve()
          }
          tx.onabort = () => {
            end({error: message(tx.error || "The browser stopped the save."), stamp: base})
            resolve()
          }
        })
      }).catch((error) => end({error: message(error), stamp: base}))
    },
  }
}

// A store that refuses each save: the browser gives no IndexedDB (for
// example with all the data of sites off). The page tells the user.
export function refusedStore(reason) {
  return {
    read: () => Promise.resolve(null),
    save({base}, report) {
      report({error: reason, stamp: base})
      return Promise.resolve()
    },
  }
}

// The store of a window: IndexedDB, or a refused store.
export function storeOf(win) {
  let factory
  try {
    factory = win.indexedDB
  } catch {
    factory = null
  }
  return factory
    ? indexedStore(factory)
    : refusedStore("The browser does not let this page keep data.")
}

// The LiveView hook. store() gives the store, and channel() gives a
// BroadcastChannel (or null), so that the tests can give fakes.
export function deviceHook({store, channel}) {
  return {
    mounted() {
      this.store = store()
      this.queue = Promise.resolve()
      this.restore()

      this.channel = channel()
      this.handleEvent("device:save", (save) =>
        this.enqueue((s) => s.save(save, (result) => this.report(result, save), () => this.tell())))

      // A write of a different tab: read the store, in the queue.
      if (this.channel) {
        this.channel.onmessage = () => this.enqueue((s) => s.read().then(
          (text) => this.push("device:changed", {text: textOf(text), stamp: stampOf(text)}),
          () => undefined))
      }
    },

    // A new LiveView after a reconnect: it waits for the build.
    reconnected() {
      this.restore()
    },

    destroyed() {
      if (this.channel) this.channel.close()
    },

    // Reads the store after the saves of the queue. A new read replaces the
    // reads before it: an old read can come before saves of the queue, and
    // then its build is old.
    restore() {
      const read = this.reads = (this.reads || 0) + 1
      this.enqueue((s) => {
        if (read !== this.reads) return undefined
        return s.read().then(
          (text) => this.push("device:restore", {text: textOf(text), stamp: stampOf(text)}),
          () => this.push("device:restore", {text: null, stamp: "", failed: true}))
      })
    },

    // Runs the tasks of the store one at a time, in order.
    enqueue(task) {
      this.queue = this.queue.then(() => task(this.store))
      return this.queue
    },

    // Tells the other tabs about a write, in its transaction.
    tell() {
      if (this.channel) this.channel.postMessage("write")
    },

    report(result, {epoch}) {
      if ("saved" in result) {
        this.push("device:saved", {stamp: result.saved, copy: result.copy})
      } else if ("conflict" in result) {
        this.push("device:conflict", {text: textOf(result.conflict), stamp: result.stamp, epoch})
      } else {
        this.push("device:error", {error: result.error, stamp: result.stamp, epoch})
      }
    },

    // A push while the socket is down goes nowhere: the restore after the
    // reconnect gives the build again.
    push(name, payload) {
      try {
        const sent = this.pushEvent(name, payload)
        if (sent && typeof sent.catch === "function") sent.catch(() => {})
      } catch {
        // The LiveView is not connected.
      }
    },
  }
}
