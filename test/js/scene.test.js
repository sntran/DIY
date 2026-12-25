// The tests of assets/js/scene.js: a house or a van as one scene, from
// above and in 3D. three.js is a small fake here: the tests check what the
// hook asks of it, not the picture.
import {test} from "node:test"
import assert from "node:assert/strict"
import {
  INCH, SCRIPTS, COLORS, OTHER, FLOORS, WALL, GROUND, CAP, GLASS, PATTERNS, FOOT, BLUEPRINT,
  color, lift, bounds, triangles, placement, rotate, toScene, planMove, fromScene, shown, roomAt,
  covered, extent, center, snap, topView, arrows, arrow, reach, eyeAt, boxPoints, wallParts, wallHeight, pattern, shade,
  roofPoints, loader, sceneHook, gridLines,
} from "../../assets/js/scene.js"

const near = (a, b) => assert.ok(Math.abs(a - b) < 1e-9, `${a} is not ${b}`)

test("the color of a material, or of the class of a face", () => {
  assert.equal(color("white"), COLORS.white)
  assert.equal(color("i-glass-dark i-face"), COLORS["glass-dark"])
  assert.equal(color("i-steel-~"), COLORS.steel)
  assert.equal(color("i-gray-t"), COLORS.gray)
  assert.equal(color("plasma"), OTHER)
})

test("a point of a loop on an axis", () => {
  assert.deepEqual(lift("x", [1, 2], 3), [3, 1, 2])
  assert.deepEqual(lift("y", [1, 2], 3), [2, 3, 1])
  assert.deepEqual(lift("z", [1, 2], 3), [1, 2, 3])
})

const box = ["box", [0, 0, 0], [1, 2, 3], "white"]
const cyl = ["cyl", [1, 1, 0], 0.5, 2, "steel"]
const prism = ["prism", [[0, 0], [1, 0], [1, 1]], 0, 1, "wood"]
const along = ["prism", "x", [[0, 0], [1, 0], [0, 1]], 2, 1, "dark"]
const face = ["face", [[0, 0, 5], [1, 0, 5], [1, 1, 5]], [0, 0, 1], "i-glass"]
const hull = ["hull", [[0, 0], [2, 0], [2, 1]], 1.5, {}, "white", []]

test("the box of a model: each kind of part, and the parts of a group", () => {
  assert.deepEqual(bounds([box]), [[0, 0, 0], [1, 2, 3]])
  assert.deepEqual(bounds([cyl]), [[0.5, 0.5, 0], [1.5, 1.5, 2]])
  assert.deepEqual(bounds([prism]), [[0, 0, 0], [1, 1, 1]])
  assert.deepEqual(bounds([along]), [[2, 0, 0], [3, 1, 1]])
  assert.deepEqual(bounds([face]), [[0, 0, 5], [1, 1, 5]])
  assert.deepEqual(bounds([hull]), [[0, 0, 0], [1.5, 2, 1]])
  assert.deepEqual(bounds([["group", [box, ["nothing"]]]]), [[0, 0, 0], [1, 2, 3]])
})

test("the triangles of a model, with the material of each part", () => {
  const tris = triangles([box, cyl, prism, along, ["group", [face, hull]], ["nothing"]])
  assert.deepEqual(tris.map((t) => t.material), ["white", "steel", "wood", "dark", "i-glass", "white"])
  // A box: two triangles for each of its 6 faces.
  assert.equal(tris[0].points.length, 12 * 9)
  // A cylinder of 24 sides: 22 triangles for each end, and 48 round it.
  assert.equal(tris[1].points.length, (22 * 2 + 48) * 9)
  // A face of 3 corners: 1 triangle.
  assert.deepEqual(tris[4].points, [0, 0, 5, 1, 0, 5, 1, 1, 5])
  // A hull goes across, from x = 0 to its width.
  assert.equal(Math.max(...tris[5].points.filter((_, i) => i % 3 === 0)), 1.5)
})

test("a quarter turn takes the front to the right", () => {
  assert.deepEqual(rotate([1, 2], 0, [10, 20]), [1, 2])
  assert.deepEqual(rotate([1, 2], 1, [10, 20]), [2, 9])
  assert.deepEqual(rotate([1, 2], 2, [10, 20]), [9, 18])
  assert.deepEqual(rotate([1, 2], 3, [10, 20]), [18, 1])
})

test("the place of an item: its size, its turn, its corner and its base", () => {
  const item = {x: 10, y: 20, w: 20, d: 40, h: 10, turn: 0, base: 0.5}
  const place = placement(item, [box])
  // The box of 1 by 2 by 3 m gets 20 by 40 by 10 in.
  const far = place([1, 2, 3])
  near(far[0], 30 * INCH), near(far[1], 60 * INCH), near(far[2], 0.5 + 10 * INCH)
  // A flat model keeps its height.
  const flat = placement({...item, turn: 1, base: 0}, [face])
  near(flat([1, 1, 5])[2], 0)
})

test("the points of the plan in the scene, and back", () => {
  const frame = {cx: 1, cy: 2}
  const [x, y, z] = toScene(frame, [3, 5, 0.7])
  near(x, 2), near(y, 0.7), near(z, 3)
  const back = fromScene(frame, x, z)
  near(back.x, 3 / INCH), near(back.y, 5 / INCH)
  assert.deepEqual(planMove(INCH, -2 * INCH), {x: 1, y: -2})
})

// A house: floor 1 with two rooms (a yard and a kitchen with walls), a
// roof, and three items (one with no id: the furniture).
const facts = {
  kind: "house", top: "back", turn: false, level: "ground",
  frame: {cx: 2, cy: 2}, box: {x0: -1, y0: -1, x1: 5, y1: 5},
  levels: [{id: "ground", name: "Floor 1", floor: 0.3, cut: 1.5}, {id: "roof", name: "Roof", floor: 3, cut: null}],
  rooms: [
    {id: "kitchen", name: "Kitchen", level: "ground", place: "indoor", plan: {x: 0, y: 0, w: 100, d: 80}, z: 0.3, slab: 0.3, floor: "tile", walls: [{at: [0, 0, 100, 0], open: [[40, 80, 0.9, 2.1, true]]}, {at: [0, 80, 0, 0], open: [[20, 52, 0, 2.05, false]]}], height: 2.4, roof: null, movable: true},
    {id: "yard", name: "Yard", level: "ground", place: "outdoor", plan: {x: 0, y: 80, w: 100, d: 60}, z: 0.02, slab: 0.02, floor: "marble", walls: [], height: 2.4, roof: null, movable: false},
    {id: "top", name: "", level: "roof", place: "roof", plan: {x: 0, y: 0, w: 100, d: 80}, z: 3, slab: 0, floor: null, walls: [], height: 2.4, roof: {n: 2, heights: [[3, 3], [4, 4]]}, movable: true},
  ],
  items: [
    {id: "i1", room: "kitchen", level: "ground", name: "Fridge", x: 10, y: 10, w: 20, d: 30, h: 60, turn: 1, base: 0.3, look: "seat", planned: false},
    {id: "i2", room: "top", level: "roof", name: "Hub", x: 0, y: 0, w: 10, d: 10, h: 2, turn: 0, base: 3, look: "fan", planned: true, hub: true},
    {id: null, room: "kitchen", level: "ground", x: 50, y: 10, w: 10, d: 10, h: 10, turn: 2, base: 0.3, look: "fan"},
    {id: null, ghost: "d1", name: "Lamp", room: "kitchen", level: "ground", x: 70, y: 40, w: 10, d: 10, h: 10, turn: 0, base: 0.3, look: "fan"},
  ],
  looks: {seat: [box], fan: [box, face]},
  ground: {x0: -1, y0: -1, x1: 5, y1: 5},
  model: null,
  eye: {target: [0, 1, 0], position: [3, 5, 4], near: 3, far: 60, fit: 4},
}

test("the levels that show, and the room under a point", () => {
  assert.deepEqual([...shown(facts, "ground")], ["ground"])
  assert.deepEqual([...shown(facts, "roof")], ["ground", "roof"])
  assert.equal(roomAt(facts, {x: 5, y: 5}, "ground"), "kitchen")
  assert.equal(roomAt(facts, {x: 5, y: 100}, "ground"), "yard")
  assert.equal(roomAt(facts, {x: 5, y: 100}, "roof"), null)
})

test("from above, a room hides the items of the levels under it", () => {
  const [fridge, hub] = facts.items
  // The roof is over the kitchen, and not over the yard.
  assert.equal(covered(facts, fridge, {x: 20, y: 20}, "ground"), false)
  assert.equal(covered(facts, fridge, {x: 20, y: 20}, "roof"), true)
  assert.equal(covered(facts, fridge, {x: 20, y: 100}, "roof"), false)
  assert.equal(covered(facts, hub, {x: 5, y: 5}, "roof"), false)
  // A van with no model of World does not draw its roof: the roof hides
  // nothing. The model draws it.
  const zone = {...facts, rooms: facts.rooms.map((r) => (r.id === "top" ? {...r, roof: null} : r))}
  assert.equal(covered(zone, fridge, {x: 20, y: 20}, "roof"), false)
  assert.equal(covered({...zone, model: "/van.glb"}, fridge, {x: 20, y: 20}, "roof"), true)
})

test("the extent and the center of an item that moves, and the grid of a room", () => {
  assert.deepEqual(extent({w: 20, d: 30, turn: 1}), [30, 20])
  assert.deepEqual(extent({w: 20, d: 30, turn: 2}), [20, 30])
  assert.deepEqual(center({x: 10, y: 10, w: 20, d: 30, turn: 0}, 5.4, -2.6), {x: 25, y: 22})
  assert.equal(snap(8), 6)
  assert.equal(snap(-2), 0)
  assert.ok(Object.is(snap(-2), 0))
  assert.equal(snap(8, 3), 9)
})

test("the lines of the grid: one for each foot, and a darker one for each 5 feet", () => {
  const lines = gridLines({x0: -0.1, y0: 0, x1: 6 * FOOT + 0.1, y1: FOOT}, 0.5)
  // Across: 7 lines at 0 to 6 feet, the lines at 0 and 5 feet darker. Along:
  // the lines at 0 and 1 foot.
  assert.equal(lines.major.length / 6, 2 + 1)
  assert.equal(lines.minor.length / 6, 5 + 1)
  assert.deepEqual(lines.major.slice(0, 6), [0, 0, 0.5, 0, FOOT, 0.5])
  assert.ok(lines.minor.every((v, i) => i % 3 !== 2 || v === 0.5))
})

test("the view from above: the back or the front at the top, and a van on a wide canvas", () => {
  const house = topView(facts, 360, 640)
  assert.equal(house.wide, false)
  assert.deepEqual(house.up, [0, 0, -1])
  assert.deepEqual(house.middle, [0, 0])
  assert.ok(house.halfH > house.halfW)
  // A house does not turn on a wide canvas.
  assert.equal(topView(facts, 900, 400).wide, false)
  const van = {...facts, top: "front", turn: true}
  assert.deepEqual(topView(van, 360, 640).up, [0, 0, 1])
  const wide = topView(van, 900, 400)
  assert.equal(wide.wide, true)
  assert.deepEqual(wide.up, [1, 0, 0])
  near(wide.halfW / wide.halfH, 900 / 400)
})

test("the arrow keys move as the screen of the view from above", () => {
  // The house: right is +x, and down is +y.
  assert.deepEqual(arrows({up: [0, 0, -1]}), [1, 0, 0, 1])
  // A tall van: right is -x (the side of the door), and down is -y (the back).
  assert.deepEqual(arrows({up: [0, 0, 1]}), [-1, 0, 0, -1])
  // A wide van: right is +y (the front), and down is -x.
  assert.deepEqual(arrows({up: [1, 0, 0]}), [0, 1, -1, 0])
  const house = [1, 0, 0, 1]
  assert.deepEqual(arrow("ArrowRight", false, house), {dx: 6, dy: 0})
  assert.deepEqual(arrow("ArrowLeft", true, house), {dx: -24, dy: 0})
  assert.deepEqual(arrow("ArrowUp", false, house), {dx: 0, dy: -6})
  assert.deepEqual(arrow("ArrowDown", false, house), {dx: 0, dy: 6})
  assert.equal(arrow("Enter", false, house), null)
})

test("the 3D view starts farther on a narrow canvas, or far enough to fill it", () => {
  assert.equal(reach(2), 1)
  assert.equal(reach(0.1), 2.2)
  near(reach(1), 1.3)
  const van = {target: [0, 1, 0], position: [1, 1, 0]}
  assert.deepEqual(eyeAt(van, 38, 2), [1, 1, 0])
  const house = {target: [0, 0, 0], position: [3, 4, 0], fit: 1}
  const at = eyeAt(house, 90, 2)
  near(Math.hypot(...at), 1 / Math.sin(Math.PI / 4))
  near(at[0] / at[1], 3 / 4)
  // A narrow canvas: the eye goes farther.
  assert.ok(Math.hypot(...eyeAt(house, 90, 0.5)) > Math.hypot(...at))
})

test("the parts of a wall: around a window and a door, cut at a height", () => {
  // A wall of 100 in along x, with a window from 40 to 80 in: the wall at
  // its left and at its right, under it and over it, its glass and its sill.
  const full = wallParts({at: [0, 0, 100, 0], open: [[40, 80, 0.9, 2.1, true]]}, 0.3, 2.4, false)
  assert.equal(full.solid.length, 4)
  const [left, under, over, right] = full.solid
  near(left[0], -0.05), near(left[3], 40 * INCH + 0.05), near(left[4], 0.1), near(left[5], 2.4)
  near(under[2], 0.3), near(under[5], 0.9)
  near(over[2], 0.3 + 2.1), near(over[5], 0.3)
  near(right[0] + right[3], 100 * INCH + 0.05)
  assert.equal(full.glass.length, 1)
  near(full.glass[0][4], 0.02)
  assert.equal(full.sill.length, 1)
  assert.deepEqual(full.cap, [])
  // Cut at 1.2 m: no wall over the window, and a dark top on each part
  // that goes up to the cut. A wall along y (its ends in any order), and a
  // door with no wall under it.
  const cut = wallParts({at: [0, 80, 0, 0], open: [[50, 80, 0, 2.05, false], [10, 20, 0.9, 2.1, true]]}, 0, 1.2, true)
  assert.equal(cut.solid.length, 4)
  assert.ok(cut.solid.every((b) => b[3] === 0.1))
  near(cut.glass[0][5], 0.3)
  assert.equal(cut.cap.length, 3)
  near(cut.cap[0][2], 1.19)
})

test("the patterns of the floors, and a darker or lighter color", () => {
  // Wood: the seams go along the long side, so the planks are long.
  const wood = pattern("wood", [0, 0, 2, 1])
  assert.ok(wood.length > 0 && wood.every(([, , w, d]) => w === 2 && Math.abs(d - PATTERNS.wood.line) < 1e-9))
  const tall = pattern("wood", [0, 0, 1, 2])
  assert.ok(tall.length > 0 && tall.every(([, , , d]) => d === 2))
  // Tile: a grid, both ways.
  const tile = pattern("tile", [0, 0, 1, 1])
  assert.equal(tile.length, 4)
  assert.deepEqual(pattern("carpet", [0, 0, 1, 1]), [])
  assert.equal(shade(0x808080, 0.5), 0x404040)
  assert.equal(shade(0xf0f0f0, 2), 0xffffff)
})

test("the points of a box, and a roof with its ends", () => {
  assert.equal(boxPoints([0, 0, 0], [1, 1, 1]).length, 12 * 9)
  // A grid of 2 by 2: two triangles, and the ends where it is over its eaves.
  const roof = roofPoints({n: 2, heights: [[3, 3], [4, 4]]}, [0, 0, 1, 1], 3)
  assert.equal(roof.length, (2 + 3 * 2) * 9)
  assert.equal(roofPoints({n: 2, heights: [[3, 3], [3, 3]]}, [0, 0, 1, 1], 3).length, 2 * 9)
})

test("the walls of the shown level stop at its cut", () => {
  const kitchen = facts.rooms[0]
  near(wallHeight(kitchen, facts, "ground"), 1.2)
  assert.equal(wallHeight(kitchen, facts, "roof"), 2.4)
  assert.equal(wallHeight({...kitchen, height: 0.5}, facts, "ground"), 0.5)
  assert.equal(wallHeight({...kitchen, z: 2}, facts, "ground"), 0)
  assert.equal(wallHeight({...kitchen, level: "roof"}, facts, "roof"), 2.4)
})

test("the scripts of three.js load one after the other, one time", async () => {
  const added = []
  const doc = {
    createElement: () => ({}),
    head: {appendChild: (el) => (added.push(el.src), setTimeout(() => el.onload()))},
  }
  const load = loader(doc)
  await load()
  await load()
  assert.deepEqual(added, SCRIPTS)

  const bad = loader({createElement: () => ({}), head: {appendChild: (el) => setTimeout(() => el.onerror())}})
  await assert.rejects(bad(), /did not load/)
})

// A small fake of three.js: each object keeps what the hook gives it. A
// point of the scene goes to the screen at x / 10 and -z / 10.
function fakeThree() {
  const log = {renders: [], loads: []}
  const vec = () => ({x: 0, y: 0, z: 0, set(x, y, z) { Object.assign(this, {x, y, z}); return this }})
  class Obj {
    constructor() { this.children = []; this.position = vec(); this.up = vec(); this.userData = {}; this.visible = true }
    add(...c) { for (const o of c) o.parent = this, this.children.push(o) }
    remove(o) { this.children = this.children.filter((x) => x !== o) }
    traverse(f) { f(this); for (const c of this.children) c.traverse(f) }
  }
  let hit = null
  let floor = {x: 0, z: 0}
  let behind = false
  const T = {
    sRGBEncoding: "srgb", DoubleSide: "double", PCFSoftShadowMap: "soft",
    WebGLRenderer: class {
      constructor() {
        this.shadowMap = {}
        this.domElement = {style: {}, listeners: {}, addEventListener(t, f) { this.listeners[t] = f }, getBoundingClientRect: () => ({left: 0, top: 0, width: 100, height: 200}), setPointerCapture() {}}
      }
      setPixelRatio(r) { this.ratio = r }
      setSize(w, h) { this.size = [w, h] }
      render(scene, camera) { log.renders.push(camera) }
      dispose() { log.disposed = true }
    },
    Scene: class extends Obj {}, Group: class extends Obj {},
    HemisphereLight: class extends Obj {},
    DirectionalLight: class extends Obj {
      constructor() { super(); this.target = new Obj(); this.shadow = {camera: {}, mapSize: {set(w, h) { Object.assign(this, {w, h}) }}} }
    },
    Mesh: class extends Obj { constructor(geometry, material) { super(); Object.assign(this, {geometry, material}) } },
    LineSegments: class extends Obj { constructor(geometry, material) { super(); Object.assign(this, {geometry, material}) } },
    LineBasicMaterial: class { constructor(o) { Object.assign(this, o) } },
    BufferGeometry: class { setAttribute(n, a) { this[n] = a } computeVertexNormals() {} dispose() { log.disposedGeometry = (log.disposedGeometry || 0) + 1 } },
    Float32BufferAttribute: class { constructor(a, n) { Object.assign(this, {a, n}) } },
    Color: class { constructor(hex) { this.hex = hex } convertSRGBToLinear() { return this } },
    MeshStandardMaterial: class { constructor(o) { Object.assign(this, o) } },
    OrthographicCamera: class extends Obj { lookAt(...p) { this.at = p } updateProjectionMatrix() {} },
    PerspectiveCamera: class extends Obj { constructor(fov) { super(); this.fov = fov } updateProjectionMatrix() {} },
    OrbitControls: class { constructor() { this.target = vec(); this.listeners = {} } addEventListener(t, f) { this.listeners[t] = f } update() { log.updated = true } },
    Plane: class { constructor(n, c) { this.normal = n; this.constant = c } },
    Vector2: class { constructor(x, y) { Object.assign(this, {x, y}) } },
    Vector3: class { constructor(x = 0, y = 0, z = 0) { Object.assign(this, {x, y, z}) } project() { return {x: this.x / 10, y: -this.z / 10, z: behind ? 2 : 0} } },
    BoxHelper: class extends Obj { setFromObject(o) { this.on = o } },
    Raycaster: class {
      constructor() { this.ray = {intersectPlane: (plane, point) => (floor ? Object.assign(point, floor) : null)} }
      setFromCamera(ndc, camera) { this.ndc = ndc; this.camera = camera }
      intersectObjects(objects) { log.picked = objects; return hit ? [{object: hit}] : [] }
    },
    GLTFLoader: class { load(url, ok, progress, no) { log.loads.push({url, ok, no}) } },
  }
  return {T, log, Obj, setHit: (o) => (hit = o), setFloor: (f) => (floor = f), setBehind: (b) => (behind = b)}
}

// An element of the page: it keeps its children, its classes and its style.
function element() {
  return {
    style: {}, dataset: {}, children: [], attrs: {}, className: "", textContent: "", innerHTML: "",
    classList: {list: [], add(c) { this.list.push(c) }},
    setAttribute(k, v) { this.attrs[k] = v },
    appendChild(c) { this.children.push(c) },
    replaceChildren() { this.children = [] },
  }
}

function setup(sceneFacts = facts, {three = fakeThree(), root = true, storage = {}, readonly = false} = {}) {
  const frames = []
  const status = {textContent: ""}
  const picked = {textContent: ""}
  const canvasBox = {clientWidth: 360, clientHeight: 640, children: [], appendChild(el) { this.children.push(el) }}
  // The group of the buttons of the levels: new buttons take the place of
  // the old ones.
  const levelGroup = {replaceChildren: (...list) => buttons.splice(2, buttons.length - 3, ...list)}
  const button = (key, v) => ({
    dataset: {[key]: v}, attrs: {}, parentNode: levelGroup,
    setAttribute(k, x) { this.attrs[k] = x },
    hasAttribute(k) { return k === "data-names" && "names" in this.dataset },
    cloneNode: () => button(key, v),
  })
  const buttons = ["top", "3d"].map((v) => button("view", v)).concat(sceneFacts.levels.map((l) => button("level", l.id)), [button("names", "")])
  let observed = null
  let watched = null
  const doc = {createElement: () => element()}
  const win = {
    THREE: three.T,
    document: doc,
    requestAnimationFrame: (f) => (frames.push(f), frames.length),
    // The storage of the device: a map, or a browser that refuses it.
    localStorage: storage === null
      ? {getItem() { throw new Error("no") }, setItem() { throw new Error("no") }}
      : {getItem: (k) => (k in storage ? storage[k] : null), setItem: (k, v) => (storage[k] = v)},
    ResizeObserver: class { constructor(f) { observed = f } observe() {} disconnect() { three.log.disconnected = true } },
    MutationObserver: class { constructor(f) { watched = f } observe(el, o) { this.o = o } disconnect() { three.log.unwatched = true } },
  }
  const attrs = {"data-scene": JSON.stringify(sceneFacts), "data-item": null, "data-room": null, "data-states": "{}"}
  if (readonly) attrs["data-readonly"] = ""
  const listeners = {}
  const docListeners = {}
  const rootEl = {listeners: {}, addEventListener(t, f) { this.listeners[t] = f }, removeEventListener(t) { delete this.listeners[t] }}
  const el = {
    ownerDocument: {
      defaultView: win,
      addEventListener: (t, f) => (docListeners[t] = f),
      removeEventListener: (t) => delete docListeners[t],
    },
    getAttribute: (k) => attrs[k],
    hasAttribute: (k) => k in attrs && attrs[k] !== null,
    // The hook changes the attributes of a scene that only shows: the page
    // sees the change as for a change of the server.
    setAttribute: (k, v) => ((attrs[k] = v), watched()),
    removeAttribute: (k) => ((attrs[k] = null), watched()),
    addEventListener: (t, f) => (listeners[t] = f),
    removeEventListener: (t) => delete listeners[t],
    closest: () => (root ? rootEl : null),
    querySelector: (sel) => (sel === "[data-canvas]" ? canvasBox : sel === "[data-picked]" ? picked : status),
    querySelectorAll: (sel) => buttons.filter((b) => (sel.includes("data-view") ? b.dataset.view : sel.includes("data-names") ? "names" in b.dataset : b.dataset.level)),
  }
  const pushed = []
  const hook = Object.assign({el, pushEvent: (n, p, cb) => (pushed.push([n, p]), cb && cb())}, sceneHook(() => Promise.resolve()))
  const flush = () => { while (frames.length) frames.shift()() }
  const change = (k, v) => ((attrs[k] = v), watched())
  return {hook, three, attrs, status, picked, canvasBox, buttons, listeners, docListeners, rootEl, el, pushed, flush, frames, change, resize: () => observed(), win, storage}
}

const click = (t, b) => t.listeners.click({target: {closest: () => b}})
const labels = (t) => t.hook.three.labels.children
const pointer = (t, type, x, y) => t.hook.three.renderer.domElement.listeners[type]({clientX: x, clientY: y, pointerId: 1, target: t.hook.three.renderer.domElement})
// The group of an item, and a part of it for a pick.
const part = (t, id) => t.hook.three.group.children.find((g) => g.userData.id === id).children[0]

test("the hook draws the house from above at the next frame: floors, walls, roof, ground and items", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const {renderer, group, world, top, eye, labels: names} = t.hook.three
  assert.equal(renderer.ratio, 1)
  assert.deepEqual(t.canvasBox.children, [renderer.domElement, names])
  assert.equal(names.className, "pointer-events-none absolute inset-0 overflow-hidden")
  // The ground, and a group for each room: the kitchen has its floor, the
  // joints of its tiles, and its walls with the glass and the sill of a
  // window and their dark tops. The yard has its floor (of an other
  // material: wood), and the roof its slopes.
  // The grid from above comes after the ground.
  assert.equal(world.children.length, 5)
  const [, grid, kitchen, yard, roof] = world.children
  assert.equal(grid.visible, true)
  assert.deepEqual(grid.children.map((l) => [l.material.opacity, l.material.color.hex, l.renderOrder]), [[0.2, BLUEPRINT, 1], [0.45, BLUEPRINT, 1]])
  // From above, the floors have no patterns: the grid is in their place.
  assert.equal(kitchen.children[1].visible, false)
  assert.deepEqual(kitchen.children.map((m) => m.material.color.hex), [FLOORS.tile, shade(FLOORS.tile, 0.86), WALL, GLASS, 0xfbfbfc, CAP])
  // The glass is pale. A floor takes shadows and casts none; a wall casts.
  assert.equal(kitchen.children[3].material.transparent, true)
  assert.deepEqual([kitchen.children[0].castShadow, kitchen.children[0].receiveShadow, kitchen.children[2].castShadow], [false, true, true])
  assert.equal(renderer.shadowMap.enabled, true)
  const sun = t.hook.three.scene.children.find((o) => o.shadow)
  assert.equal(sun.castShadow, true)
  assert.equal(sun.shadow.mapSize.w, 2048)
  assert.equal(sun.shadow.camera.right, 6)
  assert.equal(yard.children[0].material.color.hex, FLOORS.wood)
  assert.equal(world.children[0].material.color.hex, GROUND)
  assert.equal(roof.children.length, 1)
  // The roof hides on floor 1, and its item too.
  assert.deepEqual(world.children.slice(2).map((g) => g.visible), [true, true, false])
  assert.deepEqual(group.children.map((g) => g.visible), [true, false, true, true])
  // A planned item and a ghost are pale. The same color shares its material.
  assert.equal(part(t, "i2").material.opacity, 0.45)
  assert.equal(part(t, "d1").material.transparent, true)
  // The walls of floor 1 are cut: 1.2 m high.
  const ys = kitchen.children[2].geometry.position.a.filter((_, i) => i % 3 === 1)
  near(Math.max(...ys), 1.5)
  // One draw for all the changes before the next frame.
  assert.equal(t.frames.length, 1)
  t.flush()
  assert.deepEqual(t.three.log.renders, [top])
  // The view from above looks down, with the back at the top.
  assert.deepEqual(top.up, {...top.up, x: 0, y: 0, z: -1})
  assert.equal(top.position.y, 100)
  // The 3D view starts far enough to fill the canvas.
  near(Math.hypot(eye.position.x, eye.position.y - 1, eye.position.z), 4 / Math.sin(Math.atan(Math.tan((38 * Math.PI) / 360) * (360 / 640))))
  // The names are off at first: only the ghost has its name.
  assert.equal(t.buttons.at(-1).attrs["aria-pressed"], "false")
  assert.deepEqual(labels(t).map((l) => l.textContent), ["Lamp"])
  assert.match(labels(t)[0].className, /bg-blue-900/)
  // No model of World.
  assert.deepEqual(t.three.log.loads, [])
  assert.equal(t.rootEl.listeners.keydown !== undefined, true)
})

test("the model of World of a van loads, and a van has no ground", async () => {
  const van = {...facts, kind: "van", top: "front", turn: true, ground: null, model: "/van.gltf", eye: {target: [0, 1, 0], position: [1, 2, 3], near: 2, far: 14}}
  const t = setup(van, {root: false})
  t.hook.mounted()
  await t.hook.ready
  assert.equal(t.hook.root, t.el)
  assert.equal(t.status.textContent, "Loading the 3D model…")
  assert.equal(t.hook.three.world.children.length, 4)
  const [{url, ok, no}] = t.three.log.loads
  assert.equal(url, "/van.gltf")
  const model = new t.three.Obj()
  const mesh = Object.assign(new t.three.Obj(), {isMesh: true, material: {}})
  model.add(mesh, new t.three.Obj())
  ok({scene: model})
  assert.equal(mesh.material.side, "double")
  assert.deepEqual([mesh.castShadow, mesh.receiveShadow, mesh.material.clipShadows], [true, true, true])
  assert.deepEqual(mesh.material.clippingPlanes, [t.hook.three.cut])
  assert.equal(t.status.textContent, "")
  no(new Error("gone"))
  assert.equal(t.status.textContent, "The picture did not load. Load the page again.")
  // The 3D view starts from its place, farther on a narrow canvas.
  near(t.hook.three.eye.position.x, 1 * reach(360 / 640))
})

test("three.js that does not load gives a note, and the page goes on", async () => {
  const t = setup()
  Object.assign(t.hook, sceneHook(() => Promise.reject(new Error("no"))))
  t.hook.mounted()
  await t.hook.ready
  assert.equal(t.status.textContent, "The picture did not load. Load the page again.")
  assert.equal(t.hook.error.message, "no")
  // With no three.js, a button, a new scene and the end do nothing more.
  click(t, t.buttons[1])
  click(t, t.buttons[3])
  t.change("data-scene", JSON.stringify({...facts, items: []}))
  t.hook.destroyed()
  assert.equal(t.three.log.disposed, undefined)
  assert.equal(t.three.log.unwatched, true)
})

test("the buttons: the 3D view, and the roof with the house under it", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const {controls, cut, eye, world} = t.hook.three
  assert.equal(cut.constant, 1.5)
  assert.equal(controls.enabled, false)
  click(t, null)
  click(t, t.buttons[1])
  assert.equal(t.hook.view, "3d")
  assert.deepEqual(t.buttons.map((b) => b.attrs["aria-pressed"]), ["false", "true", "true", "false", "false"])
  assert.equal(controls.enabled, true)
  t.flush()
  assert.equal(t.three.log.renders.at(-1), eye)
  // In 3D, no names over the scene.
  assert.equal(labels(t).length, 0)
  click(t, t.buttons[3])
  assert.equal(t.hook.level, "roof")
  assert.deepEqual(t.buttons.map((b) => b.attrs["aria-pressed"]), ["false", "true", "false", "true", "false"])
  // The roof shows all: no cut. The walls of floor 1 are whole.
  assert.equal(cut.constant, 1000)
  assert.deepEqual(t.hook.three.world.children.slice(2).map((g) => g.visible), [true, true, true])
  // In 3D, no grid, and the floors have their patterns.
  assert.equal(t.hook.three.world.children[1].visible, false)
  assert.equal(t.hook.three.world.children[2].children[1].visible, true)
  const ys = t.hook.three.world.children[2].children[2].geometry.position.a.filter((_, i) => i % 3 === 1)
  near(Math.max(...ys), 2.7)
  // With whole walls, no dark tops.
  assert.ok(!t.hook.three.world.children[2].children.some((m) => m.material.color.hex === CAP))
  assert.ok(world !== undefined)
  // A turn of the 3D view draws, and the eye stays where the person put it.
  controls.listeners.start()
  controls.listeners.change()
  eye.position.set(9, 9, 9)
  t.resize()
  assert.equal(eye.position.x, 9)
})

test("a hidden canvas does not draw; the end stops the scene", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  const renders = t.three.log.renders.length
  t.canvasBox.clientWidth = 0
  t.resize()
  t.flush()
  assert.equal(t.three.log.renders.length, renders)
  t.hook.destroyed()
  assert.equal(t.three.log.disposed, true)
  assert.equal(t.three.log.disconnected, true)
  assert.equal(t.rootEl.listeners.keydown, undefined)
  assert.deepEqual(t.docListeners, {})
})

test("the stage of an item gets the box of the item, and the scene hides it", async () => {
  const t = setup()
  const ask = (id, away = true) => {
    const detail = {id, away, rect: null}
    t.docListeners["stage:item"]({detail})
    return detail.rect
  }
  const shows = (id) => t.hook.three.group.children.find((g) => g.userData.id === id).visible
  t.hook.mounted()
  // A page that opens with the stage of an item: the picture is not there
  // yet. Its first draw does not show the item.
  assert.equal(ask("i1"), null)
  await t.hook.ready
  t.flush()
  assert.equal(shows("i1"), false)
  // The fridge: 30 by 20 in after its turn, with its corner at (10, 10) in.
  // The fake camera puts a point at x / 10 and -z / 10 of a canvas of 100
  // by 200 px.
  const {cx, cy} = facts.frame
  const box = ask("i1")
  near(box.left, (((10 * INCH - cx) / 10 + 1) / 2) * 100)
  near(box.top, ((1 + (10 * INCH - cy) / 10) / 2) * 200)
  near(box.width, 30 * INCH * 5)
  near(box.height, 20 * INCH * 10)
  // The stage closes: the scene shows the item again.
  ask("i1", false)
  t.flush()
  assert.equal(shows("i1"), true)
  // No box: an item behind the camera, an item of a level that hides, an
  // item that is not there, and an item out of the picture.
  t.three.setBehind(true)
  assert.equal(ask("i1"), null)
  t.three.setBehind(false)
  assert.equal(ask("i2"), null)
  assert.equal(ask("i9"), null)
  t.change("data-scene", JSON.stringify({...facts, frame: {cx: 100, cy: 2}}))
  assert.equal(ask("i1"), null)
})

test("a new scene builds again; the chosen item or room has a frame", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const {group, highlight} = t.hook.three
  // The same scene: only a draw.
  const before = group.children[0]
  t.change("data-scene", t.attrs["data-scene"])
  assert.equal(group.children[0], before)
  t.change("data-scene", JSON.stringify({...facts, items: facts.items.slice(0, 1)}))
  assert.equal(group.children.length, 1)
  assert.ok(t.three.log.disposedGeometry > 0)
  // The chosen item: a frame round it from above, and a box in 3D.
  t.change("data-item", "i1")
  t.flush()
  assert.equal(highlight.visible, false)
  const frame = labels(t).find((l) => /border-dashed/.test(l.className))
  assert.match(frame.className, /rounded/)
  click(t, t.buttons[1])
  t.flush()
  assert.equal(highlight.visible, true)
  assert.equal(highlight.on, group.children[0])
  // The chosen room, with no chosen item.
  t.change("data-item", null)
  t.change("data-room", "kitchen")
  t.flush()
  assert.equal(highlight.on, t.hook.three.world.children[2])
  click(t, t.buttons[0])
  t.flush()
  const room = labels(t).find((l) => /border-dashed/.test(l.className))
  assert.doesNotMatch(room.className, /rounded/)
  assert.equal(room.style.width, `${100 * INCH * 18}px`)
  // A chosen room of a level that does not show has no frame.
  click(t, t.buttons.find((b) => b.dataset.level === "roof"))
  t.flush()
  assert.equal(labels(t).filter((l) => /border-dashed/.test(l.className)).length, 0)
})

test("a new choice shows its level: a room of the list, an item, and a page that opens with a choice", async () => {
  const t = setup()
  const levels = () => t.buttons.filter((b) => b.dataset.level).map((b) => b.attrs["aria-pressed"])
  const frames = () => labels(t).filter((l) => /border-dashed/.test(l.className)).length
  t.hook.mounted()
  await t.hook.ready
  // The room of the roof: the roof comes, with no cut, and the room has its
  // frame.
  t.change("data-room", "top")
  t.flush()
  assert.equal(t.hook.level, "roof")
  assert.deepEqual(levels(), ["false", "true"])
  assert.equal(t.hook.three.cut.constant, 1000)
  assert.equal(frames(), 1)
  // The person goes to floor 1: a change that is not a new choice keeps it.
  click(t, t.buttons.find((b) => b.dataset.level === "ground"))
  t.change("data-states", '{"i1":"on"}')
  assert.equal(t.hook.level, "ground")
  // An item on the roof, and its move to floor 1 from its panel. Then the
  // item closes, and the level of the chosen room comes back.
  t.change("data-item", "i2")
  assert.equal(t.hook.level, "roof")
  t.change("data-scene", JSON.stringify({...facts, items: facts.items.map((i) => (i.id === "i2" ? {...i, level: "ground"} : i))}))
  assert.equal(t.hook.level, "ground")
  t.change("data-item", null)
  assert.equal(t.hook.level, "ground")
  // The room of the roof is not a new choice. So the level that the person
  // chose comes back when the item closes. The next one starts on the roof.
  click(t, t.buttons.find((b) => b.dataset.level === "roof"))
  t.change("data-item", "i1")
  assert.equal(t.hook.level, "ground")
  t.change("data-item", null)
  assert.equal(t.hook.level, "roof")
  // An item of a different room, with its room: the room keeps its level.
  t.change("data-item", "i1")
  t.change("data-room", "top")
  // With no choice, the level stays.
  t.change("data-item", null)
  t.change("data-room", null)
  assert.equal(t.hook.level, "roof")
  // In 3D, the roof shows the levels under it: a room of floor 1 keeps it.
  click(t, t.buttons.find((b) => b.dataset.view === "3d"))
  t.change("data-room", "kitchen")
  assert.equal(t.hook.level, "roof")
  // An item of the roof opens and closes: then the room is the choice again.
  t.change("data-item", "i1")
  t.change("data-item", null)
  assert.equal(t.hook.level, "roof")
  // The view from above shows the level of the choice.
  click(t, t.buttons.find((b) => b.dataset.view === "top"))
  assert.equal(t.hook.level, "ground")
  assert.deepEqual(levels(), ["true", "false"])
  // A choice that goes away, or a level of the person, ends this.
  const last = (step) => {
    click(t, t.buttons.find((b) => b.dataset.level === "roof"))
    click(t, t.buttons.find((b) => b.dataset.view === "3d"))
    t.change("data-room", null)
    t.change("data-room", "kitchen")
    step()
    click(t, t.buttons.find((b) => b.dataset.view === "top"))
    return t.hook.level
  }
  assert.equal(last(() => {}), "ground")
  assert.equal(last(() => t.change("data-room", null)), "roof")
  assert.equal(last(() => click(t, t.buttons.find((b) => b.dataset.level === "roof"))), "roof")
  // From floor 1 in 3D, a room of the roof brings the roof.
  click(t, t.buttons.find((b) => b.dataset.view === "3d"))
  click(t, t.buttons.find((b) => b.dataset.level === "ground"))
  t.change("data-room", "top")
  assert.equal(t.hook.level, "roof")

  // A page that opens with a chosen room starts on its level.
  const link = setup()
  link.attrs["data-room"] = "top"
  link.hook.mounted()
  await link.hook.ready
  assert.equal(link.hook.level, "roof")
  assert.deepEqual(link.buttons.filter((b) => b.dataset.level).map((b) => b.attrs["aria-pressed"]), ["false", "true"])
})

test("the button Names: the names of the rooms and the items, kept on the device", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  // Off: only the chosen room has its name.
  t.change("data-room", "kitchen")
  t.flush()
  assert.deepEqual(labels(t).filter((l) => !/border-dashed/.test(l.className)).map((l) => l.textContent), ["Kitchen", "Lamp"])
  // On: all the rooms of the level, as wide as their rooms at most, and the
  // items with an id and a name.
  click(t, t.buttons.at(-1))
  assert.equal(t.storage["diy:scene-names"], "on")
  assert.equal(t.buttons.at(-1).attrs["aria-pressed"], "true")
  t.flush()
  const names = labels(t).filter((l) => !/border-dashed/.test(l.className))
  assert.deepEqual(names.map((l) => l.textContent), ["Kitchen", "Yard", "Fridge", "Lamp"])
  assert.equal(names[0].style.maxWidth, `${Math.abs(100 * INCH) * 18 - 4}px`)
  assert.match(names[2].className, /text-\[10px\]/)
  assert.equal(names[2].style.maxWidth, "90px")
  // Off again.
  click(t, t.buttons.at(-1))
  assert.equal(t.storage["diy:scene-names"], "off")
  // The device keeps the choice for the next page.
  const t2 = setup(facts, {storage: {"diy:scene-names": "on"}})
  t2.hook.mounted()
  assert.equal(t2.hook.names, true)
  assert.equal(t2.buttons.at(-1).attrs["aria-pressed"], "true")
  // A browser that refuses the storage: the names start off, and a tap
  // still works.
  const t3 = setup(facts, {storage: null})
  t3.hook.mounted()
  assert.equal(t3.hook.names, false)
  click(t3, t3.buttons.at(-1))
  assert.equal(t3.hook.names, true)
})

test("a name that would cover a name already there does not show", async () => {
  // Two items at the same place: only the first has its name.
  const twins = {...facts, items: [...facts.items, {...facts.items[0], id: "i9", name: "Freezer"}]}
  const t = setup(twins, {storage: {"diy:scene-names": "on"}})
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  const names = labels(t).map((l) => l.textContent)
  assert.ok(names.includes("Fridge"))
  assert.ok(!names.includes("Freezer"))
})

test("the hub has its pill, and a device of Home Assistant its state", async () => {
  const hubFacts = {...facts, items: facts.items.map((i) => (i.id === "i2" ? {...i, level: "ground", room: "kitchen"} : i))}
  const t = setup(hubFacts)
  t.hook.mounted()
  await t.hook.ready
  t.change("data-states", JSON.stringify({i1: "on", i2: "off"}))
  t.flush()
  const hub = labels(t).find((l) => l.dataset.hub)
  assert.equal(hub.dataset.hub, "i2")
  assert.match(hub.innerHTML, /i-ha-light/)
  // A planned hub has a pale pill.
  assert.deepEqual(hub.classList.list, ["opacity-50"])
  const dots = labels(t).filter((l) => l.dataset.ha)
  assert.deepEqual(dots.map((d) => d.dataset.ha), ["on", "off"])
  assert.match(dots[0].className, /bg-amber-400/)
  assert.match(dots[1].className, /bg-gray-500/)
  t.change("data-states", JSON.stringify({i1: "unavailable"}))
  t.flush()
  assert.match(labels(t).find((l) => l.dataset.ha).className, /border-dashed/)
  // With no states, no dots.
  t.attrs["data-states"] = null
  t.change("data-room", null)
  t.flush()
  assert.equal(labels(t).filter((l) => l.dataset.ha).length, 0)
  // A hub that is not planned.
  const t2 = setup({...hubFacts, items: hubFacts.items.map((i) => ({...i, planned: false}))})
  t2.hook.mounted()
  await t2.hook.ready
  t2.flush()
  assert.deepEqual(labels(t2).find((l) => l.dataset.hub).classList.list, [])
})

test("the arrow keys move an item or a room of the list, as the view from above", async () => {
  const t = setup()
  t.hook.mounted()
  const key = (target, k, shift = false) => {
    const e = {key: k, shiftKey: shift, target, prevented: false, preventDefault() { this.prevented = true }}
    t.rootEl.listeners.keydown(e)
    return e
  }
  const item = {closest: () => ({getAttribute: (k) => (k === "data-nudge" ? "i1" : null)})}
  const room = {closest: () => ({getAttribute: (k) => (k === "data-nudge" ? null : "kitchen")})}
  // Before the view from above has a size: nothing.
  assert.equal(key(item, "ArrowRight").prevented, false)
  await t.hook.ready
  assert.equal(key(item, "ArrowRight").prevented, true)
  key(room, "ArrowUp", true)
  assert.equal(key(item, "Enter").prevented, false)
  assert.equal(key({closest: () => null}, "ArrowRight").prevented, false)
  assert.equal(key({}, "ArrowRight").prevented, false)
  assert.deepEqual(t.pushed, [["nudge_item", {id: "i1", dx: 6, dy: 0}], ["nudge_room", {id: "kitchen", dx: 0, dy: -24}]])
})

// A tap that hits no item takes the item with its center nearest to the
// tap, NEAR pixels at most. In the fake, the center of the fridge (25, 20
// in, after its turn) is at 43, 85 on the screen, and the lamp of Home
// Assistant (75, 45 in) at 49.5, 91.4.
test("the buttons of the levels follow the house; a level that goes away shows floor 1", async () => {
  const t = setup()
  const names = () => t.buttons.filter((b) => b.dataset.level).map((b) => [b.dataset.level, b.attrs["aria-pressed"]])
  t.hook.mounted()
  await t.hook.ready
  t.change("data-room", "top")
  t.flush()
  assert.deepEqual(names(), [["ground", "false"], ["roof", "true"]])
  // The person removes the roof: the room is no choice now.
  const ground = (list) => list.filter((one) => one.level === "ground")
  const flat = {...facts, levels: facts.levels.slice(0, 1), rooms: ground(facts.rooms), items: ground(facts.items)}
  t.change("data-scene", JSON.stringify(flat))
  t.flush()
  t.change("data-room", null)
  assert.equal(t.hook.level, "ground")
  assert.deepEqual(names(), [["ground", "true"]])
  assert.equal(t.hook.three.cut.constant, 1.5)
  // The house gets it again: the new button has its name, and it works.
  t.change("data-scene", JSON.stringify(facts))
  assert.deepEqual(names(), [["ground", "true"], ["roof", "false"]])
  const roof = t.buttons.find((b) => b.dataset.level === "roof")
  assert.equal(roof.textContent, "Roof")
  click(t, roof)
  assert.equal(t.hook.level, "roof")
  // In 3D on the roof, a room of floor 1 is the choice. Then the levels
  // change: the view from above has no old level to go to.
  click(t, t.buttons.find((b) => b.dataset.view === "3d"))
  t.change("data-room", null)
  t.change("data-room", "kitchen")
  const top = {...facts, level: "roof", levels: facts.levels.slice(1), rooms: facts.rooms.slice(2), items: [facts.items[1]]}
  t.change("data-scene", JSON.stringify(top))
  click(t, t.buttons.find((b) => b.dataset.view === "top"))
  assert.equal(t.hook.level, "roof")
})

test("a tap near a small item takes the item", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.three.setHit(null)
  t.three.setFloor(null)
  const tap = (x, y) => { pointer(t, "pointerdown", x, y); pointer(t, "pointerup", x, y) }
  tap(45, 85)
  assert.deepEqual(t.pushed, [["open_item", {id: "i1"}]])
  // Two items near the tap: the nearest.
  t.pushed.length = 0
  tap(50, 92)
  assert.deepEqual(t.pushed, [["ha_add_device", {id: "d1"}]])
  // Far from each item: nothing.
  t.pushed.length = 0
  tap(95, 10)
  assert.deepEqual(t.pushed, [])
})

// The screen point of a point of the plan (inches) in the fake: the canvas
// of the renderer is 100 by 200, and the floor is under it.
test("from above: a drag of an item sends its new center and its room; a drop out of the rooms keeps its room", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.three.setHit(part(t, "i1"))
  t.three.setFloor({x: 0, z: 0})
  pointer(t, "pointerdown", 10, 10)
  // A small move is not a drag yet.
  pointer(t, "pointermove", 12, 12)
  assert.equal(t.hook.three.group.children[0].position.x, 0)
  t.three.setFloor({x: 10 * INCH, z: 20 * INCH})
  pointer(t, "pointermove", 40, 10)
  // Its back corner goes on the grid of 3 inches: from 10, 10 to 21, 30.
  near(t.hook.three.group.children[0].position.x, 11 * INCH)
  near(t.hook.three.group.children[0].position.z, 20 * INCH)
  // A move with no floor under the pointer changes nothing.
  t.three.setFloor(null)
  pointer(t, "pointermove", 50, 10)
  near(t.hook.three.group.children[0].position.x, 11 * INCH)
  pointer(t, "pointerup", 40, 10)
  // The fridge is 30 by 20 after its turn: its center was at 25, 20.
  assert.deepEqual(t.pushed, [["place_item", {id: "i1", room: "kitchen", x: 36, y: 40}]])
  // Out of the rooms: the room of the item stays. Its corner goes on the
  // grid: 10 in gives 9 in.
  t.pushed.length = 0
  t.three.setHit(part(t, "i1"))
  t.three.setFloor({x: 0, z: 0})
  pointer(t, "pointerdown", 10, 10)
  t.three.setFloor({x: 1000 * INCH, z: 0})
  pointer(t, "pointermove", 90, 10)
  pointer(t, "pointerup", 90, 10)
  assert.deepEqual(t.pushed, [["place_item", {id: "i1", room: "kitchen", x: 1026, y: 19}]])
  // A pick looks only at the items that show and have an id: the fridge
  // and the ghost. Not at the furniture, and not at the item of the roof.
  assert.equal(t.three.log.picked.length, 2)
})

test("from above: a drag of the chosen room moves it on the grid, with its items", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.change("data-room", "kitchen")
  t.three.setHit(null)
  // The floor of the kitchen, 2 m from the middle of the scene.
  t.three.setFloor({x: -1.5, z: -1.5})
  pointer(t, "pointerdown", 10, 10)
  t.three.setFloor({x: -1.5 + 20 * INCH, z: -1.5 + 4 * INCH})
  pointer(t, "pointermove", 40, 20)
  // The walls and the items of the kitchen move together, on the grid of
  // 6 inches: 20 in gives 18 in.
  near(t.hook.three.world.children[2].position.x, 18 * INCH)
  near(t.hook.three.group.children[0].position.x, 18 * INCH)
  pointer(t, "pointerup", 40, 20)
  assert.deepEqual(t.pushed, [["move_room", {id: "kitchen", dx: 18, dy: 6}]])
  // The yard does not move: a drag there is a tap that goes too far.
  t.pushed.length = 0
  t.change("data-room", "yard")
  t.three.setFloor({x: -1.5, z: 2.5 - 2 + 100 * INCH})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointermove", 40, 10)
  pointer(t, "pointerup", 40, 10)
  assert.deepEqual(t.pushed, [])
  // A down with no floor under it: no drag, and a tap chooses nothing.
  t.three.setFloor(null)
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.deepEqual(t.pushed, [])
})

test("a tap on an item opens it, a tap on a ghost adds its item, and a tap on a floor chooses its room", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  assert.equal(t.hook.three.renderer.domElement.style.touchAction, "none")
  pointer(t, "pointerup", 0, 0)
  // A tap on a part of a part of an item: the item opens.
  const inner = new t.three.Obj()
  part(t, "i1").add(inner)
  t.three.setHit(inner)
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 11, 11)
  t.three.setHit(part(t, "d1"))
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  t.three.setHit(null)
  t.three.setFloor({x: -1.5, z: -1.5})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  // A floor with no room: nothing.
  t.three.setFloor({x: 50, z: 50})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.deepEqual(t.pushed, [["open_item", {id: "i1"}], ["ha_add_device", {id: "d1"}], ["select_room", {id: "kitchen"}]])
  // A ghost does not move.
  t.pushed.length = 0
  t.three.setHit(part(t, "d1"))
  t.three.setFloor({x: 0, z: 0})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointermove", 50, 10)
  pointer(t, "pointerup", 50, 10)
  assert.deepEqual(t.pushed, [])
})

test("from above, a tap on a floor does not take the item of the level under it", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const picked = () => t.three.log.picked.map((g) => g.userData.id)
  const tap = (x, y) => { pointer(t, "pointerdown", x, y); pointer(t, "pointerup", x, y) }
  // A tap in the kitchen, near the ghost. The room of the roof is over it.
  t.three.setFloor({x: 25 * INCH - 2, z: 20 * INCH - 2})
  tap(55, 103)
  assert.deepEqual(picked(), ["i1", "d1"])
  assert.deepEqual(t.pushed, [["ha_add_device", {id: "d1"}]])
  t.pushed.length = 0
  click(t, t.buttons.find((b) => b.dataset.level === "roof"))
  tap(55, 103)
  assert.deepEqual(picked(), ["i2"])
  assert.deepEqual(t.pushed, [["select_room", {id: "top"}]])
  // In a room of the roof, a tap near an item of the yard does not take it.
  const yard = {...facts.items[0], room: "yard", x: 10, y: 85, w: 10, d: 10}
  t.change("data-scene", JSON.stringify({...facts, items: [yard]}))
  t.pushed.length = 0
  t.three.setFloor({x: 15 * INCH - 2, z: 78 * INCH - 2})
  const near = [(((15 * INCH - 2) / 10 + 1) / 2) * 100, ((1 + (90 * INCH - 2) / 10) / 2) * 200]
  tap(...near)
  assert.deepEqual(t.pushed, [["select_room", {id: "top"}]])
  t.three.setFloor({x: 15 * INCH - 2, z: 84 * INCH - 2})
  t.pushed.length = 0
  tap(...near)
  assert.deepEqual(t.pushed, [["open_item", {id: "i1"}]])
  t.change("data-scene", JSON.stringify(facts))
  // In the yard, no room is over the items of floor 1.
  t.three.setFloor({x: 25 * INCH - 2, z: 100 * INCH - 2})
  tap(95, 195)
  assert.deepEqual(picked(), ["i1", "i2", "d1"])
})

test("in 3D a drag turns the house; a tap opens an item; a tap on a floor chooses nothing; a cancel puts an item back", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  click(t, t.buttons[1])
  t.three.setHit(null)
  t.three.setFloor({x: -1.5, z: -1.5})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointermove", 60, 60)
  pointer(t, "pointerup", 60, 60)
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  t.three.setHit(part(t, "i1"))
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.deepEqual(t.pushed, [["open_item", {id: "i1"}]])
  // A drag that starts on an item turns the house too: the item stays.
  t.pushed.length = 0
  pointer(t, "pointerdown", 10, 10)
  t.three.setFloor({x: 1, z: 1})
  pointer(t, "pointermove", 60, 60)
  assert.equal(t.hook.three.group.children[0].position.x, 0)
  pointer(t, "pointerup", 60, 60)
  assert.deepEqual(t.pushed, [])
  // From above, a cancel puts the item back.
  click(t, t.buttons[0])
  t.three.setFloor({x: 0, z: 0})
  pointer(t, "pointerdown", 10, 10)
  t.three.setFloor({x: 1, z: 0})
  pointer(t, "pointermove", 60, 10)
  t.hook.three.renderer.domElement.listeners.pointercancel()
  assert.equal(t.hook.three.group.children[0].position.x, 0)
  assert.equal(t.hook.drag, null)
  // A cancel with no drag.
  t.hook.three.renderer.domElement.listeners.pointercancel()
})

test("a scene that only shows: no drag, no event; a tap chooses an item or a room and tells its name", async () => {
  const t = setup(facts, {readonly: true})
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  // A finger scrolls the page over the plan; in 3D it turns the house.
  const canvas = t.hook.three.renderer.domElement
  assert.equal(canvas.style.touchAction, "pan-y")
  // A drag of an item moves nothing.
  t.three.setHit(part(t, "i1"))
  t.three.setFloor({x: 0, z: 0})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointermove", 50, 10)
  pointer(t, "pointerup", 50, 10)
  const {x, y, z} = part(t, "i1").parent.position
  assert.deepEqual([x, y, z], [0, 0, 0])
  assert.equal(t.attrs["data-item"], null)
  // A tap on an item chooses it, with the name of its room.
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.equal(t.attrs["data-item"], "i1")
  assert.equal(t.picked.textContent, "Fridge · Kitchen")
  t.flush()
  assert.equal(labels(t).filter((l) => /border-dashed/.test(l.className)).length, 1)
  // A tap on a ghost or on a floor chooses the room under it.
  t.three.setHit(part(t, "d1"))
  t.three.setFloor({x: -1.5, z: -1.5})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.equal(t.attrs["data-item"], null)
  assert.equal(t.attrs["data-room"], "kitchen")
  assert.equal(t.picked.textContent, "Kitchen")
  t.flush()
  assert.ok(labels(t).some((l) => l.textContent === "Kitchen"))
  // A tap with no floor under it, or on nothing, takes the choice away.
  t.three.setHit(null)
  t.three.setFloor(null)
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.equal(t.attrs["data-room"], null)
  assert.equal(t.picked.textContent, "")
  // In 3D, a tap on an item chooses it; a tap on a floor chooses nothing.
  click(t, t.buttons.find((b) => b.dataset.view === "3d"))
  assert.equal(canvas.style.touchAction, "none")
  t.three.setHit(part(t, "i2"))
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.equal(t.attrs["data-item"], "i2")
  assert.equal(t.picked.textContent, "Hub")
  t.three.setHit(null)
  t.three.setFloor({x: -1.5, z: -1.5})
  pointer(t, "pointerdown", 10, 10)
  pointer(t, "pointerup", 10, 10)
  assert.equal(t.attrs["data-room"], null)
  assert.deepEqual(t.pushed, [])
})
