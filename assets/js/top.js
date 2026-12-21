// The hook Top: a new page starts at its top. All the pages are one
// LiveView, and a patch keeps the scroll of the page before it. The
// element has data-page (the page and its step). When it changes, the
// window goes to the top.
//
// After a reconnect (for example when the person comes back to the tab),
// a new LiveView shows the page "load" until the build comes back. That is
// not a new page: the hook keeps the scroll of the page before it, and
// gives it back when the same page comes back.
//
// While the link to the server is down, and until the build comes back, a
// copy of the page covers it (the cover): the person does not see the page
// "load" and the house drawn again. A phone stops the link of a tab that
// is not in front, so this happens each time the person comes back to the
// tab. The cover takes no taps. It goes when the page comes back, or
// COVER_MAX ms after the reconnect. Then the root has data-restored for
// RESTORED ms: the stage of an item shows its item at once, with no flight
// (assets/js/stage.js).
const LOAD = "load"
export const COVER_MAX = 10000
export const RESTORED = 1500

export const topHook = {
  mounted() {
    this.page = this.el.getAttribute("data-page")
    this.kept = null
    this.cover = null
  },

  updated() {
    const page = this.el.getAttribute("data-page")
    const view = this.el.ownerDocument.defaultView
    if (page === LOAD) {
      if (this.page !== LOAD && this.kept === null) this.kept = view.scrollY
      return
    }
    if (page !== this.page) {
      view.scrollTo(0, 0)
    } else if (this.kept !== null) {
      view.scrollTo(0, this.kept)
    }
    this.kept = null
    this.page = page
    this.uncover()
  },

  // The link is down: a copy of the page covers it, at the same scroll.
  disconnected() {
    const doc = this.el.ownerDocument
    const root = this.el.closest("[data-phx-session]")
    if (this.cover || !root || this.page === LOAD) return
    const view = doc.defaultView
    const cover = doc.createElement("div")
    cover.className = "page-cover"
    cover.setAttribute("aria-hidden", "true")
    const copy = root.cloneNode(true)
    copy.removeAttribute("id")
    copy.style.top = `${-view.scrollY}px`
    cover.append(copy)
    doc.body.append(cover)
    this.cover = cover
  },

  // The link is back: the cover waits for the page, but not for ever.
  reconnected() {
    const cover = this.cover
    if (cover) this.el.ownerDocument.defaultView.setTimeout(() => this.cover === cover && this.uncover(), COVER_MAX)
  },

  uncover() {
    if (!this.cover) return
    const doc = this.el.ownerDocument
    this.cover.remove()
    this.cover = null
    doc.documentElement.setAttribute("data-restored", "")
    doc.defaultView.setTimeout(() => doc.documentElement.removeAttribute("data-restored"), RESTORED)
  },
}
