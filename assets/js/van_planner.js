// The hook VanPlanner: the planner of a Ford Transit in a frame of the page
// Van (priv/static/van-planner). The element has data-van (the id of the
// van) and data-plan (the plan in the build, a JSON text, or "null"). The
// frame and the page talk with messages of the same origin:
//
//   - "diy-van-ready" from the frame: the page gives it the plan of the van.
//   - "diy-van-plan" from the frame: a change. The page sends it to the
//     server (the event "van_plan") after a short wait, so a drag sends one
//     change, not a change for each step.
//   - "diy-van-height" from the frame: the height of its page. The frame
//     gets this height, so the page Van has one scroll bar.
//
// The frame sends its first plan before it is ready (the plan of its own
// start). The page does not keep that plan, because then a van with a plan
// gets the plan of the start.
export const WAIT = 600

export const vanPlannerHook = {
  mounted() {
    this.frame = this.el.querySelector("iframe")
    this.win = this.el.ownerDocument.defaultView
    this.van = this.el.getAttribute("data-van")
    this.ready = false
    this.last = null
    this.timer = null
    this.onMessage = (event) => this.message(event)
    this.win.addEventListener("message", this.onMessage)
  },

  updated() {
    const van = this.el.getAttribute("data-van")
    if (van === this.van) return
    this.flush()
    this.van = van
    if (this.ready) this.give()
  },

  destroyed() {
    this.flush()
    this.win.removeEventListener("message", this.onMessage)
  },

  message(event) {
    const data = event.data
    if (event.source !== this.frame.contentWindow || event.origin !== this.win.location.origin) return
    if (!data || typeof data !== "object") return
    if (data.type === "diy-van-ready") {
      this.ready = true
      this.give()
    } else if (data.type === "diy-van-height" && typeof data.h === "number" && data.h > 0) {
      this.frame.style.height = `${Math.ceil(data.h)}px`
    } else if (data.type === "diy-van-plan" && this.ready) {
      const text = JSON.stringify(data.plan)
      if (text === this.last) return
      this.last = text
      this.win.clearTimeout(this.timer)
      this.timer = this.win.setTimeout(() => this.send(), WAIT)
    }
  },

  // The plan of the van in the build goes to the frame.
  give() {
    const text = this.el.getAttribute("data-plan")
    this.last = text
    this.frame.contentWindow.postMessage({type: "diy-van-plan", plan: JSON.parse(text)}, this.win.location.origin)
  },

  // A change that waits goes to the server now.
  flush() {
    if (this.timer === null) return
    this.win.clearTimeout(this.timer)
    this.send()
  },

  send() {
    this.timer = null
    this.pushEvent("van_plan", {van: this.van, plan: JSON.parse(this.last)})
  },
}
