// The hook Stage of an item in front of the person (DIYWeb.Stage). The
// server draws the model of the item from 12 cameras: the frames of a
// flipbook. The first camera is the camera of the house, and the last
// looks at the front of the item. This script puts the first frame on the
// item of the plan. Then it moves the model to its place on the stage. It
// shows the frames one after the other while the model moves. So the item
// comes out of the house and turns to the person. A close does the same in
// the other direction, and then closes the stage. The key Done, the
// Escape key, and a tap next to the panel close the stage.
//
// The panel of the item is next to the model on a wide page, and under it
// on a narrow page (the CSS). The model goes in the rest of the page. The
// tags on the model show where a number is on the real item. A tap on a
// tag goes to its number in the panel. "Show me where" in the panel shows
// the tag. The LED screen of a hub goes on the top of its model.
//
// The touch screen of a power station and the screen of a home hub
// (data-screen="tap") are small on the front of the whole model. They take
// taps at once, as on the real item. The screen keeps the size of its page
// (SCREEN_W px), and a CSS matrix makes it as large as the glass of the
// model.
//
// The person turns the model and brings it near. The server draws the
// model from more cameras after the front (data-turn): each turns more to
// the right side of the item. A drag to the left turns the model, and a
// drag to the right turns it back. Two fingers and the wheel bring the
// model near, at their place. The keys of the model (data-tool) do the
// same: a drag is not the only way (WCAG 2.5.7). The key Front, the Escape
// key and a tap next to the model show the front of the whole model again.
// A tap on the model does not close the stage.
//
// With less motion (prefers-reduced-motion), the model is at once at its
// place, and a close is at once. The stage is a modal dialog: the Tab key
// keeps the focus in it (the hook Sheet).

import {sheetHook} from "./sheet.js"

// The time of the flight out and of the flight back, in milliseconds.
export const OUT = 900
export const BACK = 650
// The time of a zoom of a key of the model, and of the key Front.
export const ZOOM = 450
// The px of a drag for one turn, the px that a pointer moves before a
// drag starts, and the zoom of the keys + and −.
export const TURN_PX = 32
export const SLOP = 6
export const ZOOM_STEP = 1.5
// The time of the ring of "Show me where" (three rings of 0.7 s in the CSS).
export const PING = 2100

// The numbers of a text attribute ("1 2 3").
export const numbers = (text) => (text ?? "").trim().split(/\s+/).filter(Boolean).map(Number)

// Fast at the start, slow at the end; and the other way.
export const easeOut = (t) => 1 - (1 - t) ** 3
export const easeIn = (t) => t ** 3

// The frame for a part of the flight (0 to 1).
export const frameAt = (part, count) => Math.min(count - 1, Math.max(0, Math.round(part * (count - 1))))

// The box of the drawing of an item on the plan: all its polygons but its
// shadow. The shadow of the crown of a cut tree (p-crown) is in the box: the
// whole tree comes out of it. Null when it does not show.
export function rectOf(group) {
  if (!group) return null
  const rects = [...group.querySelectorAll("polygon:not(.p-shadow), polygon.p-crown")]
    .map((p) => p.getBoundingClientRect())
    .filter((r) => r.width > 0 || r.height > 0)
  if (rects.length === 0) return null
  const left = Math.min(...rects.map((r) => r.left))
  const top = Math.min(...rects.map((r) => r.top))
  const right = Math.max(...rects.map((r) => r.right))
  const bottom = Math.max(...rects.map((r) => r.bottom))
  return {left, top, width: right - left, height: bottom - top}
}

// The pose of the model at the place of the item on the plan: a move and a
// scale of the model element. The box is the place of the element on the
// page, with no transform. The first frame has the drawing of the plan in
// its box start (in units of the view). The center of that box goes to the center of the rect. With
// no rect, the model starts small, at its own center.
export function restPose(box, view, start, rect) {
  const [vx, vy, vw, vh] = view
  const [sx, sy, sw, sh] = start
  if (!rect) return {x: box.width * 0.4, y: box.height * 0.4, s: 0.2}
  // The SVG fits the view in the box, at the middle (preserveAspectRatio).
  const k = Math.min(box.width / vw, box.height / vh)
  const ox = (box.width - k * vw) / 2
  const oy = (box.height - k * vh) / 2
  const s = Math.max(rect.width / (k * sw), rect.height / (k * sh))
  const cx = box.left + ox + k * (sx + sw / 2 - vx)
  const cy = box.top + oy + k * (sy + sh / 2 - vy)
  const rx = rect.left + rect.width / 2
  const ry = rect.top + rect.height / 2
  // With the origin of the transform at the top left of the box.
  return {x: rx - box.left - s * (cx - box.left), y: ry - box.top - s * (cy - box.top), s}
}

export const FRONT = {x: 0, y: 0, s: 1}

// The width of the screen of a hub on the stage, in px for a font of
// 16 px: large enough to read. A larger font makes it larger. A screen
// that is less wide than SCREEN_MIN is too small to read on the model.
export const SCREEN_W = 300
export const SCREEN_MIN = 220

// The area of the model on the stage: the page with no panel. On a wide
// page the panel is at the right, and on a narrow page at the bottom. The
// boxes are in px, from the top left of the page.
export function areaOf(page, panel) {
  if (panel.left > page.width / 3) return {left: 24, top: 24, width: panel.left - 56, height: page.height - 48}
  return {left: 16, top: 16, width: page.width - 32, height: panel.top - 40}
}

// The place of the model in its area: the whole model, at the middle. With
// a screen (a hub), the model comes near: its screen (the region, three
// corners in units of the view) is SCREEN_W px wide. On a small area, the
// screen is as wide or as high as the area, less 24 px.
// The box has k, the px of a unit of the view.
export function placement(view, region, area, {screen = false, rem = 16} = {}) {
  const [vx, vy, vw, vh] = view
  if (screen) {
    const [ax, ay, bx, by, cx, cy] = region
    const wide = Math.hypot(bx - ax, by - ay)
    const high = Math.hypot(cx - ax, cy - ay)
    const k = Math.min(SCREEN_W * rem / 16 / wide, (area.width - 24) / wide, (area.height - 24) / high)
    const [mx, my] = [(bx + cx) / 2, (by + cy) / 2]
    return {
      left: area.left + area.width / 2 - (mx - vx) * k, top: area.top + area.height / 2 - (my - vy) * k,
      width: vw * k, height: vh * k, k,
    }
  }
  const k = Math.min((area.width * 0.92) / vw, (area.height * 0.94) / vh)
  return {
    left: area.left + (area.width - vw * k) / 2, top: area.top + (area.height - vh * k) / 2,
    width: vw * k, height: vh * k, k,
  }
}

// A point of the view (a tag) on the page, in the box of the model.
export const pointAt = (box, view, [x, y]) => [box.left + (x - view[0]) * box.k, box.top + (y - view[1]) * box.k]

// The screen of a hub on the region of the model: its size, and its CSS
// matrix. The matrix puts the screen along the two sides of the region, so
// it follows the slant of the top.
export function screenOf(box, view, region) {
  const [[ax, ay], [bx, by], [cx, cy]] = [0, 2, 4].map((i) => pointAt(box, view, region.slice(i, i + 2)))
  const width = Math.hypot(bx - ax, by - ay)
  const height = Math.hypot(cx - ax, cy - ay)
  return {width, height, matrix: [(bx - ax) / width, (by - ay) / width, (cx - ax) / height, (cy - ay) / height, ax, ay]}
}

// The screen of a hub on the page. On a small area (a zoom of 400 %), the
// screen on the model is too small to read. Then it covers the whole area,
// with no slant: the person sees the screen from very near.
export function screenAt(box, view, region, area, rem = 16) {
  const screen = screenOf(box, view, region)
  if (screen.width >= Math.min(SCREEN_MIN * rem / 16, area.width - 24) - 0.5) return screen
  return {width: area.width, height: area.height, matrix: [1, 0, 0, 1, area.left, area.top]}
}

// The pose that brings the model from its box to the box of the zoom: the
// two boxes come from placement().
export const zoomPose = (box, near) => ({x: near.left - box.left, y: near.top - box.top, s: near.k / box.k})

// The box of the model in a pose: the pose moves and scales the box from
// its top left.
export const posedBox = (box, {x, y, s}) => ({left: box.left + x, top: box.top + y, k: box.k * s})

// The touch screen of a station on the glass of the model: the screen has
// the width of its page (SCREEN_W px for a font of 16 px), and the height
// of the glass at that width. The matrix scales it to the glass.
export function tapScreenOf(box, view, region, rem = 16) {
  const {width, height, matrix: [a, b, c, d, e, f]} = screenOf(box, view, region)
  const w = SCREEN_W * rem / 16
  const h = w * height / width
  return {width: w, height: h, matrix: [a * width / w, b * width / w, c * height / h, d * height / h, e, f]}
}

// A pose between two poses: a at 0, b at 1.
export const between = (a, b, t) => ({x: a.x * (1 - t) + b.x * t, y: a.y * (1 - t) + b.y * t, s: a.s * (1 - t) + b.s * t})

export const transformOf = ({x, y, s}) => `translate(${x}px, ${y}px) scale(${s})`

// A flight: each step of the clock shows the frame and the pose of its
// part of the time. It calls done at the end. It stops when it is not
// alive (a different flight started, or the stage went away).
export function fly({from, to, first, last, count, time, ease, now, frame, show, done, alive = () => true}) {
  const start = now()
  const step = () => {
    if (!alive()) return
    const t = Math.min(1, (now() - start) / time)
    const part = ease(t)
    show(frameAt(first / (count - 1) + (last - first) / (count - 1) * part, count), between(from, to, part))
    if (t < 1) frame(step)
    else done()
  }
  step()
}

// A number from min to max.
export const clamp = (n, min, max) => Math.min(max, Math.max(min, n))

// The faces of the turns of a model (data-regions): one region of six
// numbers for each turn, with ";" between them.
export const regionsOf = (text) => (text ?? "").split(";").map(numbers).filter((r) => r.length === 6)

// The turn after a drag of dx px from the turn start: a drag to the left
// turns the model to its side. Turns are 0 (the front) to count.
export const turnFor = (start, dx, count) => clamp(start - Math.round(dx / TURN_PX), 0, count)

// A pose with the scale s, and the point of the page [x, y] at the same
// place on the model. The box is the place of the model with no pose.
export function zoomAround(box, pose, s, [x, y]) {
  const u = (x - box.left - pose.x) / pose.s
  const v = (y - box.top - pose.y) / pose.s
  return {x: x - box.left - s * u, y: y - box.top - s * v, s}
}

// The distance between two points, and their middle.
export const spread = (a, b) => Math.hypot(a.x - b.x, a.y - b.y)
export const middle = (a, b) => [(a.x + b.x) / 2, (a.y + b.y) / 2]

// The center of a rect is in a box.
export const inside = (rect, box) => {
  const [x, y] = [rect.left + rect.width / 2, rect.top + rect.height / 2]
  return x >= box.left && x <= box.left + box.width && y >= box.top && y <= box.top + box.height
}

// A text in a CSS string ("..."): its quotes and its backslashes have an
// escape, so an id cannot end the selector.
export const cssString = (text) => JSON.stringify(String(text)).slice(1, -1)

// The parts of the browser for the hook (for the tests, fakes).
export const browserParts = (win) => ({
  now: () => win.performance.now(),
  frame: (f) => win.requestAnimationFrame(f),
  reduce: () => Boolean(win.matchMedia?.("(prefers-reduced-motion: reduce)").matches),
  wait: (f, ms) => win.setTimeout(f, ms),
  // The size of the font of the page, in px.
  rem: () => Number.parseFloat(win.getComputedStyle(win.document.documentElement).fontSize) || 16,
  // The page came back after a reconnect (assets/js/top.js).
  restored: () => win.document.documentElement.hasAttribute("data-restored"),
})

// The parts of the browser of the page of an element.
export const pageParts = (el) => browserParts(el.ownerDocument.defaultView)

export function stageHook(parts = pageParts) {
  return {
    mounted() {
      const doc = this.el.ownerDocument
      this.parts = parts(this.el)
      this.previous = doc.activeElement
      this.model = this.el.querySelector(".stage-model")
      this.panel = this.el.querySelector(".stage-panel")
      this.screen = this.el.querySelector(".stage-screen")
      this.tools = this.el.querySelector(".stage-tools")
      this.tap = this.el.dataset.screen === "tap"
      this.spots = [...this.el.querySelectorAll("[data-spot]")]
      this.frames = [...this.model.querySelectorAll(".stage-frame:not(.stage-turn)")]
      this.turns = [...this.model.querySelectorAll(".stage-turn")]
      this.regions = regionsOf(this.el.dataset.regions)
      this.turn = 0
      this.flight = 0
      this.closing = false
      this.landed = false
      this.dragged = false
      this.gesture = null
      this.pointers = new Map()
      this.index = this.frames.length - 1
      this.pose = FRONT
      this.onKey = (event) => this.key(event)
      this.onClick = (event) => this.click(event)
      this.onResize = () => this.place()
      this.onDown = (event) => this.down(event)
      this.onMove = (event) => this.move(event)
      this.onUp = (event) => this.up(event)
      this.onWheel = (event) => this.wheel(event)
      doc.addEventListener("keydown", this.onKey)
      doc.defaultView?.addEventListener("resize", this.onResize)
      this.el.addEventListener("click", this.onClick)
      this.el.addEventListener("pointerdown", this.onDown)
      this.el.addEventListener("pointermove", this.onMove)
      this.el.addEventListener("pointerup", this.onUp)
      this.el.addEventListener("pointercancel", this.onUp)
      this.el.addEventListener("wheel", this.onWheel, {passive: false})
      this.state("placed")
      this.place()

      // The item on the plan does not show while it is on the stage.
      this.away = doc.createElement("style")
      this.away.textContent = `[id="${cssString(`plan-item-${this.el.dataset.item}`)}"] { opacity: 0 }`
      doc.head.append(this.away)

      // The hook Plan shows the layer of the item after this hook mounts: so
      // the flight starts at the next frame of the page.
      this.model.style.visibility = "hidden"
      this.parts.frame(() => this.start())
    },

    // A new look of the item, for example a busbar with more positions: the
    // LiveView sends new frames (with a new id). The frame of the old pose
    // shows. The model keeps its place.
    updated() {
      const frames = [...this.model.querySelectorAll(".stage-frame:not(.stage-turn)")]
      if (frames[0] === this.frames[0]) return
      this.frames = frames
      this.turns = [...this.model.querySelectorAll(".stage-turn")]
      this.regions = regionsOf(this.el.dataset.regions)
      this.turn = Math.min(this.turn, this.turns.length)
      this.show(this.index, this.pose)
    },

    // The flight out, from the item on the plan to the stage.
    start() {
      this.model.style.visibility = ""
      if (this.closing) return
      this.rest = this.restPose(this.planRect())
      const id = ++this.flight
      // The panel shows when the model lands: then its title takes the
      // focus, so a screen reader reads the name of the item.
      const landed = () => {
        this.landed = true
        this.state("landed")
        this.el.querySelector(".stage-title")?.focus({preventScroll: true})
      }
      // With less motion, or when the page comes back after a reconnect
      // (the item was already in front), the item is in front at once.
      if (this.parts.reduce() || this.parts.restored()) {
        this.show(this.frames.length - 1, FRONT)
        return landed()
      }
      fly({
        from: this.rest, to: FRONT, first: 0, last: this.frames.length - 1, count: this.frames.length,
        time: OUT, ease: easeOut, now: this.parts.now, frame: this.parts.frame,
        show: (i, pose) => this.show(i, pose), done: landed, alive: () => id === this.flight,
      })
    },

    // The box of the item on the plan. The item must show in the plan, and
    // on the page. The stage is as large as the page.
    planRect() {
      const doc = this.el.ownerDocument
      const rect = rectOf(doc.getElementById(`plan-item-${this.el.dataset.item}`))
      const plan = doc.getElementById("plan-svg")?.getBoundingClientRect()
      return rect && plan && inside(rect, plan) && inside(rect, this.el.getBoundingClientRect()) ? rect : null
    },

    // The state of the stage (the CSS has a rule for each): "placed",
    // "landed" or "closing". It is the attribute data-stage. The LiveView
    // sets the attribute at once, so the panel shows before its key takes the
    // focus. A patch keeps it. (A class of the LiveView changes only at the
    // next frame, and a patch keeps it only when the element did not have it.)
    state(name) {
      this.js().setAttribute(this.el, "data-stage", name)
    },

    // The model, its tags, its screen and its keys on the stage, for the
    // size of the page and of its font. The panel has its place from the
    // CSS: the offsets do not change in its slide. The model keeps its turn
    // and its pose: a key of the screen can open the keyboard of a phone,
    // and the page gets less high.
    place() {
      const page = {width: this.el.clientWidth, height: this.el.clientHeight}
      const panel = {
        left: this.panel.offsetLeft, top: this.panel.offsetTop,
        width: this.panel.offsetWidth, height: this.panel.offsetHeight,
      }
      const view = numbers(this.model.dataset.view)
      const region = numbers(this.el.dataset.region)
      const area = areaOf(page, panel)
      const rem = this.parts.rem()
      const box = placement(view, region, area, {screen: Boolean(this.screen) && !this.tap, rem})
      this.box = box
      this.area = area
      // The limits of a zoom: the whole model, and twice the zoom that
      // makes the screen (or the face) large enough to use.
      const whole = placement(view, region, area).k / box.k
      const near = placement(view, region, area, {screen: true, rem}).k / box.k
      this.limits = {min: Math.min(1, whole), max: Math.max(1, near) * 2}
      Object.assign(this.model.style, {
        left: `${box.left}px`, top: `${box.top}px`, width: `${box.width}px`, height: `${box.height}px`,
      })
      // The keys of the model: under it, at the middle of its area.
      if (this.tools) {
        Object.assign(this.tools.style, {left: `${area.left + area.width / 2}px`, top: `${area.top + area.height}px`})
      }
      this.placeParts(this.pose)
      // The notch of a panel at the right points at the middle of the model.
      const middle = box.top + box.height / 2 - panel.top
      this.panel.style.setProperty("--notch", `${Math.max(24, Math.min(panel.height - 48, middle))}px`)
    },

    // The face of the frame that shows: on the last frame, the face of its
    // turn.
    region() {
      const turn = this.index === this.frames.length - 1 ? this.turn : 0
      return this.regions[turn] ?? numbers(this.el.dataset.region)
    },

    // The tags and the screen on the model, in a pose. A tag has its point
    // on each turn (data-ats).
    placeParts(pose) {
      const view = numbers(this.model.dataset.view)
      const box = posedBox(this.box, pose)
      const turn = this.index === this.frames.length - 1 ? this.turn : 0
      for (const spot of this.spots) {
        const ats = (spot.dataset.ats ?? "").split(";").map(numbers)
        const at = ats[turn]?.length === 2 ? ats[turn] : numbers(spot.dataset.at)
        const [x, y] = pointAt(box, view, at)
        Object.assign(spot.style, {left: `${x}px`, top: `${y}px`})
      }
      if (!this.screen) return
      const rem = this.parts.rem()
      const {width, height, matrix} = this.tap
        ? tapScreenOf(box, view, this.region(), rem)
        : screenAt(box, view, this.region(), this.area, rem)
      Object.assign(this.screen.style, {
        width: `${width}px`, height: `${height}px`, transform: `matrix(${matrix.join(", ")})`,
      })
    },

    // A tap in the box of the model on the page.
    onModel({clientX: x, clientY: y}) {
      if (typeof x !== "number") return false
      const box = this.model.getBoundingClientRect()
      return x >= box.left && x <= box.left + box.width && y >= box.top && y <= box.top + box.height
    },

    // The model is not at the front of the whole model: a turn or a zoom.
    moved() {
      const {x, y, s} = this.pose
      return this.turn > 0 || Math.abs(s - 1) > 1e-6 || Math.abs(x) > 0.5 || Math.abs(y) > 0.5
    },

    // A turn of the model (0 is the front). Only on the last frame, after
    // the flight out.
    turnTo(turn) {
      if (!this.landed || this.closing) return
      const next = clamp(turn, 0, this.turns.length)
      if (next === this.turn) return
      this.turn = next
      this.show(this.index, this.pose)
    },

    // A zoom of the model at once (the wheel), with the point of the page
    // at the same place on the model.
    zoomAt(s, point) {
      this.show(this.index, zoomAround(this.box, this.pose, clamp(s, this.limits.min, this.limits.max), point))
    },

    // A move of the model to a pose and a turn, in ZOOM ms: the keys of the
    // model, and the key Front.
    go(to, turn) {
      if (!this.landed || this.closing) return
      this.turn = turn
      if (this.parts.reduce()) return this.show(this.index, to)
      const id = ++this.flight
      const last = this.frames.length - 1
      fly({
        from: this.pose, to, first: last, last, count: this.frames.length,
        time: ZOOM, ease: easeOut, now: this.parts.now, frame: this.parts.frame,
        show: (i, pose) => this.show(i, pose), done: () => {}, alive: () => id === this.flight,
      })
    },

    // The front of the whole model.
    reset() {
      this.go(FRONT, 0)
    },

    // A key of the model.
    tool(name) {
      const center = [this.area.left + this.area.width / 2, this.area.top + this.area.height / 2]
      const zoom = (k) => this.go(
        zoomAround(this.box, this.pose, clamp(this.pose.s * k, this.limits.min, this.limits.max), center), this.turn)
      if (name === "left") this.turnTo(this.turn - 1)
      else if (name === "right") this.turnTo(this.turn + 1)
      else if (name === "in") zoom(ZOOM_STEP)
      else if (name === "out") zoom(1 / ZOOM_STEP)
      else if (name === "reset") this.reset()
    },

    // A pointer on the page next to the panel (the scrim, under the model).
    // One pointer turns the model; two bring it near and move it.
    down(event) {
      if (!this.landed || this.closing || !event.target?.closest?.(".stage-scrim")) return
      if (this.pointers.size === 0) this.dragged = false
      this.pointers.set(event.pointerId, {x: event.clientX, y: event.clientY})
      event.target.setPointerCapture?.(event.pointerId)
      this.begin()
    },

    // The start of a gesture, with the pointers that are down now.
    begin() {
      const points = [...this.pointers.values()]
      if (points.length === 1) {
        this.gesture = {x: points[0].x, turn: this.turn, moved: false}
      } else {
        const [a, b] = points
        this.gesture = {pinch: spread(a, b) || 1, mid: middle(a, b), pose: this.pose}
      }
    },

    move(event) {
      const point = this.pointers.get(event.pointerId)
      if (!point || !this.gesture) return
      point.x = event.clientX
      point.y = event.clientY
      const gesture = this.gesture
      if (gesture.pinch) {
        const [a, b] = [...this.pointers.values()]
        const [mx, my] = middle(a, b)
        const s = clamp(gesture.pose.s * spread(a, b) / gesture.pinch, this.limits.min, this.limits.max)
        const pose = zoomAround(this.box, gesture.pose, s, gesture.mid)
        this.dragged = true
        this.show(this.index, {x: pose.x + mx - gesture.mid[0], y: pose.y + my - gesture.mid[1], s})
        return
      }
      const dx = point.x - gesture.x
      if (!gesture.moved && Math.abs(dx) < SLOP) return
      gesture.moved = true
      this.dragged = true
      this.turnTo(turnFor(gesture.turn, dx, this.turns.length))
    },

    up(event) {
      if (!this.pointers.delete(event.pointerId)) return
      if (this.pointers.size === 0) this.gesture = null
      else this.begin()
    },

    // The wheel brings the model near, at the pointer.
    wheel(event) {
      if (!this.landed || this.closing || !event.target?.closest?.(".stage-scrim")) return
      event.preventDefault()
      this.zoomAt(this.pose.s * Math.exp(-event.deltaY / 300), [event.clientX, event.clientY])
    },

    // A tap on a tag: its number in the panel, with the focus.
    goTo(key) {
      const field = this.el.ownerDocument.getElementById(`param-${key}-field`)
      if (!field) return
      field.scrollIntoView({block: "center", behavior: this.parts.reduce() ? "auto" : "smooth"})
      field.classList.add("stage-flash")
      this.parts.wait(() => field.classList.remove("stage-flash"), 900)
      field.querySelector("input:not([type=hidden]), select")?.focus({preventScroll: true})
    },

    // "Show me where": a ring on the tag of a number, or on the screen of a
    // hub, three times. With less motion, the ring does not move. It goes
    // after PING ms. The screen also takes the focus.
    ping(key) {
      const target = key === "screen" ? this.screen : this.spots.find((spot) => spot.dataset.spot === key)
      if (!target) return
      target.classList.remove("stage-ping")
      void target.offsetWidth
      target.classList.add("stage-ping")
      // A new ring of the same target starts its time again.
      const ping = (target.stagePing ?? 0) + 1
      target.stagePing = ping
      this.parts.wait(() => target.stagePing === ping && target.classList.remove("stage-ping"), PING)
      if (key === "screen") target.querySelector("input:not([type=hidden])")?.focus({preventScroll: true})
    },

    destroyed() {
      const doc = this.el.ownerDocument
      this.closing = true
      this.flight += 1
      doc.removeEventListener("keydown", this.onKey)
      doc.defaultView?.removeEventListener("resize", this.onResize)
      this.away.remove()
      if (this.previous?.isConnected) this.previous.focus()
    },

    restPose(rect) {
      const transform = this.model.style.transform
      this.model.style.transform = "none"
      const box = this.model.getBoundingClientRect()
      this.model.style.transform = transform
      return restPose(box, numbers(this.model.dataset.view), numbers(this.el.dataset.start), rect)
    },

    // A frame and a pose of the model. Only one frame shows: an SVG element
    // has no hidden property, so the attribute changes. On the last frame,
    // the frame of the turn shows.
    show(index, pose) {
      this.index = index
      this.pose = pose
      const turned = index === this.frames.length - 1 && this.turn > 0
      this.frames.forEach((svg, i) => svg.toggleAttribute("hidden", turned || i !== index))
      this.turns.forEach((svg, j) => svg.toggleAttribute("hidden", !turned || j !== this.turn - 1))
      this.model.style.transformOrigin = "0 0"
      this.model.style.transform = transformOf(pose)
      this.placeParts(pose)
    },

    key(event) {
      if (event.key === "Escape" && this.landed && !this.closing && this.moved()) {
        event.preventDefault()
        this.reset()
      } else if (event.key === "Escape") {
        event.preventDefault()
        this.back(this.el.querySelector("[data-close]").getAttribute("href"))
      } else if (event.key === "Tab") {
        sheetHook.trap.call(this, event)
      }
    },

    // A close link: the item flies back first. A tag, or a "Show me where".
    click(event) {
      const scrim = event.target.closest(".stage-scrim")
      // The end of a drag or of two fingers is not a tap.
      if (scrim && this.dragged) {
        this.dragged = false
        event.preventDefault()
        event.stopPropagation()
        return
      }
      const tool = event.target.closest("[data-tool]")
      if (tool) return this.tool(tool.dataset.tool)
      // A tap on the model does not close the stage: the model takes no
      // taps (pointer-events), so the tap is on the scrim under it. A tap
      // next to a model that turned or came near shows its front again.
      if (scrim && (this.onModel(event) || (this.landed && !this.closing && this.moved()))) {
        event.preventDefault()
        event.stopPropagation()
        if (!this.onModel(event)) this.reset()
        return
      }
      const link = event.target.closest("[data-close]")
      if (link) {
        event.preventDefault()
        event.stopPropagation()
        return this.back(link.getAttribute("href"))
      }
      const spot = event.target.closest("[data-spot]")
      if (spot) return this.goTo(spot.dataset.spot)
      const show = event.target.closest("[data-show]")
      if (show) this.ping(show.dataset.show)
    },

    // The flight back, from where the model is now (also in the flight
    // out), to the item on the plan. Then the close. A turned model shows
    // its front first.
    back(href) {
      if (this.closing) return
      this.closing = true
      this.turn = 0
      const id = ++this.flight
      const close = () => this.js().patch(href)
      this.state("closing")
      if (this.parts.reduce()) return close()
      // The plan can have a different place now (a zoom, or a move).
      const rect = this.planRect()
      const rest = rect ? this.restPose(rect) : (this.rest ?? this.restPose(null))
      fly({
        from: this.pose, to: rest, first: this.index, last: 0, count: this.frames.length,
        time: BACK, ease: easeIn, now: this.parts.now, frame: this.parts.frame,
        show: (i, pose) => this.show(i, pose), done: close, alive: () => id === this.flight,
      })
    },
  }
}
