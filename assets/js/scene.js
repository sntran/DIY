// The hook Scene: a house or a van as one scene, drawn by the browser with
// three.js (DIYWeb.HouseScene and DIYWeb.VanScene give the facts of the
// scene in data-scene). It has two views of the same scene:
//
//   - From above: the person places the items on a grid, as on a
//     blueprint: a line for each foot, and a darker line for each 5 feet.
//     A drag moves an item on 3 inches (a room on 6 inches), and
//     the drop sends "place_item" (the center of the item and its room).
//     A tap on an item opens it ("open_item"). A tap on the floor chooses
//     the room under it ("select_room"). A drag on the chosen room moves
//     it ("move_room"), when it can move. The names of the rooms of the
//     level are on the plan.
//   - 3D: the person turns the house or the van and looks. A tap on an
//     item opens it.
//
// The buttons of the levels (data-level) choose a level: a floor of the
// house, or the inside or the roof of the van. The levels over it hide,
// and the walls of the level are cut (the cut of the level), so the view
// from above shows the rooms as a plan. A level with no cut shows all.
// A new choice (of the picture, of the list or of a link) shows its level.
//
// From above, the button Names (data-names) shows the names of the rooms
// and of the items. It is off at first: only the chosen room has its name.
// The device keeps the choice.
//
// From above, the names of the ghosts of the devices of Home Assistant,
// the pill of the hub, and the state of each device (data-states: on, off
// or unavailable) are over the scene. A tap on a ghost adds its item
// ("ha_add_device").
//
// A scene with data-readonly only shows (the page of a shared house): a
// drag moves nothing, and the scene sends no event. A tap on an item, or
// on a room from above, chooses it on the page only and writes its name
// in data-picked. A tap on nothing takes the choice away.
//
// The arrow keys on an item or a room of the list (data-nudge,
// data-nudge-room, in the element with data-plan-root) move it 6 in (24 in
// with Shift), in the directions of the view from above.
//
// The scene draws only after a change (a drag, a turn, a new size): so a
// phone does not draw when nothing moves.
//
// The numbers. The facts have inches on the plan (x, y) and meters up
// (z), as the server keeps them. In the scene, a point of the plan goes
// to X = x - cx and Z = y - cy (meters), with the center (cx, cy) of the
// frame. Y is up.

import {inside} from "./stage.js"

export const INCH = 0.0254
// The scripts of three.js 0.128 (priv/static/scene/three).
export const SCRIPTS = ["/scene/three/three.min.js", "/scene/three/GLTFLoader.js", "/scene/three/OrbitControls.js"]
// A move of the pointer up to this far (pixels) is a tap, not a drag.
export const TAP = 5
// A tap this near (CSS pixels) to the center of an item takes the item, when
// the tap hits no item: a small item, such as a power station, is hard to
// hit with a finger.
export const NEAR = 24
// A room moves on a grid of 6 inches, and an item on a grid of 3 inches.
export const GRID = 6
export const ITEM_GRID = 3
// The lines of the grid from above: one for each foot, and a darker one
// for each 5 feet, as on a blueprint.
export const FOOT = 12 * 0.0254
export const BLUEPRINT = 0x2b4a6f
// The key of the choice of the names on the device.
export const NAMES = "diy:scene-names"

// The colors of the materials of the models (the tops of the faces of
// assets/css/app.css), for a light scene. A class of a face ("i-glass",
// "i-steel-~") has the name of its material in it.
export const COLORS = {
  white: 0xfbfbfc, shade: 0xfff7d6, steel: 0xe5e7eb, gray: 0x9ca3af, dark: 0x50565f,
  wood: 0xd9a873, "light-wood": 0xf0d3a8, blue: 0x93c5fd, red: 0xf87171, cloth: 0xa5b4fc,
  copper: 0xe6a06a, pink: 0xfbcfe8, victron: 0x5fb0ea, orange: 0xffb429, titanium: 0xa7a29c,
  sage: 0xb4c2a6, linen: 0xf6efe2, leaf: 0x7fae63, clay: 0xc98b6b, rug: 0xc7b299,
  glass: 0x8ec5ec, "glass-dark": 0x2b3a52, black: 0x1f2328, screen: 0x1e40af,
  off: 0x9ca3af, shine: 0xffffff, vmetal: 0xb9bec6, water: 0x7cc4e8, panel: 0x3b5b8c,
}
export const OTHER = 0xb8bec7
// The floors of the rooms (DIYWeb.Cutaway.material/1), the walls and the
// roofs.
export const FLOORS = {
  wood: 0xe2b98a, tile: 0xe8e4dc, carpet: 0xcdc6dc, concrete: 0xc8cacc, ply: 0xe0c79a,
  grass: 0x9cc47a, asphalt: 0x6b7078, deck: 0xbf9166, membrane: 0x8d939b,
}
// The walls are light, with a dark top where the level cuts them: so the
// view from above shows them as the lines of a plan. A window has its
// glass and a white sill.
export const WALL = 0xece8e1
export const CAP = 0x5f5a52
export const GLASS = 0x8ec5ec
export const SILL = 0xfbfbfc
export const GROUND = 0xc9d3c0

// The material of a part or of a face: its color.
export function color(material) {
  const name = String(material).split(" ")[0].replace(/^i-/, "").replace(/-(t|l|r|~)$/, "")
  return name in COLORS ? COLORS[name] : OTHER
}

// A point of a loop on an axis (as `lift/3` of DIYWeb.Icon.Shapes).
export function lift(axis, [u, v], t) {
  if (axis === "x") return [t, u, v]
  if (axis === "y") return [v, t, u]
  return [u, v, t]
}

// The parts of a model, with the parts of each group.
const flat = (parts) => parts.flatMap((p) => (p[0] === "group" ? flat(p[1]) : [p]))

// The points of a part: the corners of its box, its loops, or its face.
function points(part) {
  switch (part[0]) {
    case "box": {
      const [, [x, y, z], [w, d, h]] = part
      return [[x, y, z], [x + w, y + d, z + h]]
    }
    case "cyl": {
      const [, [x, y, z], r, h] = part
      return [[x - r, y - r, z], [x + r, y + r, z + h]]
    }
    case "prism":
      return prismLoops(part).flat()
    case "face":
      return part[1]
    case "hull": {
      const [, loop, w] = part
      return loop.flatMap(([y, z]) => [[0, y, z], [w, y, z]])
    }
    default:
      return []
  }
}

// The box of a model: its two far corners, [low, high] (as `bounds/1`).
export function bounds(parts) {
  const all = flat(parts).flatMap(points)
  const low = [0, 1, 2].map((i) => Math.min(...all.map((p) => p[i])))
  const high = [0, 1, 2].map((i) => Math.max(...all.map((p) => p[i])))
  return [low, high]
}

// The two loops (bottom and top) of a prism, as points.
function prismLoops(part) {
  if (part.length === 5) {
    const [, loop, z, h] = part
    return [loop.map(([x, y]) => [x, y, z]), loop.map(([x, y]) => [x, y, z + h])]
  }
  const [, axis, loop, from, length] = part
  return [loop.map((p) => lift(axis, p, from)), loop.map((p) => lift(axis, p, from + length))]
}

// The triangles of a polygon (a fan: the loops of the models are convex).
function fan(loop, out) {
  for (let i = 1; i + 1 < loop.length; i++) out.push(...loop[0], ...loop[i], ...loop[i + 1])
}

// The sides between two loops, as two triangles each.
function sides(a, b, out) {
  for (let i = 0; i < a.length; i++) {
    const j = (i + 1) % a.length
    out.push(...a[i], ...a[j], ...b[j], ...a[i], ...b[j], ...b[i])
  }
}

// The loop of a circle of 24 points, at a height.
const circle = ([x, y], r, z) =>
  Array.from({length: 24}, (_, k) => [x + r * Math.cos((k * Math.PI) / 12), y + r * Math.sin((k * Math.PI) / 12), z])

// The triangles of a solid between two loops: its two ends and its sides.
function solid(low, high, out) {
  fan(low, out), fan(high, out), sides(low, high, out)
}

// The triangles of a model, in its own meters: a list of {material,
// points}, where points has x, y, z for each corner of each triangle.
export function triangles(parts) {
  return flat(parts).flatMap((part) => {
    const out = []
    let material
    switch (part[0]) {
      case "box": {
        const [, [x, y, z], [w, d, h]] = part
        const low = [[x, y, z], [x + w, y, z], [x + w, y + d, z], [x, y + d, z]]
        solid(low, low.map(([px, py]) => [px, py, z + h]), out)
        material = part[3]
        break
      }
      case "cyl": {
        const [, [x, y, z], r, h] = part
        solid(circle([x, y], r, z), circle([x, y], r, z + h), out)
        material = part[4]
        break
      }
      case "prism": {
        const [low, high] = prismLoops(part)
        solid(low, high, out)
        material = part[part.length - 1]
        break
      }
      case "face":
        fan(part[1], out)
        material = part[3]
        break
      case "hull": {
        const [, loop, w] = part
        solid(loop.map((p) => lift("x", p, 0)), loop.map((p) => lift("x", p, w)), out)
        material = part[4]
        break
      }
      default:
        return []
    }
    return [{material, points: out}]
  })
}

// The place of an item, as `transform/2` of DIYWeb.Icon.Shapes: the model
// gets the size of the item, then its turn, and its back corner goes to
// the corner of the item. It gives a function from a point of the model
// (meters) to a point of the plan (meters: x, y on the plan, z up).
export function placement(item, parts) {
  const [[x0, y0, z0], [x1, y1, z1]] = bounds(parts)
  const [w, d, h] = [item.w * INCH, item.d * INCH, item.h * INCH]
  const ratio = (size, extent) => (extent === 0 ? 1 : size / extent)
  const [kx, ky, kz] = [ratio(w, x1 - x0), ratio(d, y1 - y0), ratio(h, z1 - z0)]
  return ([x, y, z]) => {
    const [rx, ry] = rotate([(x - x0) * kx, (y - y0) * ky], item.turn, [w, d])
    return [item.x * INCH + rx, item.y * INCH + ry, item.base + (z - z0) * kz]
  }
}

// A quarter turn takes the front (y) to the right (x).
export function rotate([x, y], turn, [w, d]) {
  if (turn === 1) return [y, w - x]
  if (turn === 2) return [w - x, d - y]
  if (turn === 3) return [d - y, x]
  return [x, y]
}

// A point of the plan (meters: x, y, z up) in the scene.
export const toScene = ({cx, cy}, [x, y, z]) => [x - cx, z, y - cy]

// A move in the scene (dX, dZ meters) on the plan, in inches.
export const planMove = (dx, dz) => ({x: dx / INCH, y: dz / INCH})

// A point of the floor of the scene (X, Z) on the plan, in inches.
export const fromScene = ({cx, cy}, sx, sz) => ({x: (sx + cx) / INCH, y: (sz + cy) / INCH})

// The levels up to a level: the level and the levels under it.
export function shown(facts, level) {
  const ids = facts.levels.map((l) => l.id)
  return new Set(ids.slice(0, ids.indexOf(level) + 1))
}

// The room of a level under a point in inches, or null.
export function roomAt(facts, {x, y}, level) {
  const room = facts.rooms.find(({level: l, plan: p}) => l === level && x >= p.x && x <= p.x + p.w && y >= p.y && y <= p.y + p.d)
  return room ? room.id : null
}

// From above, a room hides the items under it: an item of a level under the
// shown level does not show at a point (inches) in a room of a level over
// it. The items of a yard have no room over them, so they show. A zone with
// no floor and no roof hides nothing: the roof of a van that has no model
// of World.
export function covered(facts, item, point, level) {
  const ids = facts.levels.map((l) => l.id)
  const drawn = {...facts, rooms: facts.rooms.filter((r) => facts.model || r.floor !== null || r.roof)}
  return ids.slice(ids.indexOf(item.level) + 1, ids.indexOf(level) + 1).some((over) => roomAt(drawn, point, over) !== null)
}

// The extent of an item on the floor after its turn (inches).
export const extent = (item) => (item.turn % 2 === 1 ? [item.d, item.w] : [item.w, item.d])

// The center of an item that moves by (dx, dy) inches on the plan.
export function center(item, dx, dy) {
  const [ew, ed] = extent(item)
  return {x: Math.round(item.x + ew / 2 + dx), y: Math.round(item.y + ed / 2 + dy)}
}

// A move of a room, on the grid. A value on a grid of a size.
export const snap = (v, size = GRID) => Math.round(v / size) * size + 0

// The lines of the grid on a box of the plan (meters): the points of the
// lines of each foot (`minor`) and of each 5 feet (`major`), at a height.
// The lines are at the feet of the plan: so they meet the walls of the
// rooms, which are on a grid of 6 inches.
export function gridLines({x0, y0, x1, y1}, z) {
  const out = {minor: [], major: []}
  const line = (n, a, b) => (n % 5 === 0 ? out.major : out.minor).push(...a, ...b)
  for (let n = Math.ceil(x0 / FOOT) + 0; n * FOOT <= x1; n++) line(n, [n * FOOT, y0, z], [n * FOOT, y1, z])
  for (let n = Math.ceil(y0 / FOOT) + 0; n * FOOT <= y1; n++) line(n, [x0, n * FOOT, z], [x1, n * FOOT, z])
  return out
}

// The view from above for a canvas: its half sizes (meters), its middle in
// the scene, and the way up on the screen. The box of the facts (meters on
// the plan) fills the canvas. At the top of the screen is the back of the
// plan (`top` is "back": y = 0, as the plans of the house) or its front
// (`top` is "front": the cab of a van). A van that can turn (`turn`) has
// its front at the right of a wide canvas. Seen from above, the screen
// right is the way up turned a quarter turn clockwise.
export function topView(facts, w, h) {
  const {box, frame} = facts
  const wide = Boolean(facts.turn) && w > h
  const [bw, bd] = [box.x1 - box.x0, box.y1 - box.y0]
  const [spanW, spanH] = wide ? [bd, bw] : [bw, bd]
  const scale = Math.min(w / spanW, h / spanH)
  const [mx, , mz] = toScene(frame, [(box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2, 0])
  const up = wide ? [1, 0, 0] : [0, 0, facts.top === "back" ? -1 : 1]
  return {wide, middle: [mx, mz], up, halfW: w / scale / 2, halfH: h / scale / 2}
}

// The steps of the plan for a move to the right and down on the screen of
// the view from above ([rx, ry, dx, dy]).
export function arrows(view) {
  const [ux, , uz] = view.up
  return [-uz + 0, ux + 0, -ux + 0, -uz + 0]
}

// The step of an arrow key, in inches on the plan, or null.
export function arrow(key, shift, [rx, ry, dx, dy]) {
  const step = shift ? 24 : 6
  const moves = {ArrowRight: [rx, ry], ArrowLeft: [-rx, -ry], ArrowDown: [dx, dy], ArrowUp: [-dx, -dy]}
  return moves[key] ? {dx: moves[key][0] * step + 0, dy: moves[key][1] * step + 0} : null
}

// The 3D view starts from the place of the facts, farther on a narrow
// canvas (a phone), so all fits.
export const reach = (aspect) => Math.min(Math.max(1.3 / aspect, 1), 2.2)

// The start of the 3D view for a canvas. With `fit` (meters), the eye is
// on the line from the target to its position, as far as a ball of that
// size round the target needs to fill the view. Else it is at its
// position, farther on a narrow canvas.
export function eyeAt({target, position, fit}, fov, aspect) {
  const away = position.map((v, i) => v - target[i])
  if (!fit) return away.map((v, i) => target[i] + v * reach(aspect))
  const half = Math.atan(Math.tan((fov * Math.PI) / 360) * Math.min(aspect, 1))
  const length = Math.hypot(...away)
  return away.map((v, i) => target[i] + (v / length) * (fit / Math.sin(half)))
}

// The triangles of a box of the plan (meters).
export function boxPoints([x, y, z], [w, d, h]) {
  return triangles([["box", [x, y, z], [w, d, h], "white"]])[0].points
}

// The parts of a wall (boxes on the plan, in meters: [x, y, z, w, d, h]),
// from its floor (z) up to a height (h). The wall is 10 cm thick, on its
// line, and it goes on 5 cm past each end. Its openings (inches from its
// start, and meters up) cut it: a door leaves the wall over it, and a
// window the wall under and over it, with its glass and its sill. With
// `capped`, each part that goes up to h has a dark top.
export function wallParts({at: [x0, y0, x1, y1], open}, z, h, capped) {
  const t = 0.05
  const alongX = y0 === y1
  const start = Math.min(alongX ? x0 : y0, alongX ? x1 : y1) * INCH
  const length = Math.abs(alongX ? x1 - x0 : y1 - y0) * INCH
  const line = (alongX ? y0 : x0) * INCH
  const parts = {solid: [], glass: [], sill: [], cap: []}
  const box = (list, u0, u1, z0, z1, depth) => {
    const top = Math.min(z1, h)
    if (top <= z0 || u1 <= u0) return
    list.push(alongX ? [start + u0, line - depth / 2, z + z0, u1 - u0, depth, top - z0] : [line - depth / 2, start + u0, z + z0, depth, u1 - u0, top - z0])
    if (capped && list === parts.solid && top === h) parts.cap.push(alongX ? [start + u0, line - t, z + h - 0.01, u1 - u0, 2 * t, 0.012] : [line - t, start + u0, z + h - 0.01, 2 * t, u1 - u0, 0.012])
  }
  let cursor = -t
  for (const [from, to, low, high, glass] of [...open].sort((p, q) => p[0] - q[0])) {
    const [u0, u1] = [from * INCH, to * INCH]
    box(parts.solid, cursor, u0, 0, h, 2 * t)
    box(parts.solid, u0, u1, 0, low, 2 * t)
    box(parts.solid, u0, u1, high, h, 2 * t)
    if (glass) {
      box(parts.glass, u0, u1, low, high, 0.02)
      box(parts.sill, u0 - 0.03, u1 + 0.03, low - 0.03, low, 0.16)
    }
    cursor = u1
  }
  box(parts.solid, cursor, length + t, 0, h, 2 * t)
  return parts
}

// The lines of the pattern of a floor (boxes on the plan, in meters: [x,
// y, w, d]): the seams of the planks of wood and of a deck along the long
// side, the joints of tiles, of concrete and of sheets of ply, and the
// stripes of a lawn. Each other floor has none.
export const PATTERNS = {
  wood: {step: [0.18, 0], line: 0.01, shade: 0.8}, deck: {step: [0.15, 0], line: 0.012, shade: 0.8},
  tile: {step: [0.45, 0.45], line: 0.006, shade: 0.86}, concrete: {step: [1.2, 1.2], line: 0.01, shade: 0.86},
  ply: {step: [1.22, 2.44], line: 0.008, shade: 0.86}, grass: {step: [2, 0], line: 1, shade: 1.07},
}

export function pattern(floor, [x, y, w, d]) {
  const style = PATTERNS[floor]
  if (!style) return []
  const out = []
  // The first step goes across the long side: so the planks are long.
  const [across, along] = w >= d ? [style.step[1], style.step[0]] : [style.step[0], style.step[1]]
  const half = style.line / 2
  if (across > 0) for (let v = x + across; v < x + w - half; v += across) out.push([v - half, y, style.line, d])
  if (along > 0) for (let v = y + along; v < y + d - half; v += along) out.push([x, v - half, w, style.line])
  return out
}

// A color a little darker (k < 1) or lighter (k > 1).
export function shade(hex, k) {
  const part = (n) => Math.min(255, Math.round(((hex >> n) & 255) * k))
  return (part(16) << 16) | (part(8) << 8) | part(0)
}

// The height of the walls of a room (meters). The walls of the shown level
// stop at its cut: so the view from above shows their tops as the lines
// of a plan. The walls of a level under it are whole.
export function wallHeight(room, facts, level) {
  const cut = facts.levels.find((l) => l.id === level).cut
  return room.level === level && cut !== null ? Math.max(Math.min(room.height, cut - room.z), 0) : room.height
}

// The triangles of a roof: a grid of heights (meters) over its plan, from
// the back corner, with `n` points on each side. Its ends close it down to
// its eaves (z).
export function roofPoints({n, heights}, [x, y, w, d], z) {
  const at = (i, j) => [x + (w * i) / (n - 1), y + (d * j) / (n - 1), heights[j][i]]
  const out = []
  for (let j = 0; j + 1 < n; j++)
    for (let i = 0; i + 1 < n; i++) out.push(...at(i, j), ...at(i + 1, j), ...at(i + 1, j + 1), ...at(i, j), ...at(i + 1, j + 1), ...at(i, j + 1))
  const low = ([px, py]) => [px, py, z]
  const edges = []
  for (let k = 0; k + 1 < n; k++) edges.push([at(k, 0), at(k + 1, 0)], [at(k, n - 1), at(k + 1, n - 1)], [at(0, k), at(0, k + 1)], [at(n - 1, k), at(n - 1, k + 1)])
  for (const [a, b] of edges) if (a[2] > z || b[2] > z) out.push(...a, ...b, ...low(b), ...a, ...low(b), ...low(a))
  return out
}

// Loads the scripts of three.js, one after the other, once.
export function loader(doc) {
  let done = null
  return () => {
    done = done || SCRIPTS.reduce((before, src) => before.then(() => script(doc, src)), Promise.resolve())
    return done
  }
}

function script(doc, src) {
  return new Promise((ok, no) => {
    const el = doc.createElement("script")
    el.src = src
    el.onload = ok
    el.onerror = () => no(new Error(`The script ${src} did not load.`))
    doc.head.appendChild(el)
  })
}

// The hook. `load` gives three.js (window.THREE) when its scripts are
// there.
export function sceneHook(load) {
  return {
    mounted() {
      this.win = this.el.ownerDocument.defaultView
      this.view = "top"
      this.text = this.el.getAttribute("data-scene")
      this.facts = JSON.parse(this.text)
      this.level = this.facts.level
      this.readonly = this.el.hasAttribute("data-readonly")
      this.names = this.store("get") === "on"
      this.pressNames()
      this.follow()
      this.press()
      this.watch = new this.win.MutationObserver(() => this.updated())
      this.watch.observe(this.el, {attributes: true, attributeFilter: ["data-scene", "data-item", "data-room", "data-states"]})
      this.el.addEventListener("click", (e) => this.button(e))
      this.root = this.el.closest("[data-plan-root]") || this.el
      this.onKey = (e) => this.key(e)
      this.root.addEventListener("keydown", this.onKey)
      this.onStage = (e) => this.stage(e.detail)
      this.el.ownerDocument.addEventListener("stage:item", this.onStage)
      this.ready = load().then(() => this.start(this.win.THREE), (error) => this.fail(error))
    },

    // The page changes the attributes of the scene (phx-update="ignore"
    // keeps its children): new facts build the scene again, and a new
    // chosen item or room draws its frame, on its level.
    updated() {
      const text = this.el.getAttribute("data-scene")
      const [fresh, level] = [text !== this.text, this.level]
      if (fresh) this.text = text, this.facts = JSON.parse(text), this.buttons()
      this.follow()
      this.press()
      if (this.three) fresh || this.level !== level ? this.build() : this.draw()
    },

    // The buttons of the levels, for new facts: a house can get an attic, or
    // lose its roof. When the shown level goes away, the first one shows.
    buttons() {
      const {levels, level} = this.facts
      const [first, ...rest] = this.el.querySelectorAll("button[data-level]")
      if ([first, ...rest].map((b) => b.dataset.level).join() !== levels.map((l) => l.id).join()) {
        first.parentNode.replaceChildren(...levels.map(({id, name}) => {
          const b = first.cloneNode(false)
          b.dataset.level = id
          b.textContent = name
          return b
        }))
      }
      const there = (id) => levels.some((l) => l.id === id)
      if (!there(this.level)) this.level = level
      if (!there(this.home)) this.home = level
      if (!there(this.later)) this.later = null
    },

    // Shows the level of the chosen item, else of the chosen room, when the
    // choice is new or goes to a different level: for example, the next room
    // of the bar is on floor 2. Then the person can go to a different level,
    // and the choice stays. When the item closes, the level of the chosen
    // room before it comes back (`home`).
    follow() {
      const find = (list, name) => list.find((one) => one.id && one.id === this.el.getAttribute(name))
      const [item, room] = [find(this.facts.items, "data-item"), find(this.facts.rooms, "data-room")]
      const key = (one) => (one ? `${one.id} ${one.level}` : "")
      const was = this.choice || {item: "", room: ""}
      this.choice = {item: key(item), room: key(room)}
      const fresh = {item: item && this.choice.item !== was.item, room: room && this.choice.room !== was.room}
      if (fresh.room) this.home = room.level
      else if (fresh.item && !was.item) this.home = this.later || this.level
      if (fresh.item) this.go(item.level)
      else if (!item && room && (fresh.room || was.item)) this.go(this.home)
      else if (!item && !room) this.later = null
    },

    // Goes to a level. In 3D, a level under the shown level shows already: it
    // is the level of the next view from above (`later`).
    go(level) {
      const shows = this.view === "3d" && shown(this.facts, this.level).has(level)
      this.later = shows ? level : null
      if (!shows) this.level = level
    },

    destroyed() {
      this.watch.disconnect()
      this.root.removeEventListener("keydown", this.onKey)
      this.el.ownerDocument.removeEventListener("stage:item", this.onStage)
      if (this.three) this.three.renderer.dispose(), this.three.observer.disconnect()
    },

    // The stage of an item (assets/js/stage.js) asks for the box of the item
    // on the page. The item does not show in the scene while it is on the
    // stage (`away`): it flies out of its place, and back to it.
    stage(detail) {
      const away = detail.away ? detail.id : null
      const fresh = away !== this.away
      this.away = away
      if (!this.three) return
      detail.rect = this.rect(detail.id)
      if (fresh) this.show()
    },

    // The box of an item on the page (pixels), round the 8 corners of its
    // space. Null when the item does not show, or is out of the picture. In
    // 3D, a corner behind the camera (z > 1) has no place in the picture.
    rect(id) {
      const {T, renderer} = this.three
      const item = this.facts.items.find((i) => i.id === id)
      if (!item || !shown(this.facts, this.level).has(item.level)) return null
      const canvas = renderer.domElement.getBoundingClientRect()
      const [ew, ed] = extent(item)
      const [xs, ys] = [[], []]
      for (const x of [item.x, item.x + ew])
        for (const y of [item.y, item.y + ed])
          for (const z of [item.base, item.base + item.h * INCH]) {
            const at = new T.Vector3(...toScene(this.facts.frame, [x * INCH, y * INCH, z])).project(this.camera())
            if (at.z > 1) return null
            xs.push(canvas.left + ((at.x + 1) / 2) * canvas.width)
            ys.push(canvas.top + ((1 - at.y) / 2) * canvas.height)
          }
      const [left, top] = [Math.min(...xs), Math.min(...ys)]
      const rect = {left, top, width: Math.max(...xs) - left, height: Math.max(...ys) - top}
      return inside(rect, canvas) ? rect : null
    },

    fail(error) {
      const status = this.el.querySelector("[data-status]")
      status.textContent = "The picture did not load. Load the page again."
      this.error = error
    },

    // A button of the view (data-view) or of the level (data-level).
    button(e) {
      const b = e.target.closest("button[data-view], button[data-level], button[data-names]")
      if (!b) return
      if (b.hasAttribute("data-names")) return this.toggleNames()
      const level = this.level
      if (b.dataset.view) this.view = b.dataset.view
      if (b.dataset.level) this.level = b.dataset.level, this.later = null
      if (this.view === "top" && this.later) this.level = this.later, this.later = null
      this.press()
      // A new level cuts its walls at a new height.
      if (this.three) this.level !== level ? this.build() : this.show()
    },

    // The buttons of the view and of the level that show are pressed.
    press() {
      for (const x of this.el.querySelectorAll("button[data-view]")) x.setAttribute("aria-pressed", String(x.dataset.view === this.view))
      for (const x of this.el.querySelectorAll("button[data-level]")) x.setAttribute("aria-pressed", String(x.dataset.level === this.level))
    },

    // The names of the rooms and of the items from above: off at first, so
    // they do not hide the plan. The device keeps the choice.
    toggleNames() {
      this.names = !this.names
      this.store("set", this.names ? "on" : "off")
      this.pressNames()
      if (this.three) this.draw()
    },

    pressNames() {
      for (const x of this.el.querySelectorAll("button[data-names]")) x.setAttribute("aria-pressed", String(this.names))
    },

    // The storage of the device. A browser can refuse it (a private tab):
    // the scene then forgets the choice.
    store(how, value) {
      try {
        return how === "set" ? this.win.localStorage.setItem(NAMES, value) : this.win.localStorage.getItem(NAMES)
      } catch {
        return null
      }
    },

    // The arrow keys on an item or a room of the list.
    key(e) {
      const el = e.target.closest ? e.target.closest("[data-nudge], [data-nudge-room]") : null
      const move = el && this.top && arrow(e.key, e.shiftKey, arrows(this.top))
      if (!move) return
      e.preventDefault()
      const item = el.getAttribute("data-nudge")
      if (item) this.pushEvent("nudge_item", {id: item, ...move})
      else this.pushEvent("nudge_room", {id: el.getAttribute("data-nudge-room"), ...move})
    },

    start(T) {
      const box = this.el.querySelector("[data-canvas]")
      const renderer = new T.WebGLRenderer({antialias: true, alpha: true})
      renderer.setPixelRatio(Math.min(this.win.devicePixelRatio || 1, 2))
      renderer.outputEncoding = T.sRGBEncoding
      renderer.localClippingEnabled = true
      renderer.shadowMap.enabled = true
      renderer.shadowMap.type = T.PCFSoftShadowMap
      renderer.domElement.style.display = "block"
      box.appendChild(renderer.domElement)
      const scene = new T.Scene()
      scene.add(new T.HemisphereLight(0xffffff, 0x3a4048, 0.75))
      // The sun is at the back on the left, high: so the shadows fall to the
      // front on the right. Its shadows cover the box of the scene.
      const sun = new T.DirectionalLight(0xffffff, 0.6)
      const {x0, y0, x1, y1} = this.facts.box
      const span = Math.max(x1 - x0, y1 - y0)
      sun.position.set(-0.4 * span, 1.2 * span, -0.5 * span)
      sun.castShadow = true
      sun.shadow.mapSize.set(2048, 2048)
      Object.assign(sun.shadow.camera, {left: -span, right: span, top: span, bottom: -span, near: 0.1, far: 4 * span})
      Object.assign(sun.shadow, {bias: -0.0005, normalBias: 0.03})
      scene.add(sun, sun.target)
      const top = new T.OrthographicCamera(-1, 1, 1, -1, 0.1, 200)
      const eye = new T.PerspectiveCamera(38, 1, 0.05, 400)
      const controls = new T.OrbitControls(eye, renderer.domElement)
      const start = this.facts.eye
      controls.target.set(...start.target)
      controls.maxPolarAngle = Math.PI * 0.49
      controls.minDistance = start.near
      controls.maxDistance = start.far
      controls.addEventListener("change", () => this.draw())
      controls.addEventListener("start", () => (this.turned = true))
      const cut = new T.Plane(new T.Vector3(0, -1, 0), 1000)
      const world = new T.Group()
      const group = new T.Group()
      scene.add(world, group)
      const highlight = new T.BoxHelper(undefined, 0xff6a13)
      scene.add(highlight)
      const labels = this.win.document.createElement("div")
      labels.setAttribute("aria-hidden", "true")
      labels.className = "pointer-events-none absolute inset-0 overflow-hidden"
      box.appendChild(labels)
      const observer = new this.win.ResizeObserver(() => this.size())
      observer.observe(box)
      this.three = {T, box, renderer, scene, top, eye, controls, cut, world, group, highlight, labels, observer, colors: {}}
      this.model()
      this.build()
      this.listen()
      this.show()
    },

    // A material of a color. A ghost (a device of Home Assistant that is
    // not an item yet) and a planned item are pale.
    material(hex, ghost) {
      const {T, colors, cut} = this.three
      const key = ghost ? `${hex}g` : hex
      colors[key] = colors[key] || new T.MeshStandardMaterial({
        color: new T.Color(hex).convertSRGBToLinear(),
        roughness: 0.75,
        side: T.DoubleSide,
        flatShading: true,
        clippingPlanes: [cut],
        clipShadows: true,
        transparent: Boolean(ghost),
        opacity: ghost ? 0.45 : 1,
      })
      return colors[key]
    },

    // The model of World of a van, when the facts have one.
    model() {
      const {T, scene, cut} = this.three
      const url = this.facts.model
      if (!url) return
      const status = this.el.querySelector("[data-status]")
      status.textContent = "Loading the 3D model…"
      new T.GLTFLoader().load(
        url,
        (gltf) => {
          gltf.scene.traverse((o) => {
            if (o.isMesh) Object.assign(o, {castShadow: true, receiveShadow: true}), Object.assign(o.material, {side: T.DoubleSide, clippingPlanes: [cut], clipShadows: true})
          })
          scene.add(gltf.scene)
          status.textContent = ""
          this.draw()
        },
        undefined,
        (error) => this.fail(error),
      )
    },

    // A mesh of triangles of points of the plan (meters), in a color.
    // A mesh casts a shadow and takes the shadows on it.
    mesh(points, hex, ghost) {
      const {T} = this.three
      const out = []
      for (let i = 0; i < points.length; i += 3) out.push(...toScene(this.facts.frame, points.slice(i, i + 3)))
      const geometry = new T.BufferGeometry()
      geometry.setAttribute("position", new T.Float32BufferAttribute(out, 3))
      geometry.computeVertexNormals()
      return Object.assign(new T.Mesh(geometry, this.material(hex, ghost)), {castShadow: true, receiveShadow: true})
    },

    // The rooms (their floors, walls and roofs), the ground, and the items.
    build() {
      const {T, world, group} = this.three
      for (const g of [world, group]) for (const child of [...g.children]) g.remove(child), child.traverse((o) => o.geometry && o.geometry.dispose())
      const facts = this.facts
      if (facts.ground) {
        const {x0, y0, x1, y1} = facts.ground
        world.add(Object.assign(this.mesh(boxPoints([x0, y0, -0.02], [x1 - x0, y1 - y0, 0.02]), GROUND), {castShadow: false}))
      }
      // The grid from above, over the floors of the level and under its items.
      const {colors} = this.three
      const lines = gridLines(facts.box, facts.levels.find((l) => l.id === this.level).floor + 0.03)
      const grid = new T.Group()
      grid.userData = {grid: true}
      for (const [k, opacity] of [["minor", 0.2], ["major", 0.45]]) {
        const geometry = new T.BufferGeometry()
        const points = []
        for (let i = 0; i < lines[k].length; i += 3) points.push(...toScene(facts.frame, lines[k].slice(i, i + 3)))
        geometry.setAttribute("position", new T.Float32BufferAttribute(points, 3))
        colors[k] = colors[k] || new T.LineBasicMaterial({color: new T.Color(BLUEPRINT), transparent: true, opacity})
        grid.add(Object.assign(new T.LineSegments(geometry, colors[k]), {renderOrder: 1}))
      }
      world.add(grid)
      for (const room of facts.rooms) {
        const g = new T.Group()
        g.userData = {room}
        const p = room.plan
        const [x, y, w, d] = [p.x * INCH, p.y * INCH, p.w * INCH, p.d * INCH]
        if (room.floor !== null) {
          const hex = FLOORS[room.floor] || FLOORS.wood
          // A floor takes the shadows, and casts none: so it has no stripes
          // of its own shadow on it.
          g.add(Object.assign(this.mesh(boxPoints([x, y, room.z - room.slab], [w, d, room.slab]), hex), {castShadow: false}))
          const lines = pattern(room.floor, [x, y, w, d]).flatMap(([px, py, pw, pd]) => boxPoints([px, py, room.z], [pw, pd, 0.002]))
          if (lines.length) g.add(Object.assign(this.mesh(lines, shade(hex, PATTERNS[room.floor].shade)), {castShadow: false, userData: {pattern: true}}))
        }
        // The walls: the parts of all of them in one mesh for each color.
        const high = wallHeight(room, this.facts, this.level)
        const capped = room.level === this.level && high < room.height
        const parts = {solid: [], glass: [], sill: [], cap: []}
        for (const wall of room.walls) for (const [k, list] of Object.entries(wallParts(wall, room.z, high, capped))) parts[k].push(...list)
        for (const [k, hex] of [["solid", WALL], ["glass", GLASS], ["sill", SILL], ["cap", CAP]])
          if (parts[k].length) g.add(this.mesh(parts[k].flatMap(([bx, by, bz, bw, bd, bh]) => boxPoints([bx, by, bz], [bw, bd, bh])), hex, k === "glass"))
        if (room.roof) g.add(this.mesh(roofPoints(room.roof, [x, y, w, d], room.z), FLOORS.membrane))
        world.add(g)
      }
      for (const item of facts.items) {
        const parts = facts.looks[item.look]
        const place = placement(item, parts)
        const g = new T.Group()
        g.userData = {id: item.id || item.ghost || null, item}
        for (const {material, points: corners} of triangles(parts)) {
          const placed = []
          for (let i = 0; i < corners.length; i += 3) placed.push(...place(corners.slice(i, i + 3)))
          g.add(this.mesh(placed, color(material), Boolean(item.ghost || item.planned)))
        }
        group.add(g)
      }
      this.show()
    },

    // The level: the levels over it hide, and its cut.
    show() {
      const {world, group, cut, controls} = this.three
      const levels = shown(this.facts, this.level)
      const level = this.facts.levels.find((l) => l.id === this.level)
      cut.constant = level.cut === null ? 1000 : level.cut
      for (const g of world.children) if (g.userData.room) g.visible = levels.has(g.userData.room.level)
      // From above, the grid shows, as on a blueprint. In 3D, the patterns of
      // the floors show in its place.
      for (const g of world.children) {
        if (g.userData.grid) g.visible = this.view === "top"
        for (const m of g.children) if (m.userData.pattern) m.visible = this.view === "3d"
      }
      for (const g of group.children) g.visible = levels.has(g.userData.item.level) && !(this.away && g.userData.id === this.away)
      controls.enabled = this.view === "3d"
      // A scene that only shows lets a finger scroll the page from above:
      // there is nothing to drag. In 3D, a finger turns the house.
      this.three.renderer.domElement.style.touchAction = this.readonly && this.view === "top" ? "pan-y" : "none"
      this.size()
    },

    size() {
      const {box, renderer, top, eye, controls} = this.three
      const [w, h] = [box.clientWidth, box.clientHeight]
      if (!w || !h) return
      renderer.setSize(w, h)
      eye.aspect = w / h
      eye.updateProjectionMatrix()
      const start = this.facts.eye
      if (!this.turned) eye.position.set(...eyeAt(start, eye.fov, w / h)), controls.update()
      const v = topView(this.facts, w, h)
      Object.assign(top, {left: -v.halfW, right: v.halfW, top: v.halfH, bottom: -v.halfH})
      top.position.set(v.middle[0], 100, v.middle[1])
      top.up.set(...v.up)
      top.lookAt(v.middle[0], 0, v.middle[1])
      top.updateProjectionMatrix()
      this.top = v
      this.draw()
    },

    camera() {
      return this.view === "3d" ? this.three.eye : this.three.top
    },

    // One draw at the next frame, for all the changes before it.
    draw() {
      if (this.frame) return
      this.frame = this.win.requestAnimationFrame(() => {
        this.frame = null
        this.paint()
      })
    },

    paint() {
      const {renderer, scene, highlight, group, world} = this.three
      // The chosen item has a frame. With no chosen item, the chosen room
      // has it.
      const item = group.children.find((g) => g.userData.id && g.userData.id === this.el.getAttribute("data-item"))
      const room = world.children.find((g) => g.userData.room && g.userData.room.id && g.userData.room.id === this.el.getAttribute("data-room"))
      const chosen = item || room
      highlight.visible = Boolean(this.view === "3d" && chosen && chosen.visible && chosen.children.length)
      if (highlight.visible) highlight.setFromObject(chosen)
      renderer.render(scene, this.camera())
      this.label()
    },

    // The names of the rooms of the level, and of the ghosts, over the view
    // from above.
    label() {
      const {T, labels, box, top} = this.three
      labels.replaceChildren()
      if (this.view !== "top") return
      const [w, h] = [box.clientWidth, box.clientHeight]
      const screen = ([x, y, z]) => {
        const [sx, sy, sz] = toScene(this.facts.frame, [x, y, z])
        const at = new T.Vector3(sx, sy, sz).project(top)
        return [((at.x + 1) / 2) * w, ((1 - at.y) / 2) * h]
      }
      const pill = (point, className, html) => {
        const [left, y] = screen(point)
        const el = this.win.document.createElement("span")
        el.className = className
        el.style.left = `${left}px`
        el.style.top = `${y}px`
        el.innerHTML = html
        labels.appendChild(el)
        return el
      }
      const hub = (point, item) => {
        const el = pill(point, "absolute -translate-x-1/2 -translate-y-full whitespace-nowrap rounded-full bg-base-100 px-2 text-xs shadow", '<span class="i-ha-light">● </span>Home Assistant')
        el.dataset.hub = item.id
        if (item.planned) el.classList.add("opacity-50")
      }
      const dot = (point, state) => {
        const looks = {on: "border-base-100 bg-amber-400", off: "border-base-100 bg-gray-500"}
        const el = pill(point, `absolute size-3 -translate-x-1/2 -translate-y-1/2 rounded-full border-2 ${looks[state] || "border-dashed border-gray-400 bg-base-100"}`, "")
        el.dataset.ha = state
      }
      // A name is as wide as its room at most: a long name ends with "…".
      // The words of a ghost have a contrast of 9.5 with their pill (WCAG AA:
      // 4.5). The colors of the scene do not follow the theme of the page.
      const looks = {
        ghost: "absolute -translate-x-1/2 -translate-y-full rounded-full bg-blue-900 px-2 text-xs text-blue-50",
        room: "absolute -translate-x-1/2 -translate-y-1/2 truncate rounded bg-base-100/80 px-1 text-xs",
        item: "absolute -translate-x-1/2 -translate-y-1/2 truncate rounded bg-base-100/70 px-0.5 text-[10px] leading-tight",
      }
      // A name of a room or of an item that would cover a name already
      // there does not show: so the names never stack. The rooms go first.
      const taken = []
      const put = (text, point, kind, room) => {
        const [left, y] = screen(point)
        const most = room ? Math.max(Math.abs(screen(room[1])[0] - screen(room[0])[0]) - 4, 0) : 90
        const [w, h] = kind === "item" ? [Math.min(text.length * 5.5 + 4, most), 14] : [Math.min(text.length * 6.5 + 8, most), 18]
        const box = [left - w / 2, y - h / 2, left + w / 2, y + h / 2]
        if (kind !== "ghost" && taken.some((o) => box[0] < o[2] && o[0] < box[2] && box[1] < o[3] && o[1] < box[3])) return
        taken.push(box)
        const el = this.win.document.createElement("span")
        el.textContent = text
        el.className = looks[kind]
        el.style.left = `${left}px`
        el.style.top = `${y}px`
        if (kind !== "ghost") el.style.maxWidth = `${most}px`
        labels.appendChild(el)
      }
      // The frame of the chosen room or item: a line round it.
      const frame = ([a, b], round) => {
        const [[x0, y0], [x1, y1]] = [screen(a), screen(b)]
        const el = this.win.document.createElement("div")
        el.className = `absolute border-2 border-dashed border-primary ${round}`
        Object.assign(el.style, {left: `${Math.min(x0, x1)}px`, top: `${Math.min(y0, y1)}px`, width: `${Math.abs(x1 - x0)}px`, height: `${Math.abs(y1 - y0)}px`})
        labels.appendChild(el)
      }
      const chosenItem = this.facts.items.find((i) => i.id && i.id === this.el.getAttribute("data-item") && i.level === this.level)
      const chosenRoom = this.facts.rooms.find((r) => r.id && r.id === this.el.getAttribute("data-room") && r.level === this.level)
      if (chosenItem) {
        const [ew, ed] = extent(chosenItem)
        frame([[(chosenItem.x - 2) * INCH, (chosenItem.y - 2) * INCH, 0], [(chosenItem.x + ew + 2) * INCH, (chosenItem.y + ed + 2) * INCH, 0]], "rounded")
      } else if (chosenRoom) {
        const p = chosenRoom.plan
        frame([[p.x * INCH, p.y * INCH, 0], [(p.x + p.w) * INCH, (p.y + p.d) * INCH, 0]], "")
      }
      for (const room of this.facts.rooms) {
        const p = room.plan
        const corners = [[p.x * INCH, p.y * INCH, room.z], [(p.x + p.w) * INCH, (p.y + p.d) * INCH, room.z]]
        // With the names off, only the chosen room has its name.
        const named = this.names || room.id === this.el.getAttribute("data-room")
        if (room.level === this.level && room.name && named) put(room.name, [(p.x + p.w / 2) * INCH, (p.y + p.d / 2) * INCH, room.z], "room", corners)
      }
      // A ghost has its name. The hub of Home Assistant has a pill with the
      // light of the link (the color of data-ha on the page). A device of
      // Home Assistant has a dot: on, off, or unavailable.
      const states = JSON.parse(this.el.getAttribute("data-states") || "{}")
      for (const item of this.facts.items) {
        if (item.level !== this.level) continue
        const [ew, ed] = extent(item)
        const middle = [(item.x + ew / 2) * INCH, (item.y + ed / 2) * INCH, item.base]
        if (item.ghost) put(item.name, middle, "ghost")
        else if (this.names && item.id && item.name && !item.hub) put(item.name, middle, "item")
        if (item.hub) hub(middle, item)
        if (item.id && states[item.id]) dot(middle, states[item.id])
      }
    },

    // The pointer: a drag of an item or of the chosen room from above, or
    // a tap.
    listen() {
      const canvas = this.three.renderer.domElement
      canvas.addEventListener("pointerdown", (e) => this.down(e))
      canvas.addEventListener("pointermove", (e) => this.move(e))
      canvas.addEventListener("pointerup", (e) => this.up(e))
      canvas.addEventListener("pointercancel", () => this.cancel())
    },

    // The height of the floor of the level (meters), for the pointer.
    floorZ() {
      return this.facts.levels.find((l) => l.id === this.level).floor
    },

    // An item shows at a point of the plan (inches): its level shows, and
    // from above no room is over it.
    seen(g, point) {
      return Boolean(g.visible && g.userData.id && !(this.view === "top" && covered(this.facts, g.userData.item, point, this.level)))
    },

    // The point of the floor under the pointer (X, Z of the scene), and the
    // item under it.
    pick(e) {
      const {T, renderer, group} = this.three
      const r = renderer.domElement.getBoundingClientRect()
      const ndc = new T.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1)
      const ray = new T.Raycaster()
      ray.setFromCamera(ndc, this.camera())
      const plane = new T.Plane(new T.Vector3(0, 1, 0), -this.floorZ())
      const point = new T.Vector3()
      const floor = ray.ray.intersectPlane(plane, point)
      const at = fromScene(this.facts.frame, point.x, point.z)
      const hit = ray.intersectObjects(group.children.filter((g) => this.seen(g, at)), true)[0]
      let g = hit && hit.object
      while (g && !g.userData.id) g = g.parent
      return {item: g || null, floor: floor && {x: point.x, z: point.z}}
    },

    // The item nearest to a tap that hits no item: the center of each item
    // that shows, on the screen, NEAR pixels from the tap at most. A tap on
    // the floor of a room does not take an item of a level under the room.
    near(e, floor) {
      const {T, renderer, group} = this.three
      const r = renderer.domElement.getBoundingClientRect()
      const {cx, cy} = this.facts.frame
      const at = floor && fromScene(this.facts.frame, floor.x, floor.z)
      let best = null
      let reach = NEAR
      for (const g of group.children) {
        const item = g.userData.item
        const {x, y} = center(item, 0, 0)
        if (!this.seen(g, {x, y}) || (at && !this.seen(g, at))) continue
        const p = new T.Vector3(x * INCH - cx, item.base + (item.h * INCH) / 2, y * INCH - cy).project(this.camera())
        const far = Math.hypot(r.left + ((p.x + 1) / 2) * r.width - e.clientX, r.top + ((1 - p.y) / 2) * r.height - e.clientY)
        if (far <= reach) [best, reach] = [g, far]
      }
      return best
    },

    // The groups that move with a drag: the item, or the chosen room with
    // its items. Null when nothing moves.
    movers(item, floor) {
      if (item) return item.userData.item.id ? {item, groups: [item]} : null
      const id = this.el.getAttribute("data-room")
      const at = fromScene(this.facts.frame, floor.x, floor.z)
      const room = this.facts.rooms.find((r) => r.id === id && r.movable && roomAt(this.facts, at, this.level) === id)
      if (!room) return null
      const {world, group} = this.three
      return {
        room,
        groups: [...world.children.filter((g) => g.userData.room === room), ...group.children.filter((g) => g.userData.item.room === room.id)],
      }
    },

    down(e) {
      const {item, floor} = this.pick(e)
      const movers = this.view === "top" && floor && !this.readonly ? this.movers(item, floor) : null
      this.drag = {sx: e.clientX, sy: e.clientY, item, floor, movers, moved: false}
      if (movers) e.target.setPointerCapture(e.pointerId)
    },

    move(e) {
      const drag = this.drag
      if (!drag || !drag.movers) return
      if (!drag.moved && Math.hypot(e.clientX - drag.sx, e.clientY - drag.sy) <= TAP) return
      drag.moved = true
      const {floor} = this.pick(e)
      if (!floor) return
      // The move goes on the grid: the back corner of an item on 3 inches,
      // and a room by 6 inches.
      const {x, y} = planMove(floor.x - drag.floor.x, floor.z - drag.floor.z)
      const item = drag.movers.item && drag.movers.item.userData.item
      const [dx, dy] = item ? [snap(item.x + x, ITEM_GRID) - item.x, snap(item.y + y, ITEM_GRID) - item.y] : [snap(x), snap(y)]
      for (const g of drag.movers.groups) g.position.set(dx * INCH, 0, dy * INCH)
      this.draw()
    },

    up(e) {
      const drag = this.drag
      this.drag = null
      if (!drag) return
      if (drag.moved) return this.drop(drag.movers)
      if (Math.hypot(e.clientX - drag.sx, e.clientY - drag.sy) > TAP) return
      const hit = drag.item || this.near(e, drag.floor)
      const tapped = hit && hit.userData.item
      if (this.readonly) return this.choose(tapped, drag.floor)
      if (tapped && tapped.ghost) return this.pushEvent("ha_add_device", {id: tapped.ghost})
      if (tapped) return this.pushEvent("open_item", {id: tapped.id})
      if (this.view === "top" && drag.floor) {
        const room = roomAt(this.facts, fromScene(this.facts.frame, drag.floor.x, drag.floor.z), this.level)
        if (room) this.pushEvent("select_room", {id: room})
      }
    },

    // A tap on a scene that only shows: the item, else the room under the
    // tap from above, is the choice of the page. Its name goes in
    // data-picked.
    choose(tapped, floor) {
      const id = (tapped && tapped.id) || null
      const room = !id && this.view === "top" && floor ? roomAt(this.facts, fromScene(this.facts.frame, floor.x, floor.z), this.level) : null
      for (const [name, value] of [["data-item", id], ["data-room", room]]) {
        if (value) this.el.setAttribute(name, value)
        else this.el.removeAttribute(name)
      }
      const name = (r) => (this.facts.rooms.find((x) => x.id === r) || {}).name
      const names = id ? [tapped.name, name(tapped.room)] : [name(room)]
      this.el.querySelector("[data-picked]").textContent = names.filter(Boolean).join(" · ")
    },

    // The drop of a drag: the item at its new place, or the room moved.
    drop({item, room, groups}) {
      const p = groups[0].position
      const move = planMove(p.x, p.z)
      const back = () => this.build()
      if (room) return this.pushEvent("move_room", {id: room.id, dx: snap(move.x), dy: snap(move.y)}, back)
      const facts = item.userData.item
      const at = center(facts, move.x, move.y)
      const target = roomAt(this.facts, at, facts.level) || facts.room
      this.pushEvent("place_item", {id: facts.id, room: target, ...at}, back)
    },

    cancel() {
      if (this.drag && this.drag.movers) for (const g of this.drag.movers.groups) g.position.set(0, 0, 0)
      this.drag = null
      this.draw()
    },
  }
}
