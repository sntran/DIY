// The hook Top: a new page starts at its top. All the pages are one
// LiveView, and a patch keeps the scroll of the page before it. The
// element has data-page (the page and its step). When it changes, the
// window goes to the top.
//
// After a reconnect (for example when the person comes back to the tab),
// a new LiveView shows the page "load" until the build comes back. That is
// not a new page: the hook keeps the scroll of the page before it, and
// gives it back when the same page comes back.
const LOAD = "load"

export const topHook = {
  mounted() {
    this.page = this.el.getAttribute("data-page")
    this.kept = null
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
  },
}
