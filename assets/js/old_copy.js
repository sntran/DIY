// The hook OldCopy: the link in Settings that keeps a file of the old copy.
// When the page cannot read the stored build, the device keeps a copy of it
// (assets/js/device.js). The element is hidden until the device has a copy.
//
// The browser makes the file from the store, and the copy does not go to
// the server. So a copy that is too large for a message also gives a file.
//
// The element has phx-update="ignore", and the attribute data-saved: the
// stamp of the stored build. A save can make a copy. A new stamp calls
// updated(), and the hook reads the store again.
import {BACKUP} from "./device.js"

// The content of the file. The copy of a build is a text. For a different
// value, the file has its JSON.
export function fileOf(copy) {
  return new Blob([typeof copy === "string" ? copy : JSON.stringify(copy)], {type: "application/json"})
}

// store is the store of the build (storeOf in assets/js/device.js).
export function oldCopyHook(store) {
  return {
    mounted() {
      return this.show()
    },

    updated() {
      return this.show()
    },

    // A read can end after this.
    destroyed() {
      this.gone = true
      URL.revokeObjectURL(this.url)
    },

    // After an error, the element stays as it is.
    show() {
      return store.read(BACKUP).then((copy) => {
        if (this.gone) return
        const url = copy === null ? "" : URL.createObjectURL(fileOf(copy))
        URL.revokeObjectURL(this.url)
        this.url = url
        this.el.querySelector("a").href = url
        this.el.hidden = url === ""
      }).catch(() => {})
    },
  }
}
