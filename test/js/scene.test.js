// The tests of assets/js/scene.js: the van as one scene, from above and in
// 3D. three.js is a small fake here: the tests check what the hook asks of
// it, not the picture.
import {test} from "node:test"
import assert from "node:assert/strict"
import {
  INCH, FLOOR, BACK, CUT, ROOF, SCRIPTS, TAP, COLORS, OTHER, TARGET, EYE,
  color, lift, bounds, triangles, placement, rotate, toScene, fromScene, zoneAt, extent, center,
  topBox, reach, loader, vanSceneHook,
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

test("the place of an item: its size, its turn and its corner", () => {
  const item = {x: 10, y: 20, w: 20, d: 40, h: 10, turn: 0}
  const place = placement(item, [box], 0.5)
  // The box of 1 by 2 by 3 m gets 20 by 40 by 10 in.
  const far = place([1, 2, 3])
  near(far[0], 30 * INCH), near(far[1], 60 * INCH), near(far[2], 0.5 + 10 * INCH)
  // A flat model keeps its height.
  const flat = placement({...item, turn: 1}, [face], 0)
  near(flat([1, 1, 5])[2], 0)
})

test("the points of the van in the scene, and back", () => {
  const van = {width: 70}
  const [x, y, z] = toScene(van, [35 * INCH, 10 * INCH, 0])
  near(x, 0), near(y, FLOOR), near(z, BACK + 10 * INCH)
  const back = fromScene(van, x, z)
  near(back.x, 35), near(back.y, 10)
})

const facts = {
  van: {id: "v", width: 70, length: 142, height: 77, cab: 36, world: null},
  zones: [
    {id: "bed", place: "bed", plan: {x: 0, y: 0, w: 70, d: 60}},
    {id: "roof", place: "van_roof", plan: {x: 0, y: 0, w: 70, d: 178}},
  ],
  items: [
    {id: "i1", zone: "bed", x: 10, y: 10, w: 20, d: 30, h: 10, turn: 1, z: 0, roof: false, look: "seat"},
    {id: "i2", zone: "roof", x: 0, y: 0, w: 10, d: 10, h: 2, turn: 0, z: 3, roof: true, look: "fan"},
  ],
  looks: {seat: [box], fan: [box, face]},
}

test("the zone under a point, on the floor or on the roof", () => {
  assert.equal(zoneAt(facts, {x: 5, y: 5}, false), "bed")
  assert.equal(zoneAt(facts, {x: 5, y: 100}, false), null)
  assert.equal(zoneAt(facts, {x: 5, y: 100}, true), "roof")
})

test("the extent and the center of an item that moves", () => {
  assert.deepEqual(extent({w: 20, d: 30, turn: 1}), [30, 20])
  assert.deepEqual(extent({w: 20, d: 30, turn: 2}), [20, 30])
  assert.deepEqual(center({x: 10, y: 10, w: 20, d: 30, turn: 0}, 5.4, -2.6), {x: 25, y: 22})
})

test("the box of the view from above: a tall canvas, and a wide one", () => {
  const tall = topBox(facts.van, 360, 640)
  assert.equal(tall.wide, false)
  assert.ok(tall.halfH > tall.halfW)
  const wide = topBox(facts.van, 900, 400)
  assert.equal(wide.wide, true)
  near(wide.halfW / wide.halfH, 900 / 400)
})

test("the 3D view starts farther on a narrow canvas", () => {
  assert.equal(reach(2), 1)
  assert.equal(reach(0.1), 2.2)
  near(reach(1), 1.3)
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

// A small fake of three.js: each object keeps what the hook gives it.
function fakeThree() {
  const log = {renders: [], loads: []}
  const vec = () => ({x: 0, y: 0, z: 0, set(x, y, z) { Object.assign(this, {x, y, z}); return this }})
  class Obj {
    constructor() { this.children = []; this.position = vec(); this.rotation = {x: 0}; this.up = vec(); this.userData = {}; this.visible = true }
    add(...c) { for (const o of c) o.parent = this, this.children.push(o) }
    remove(o) { this.children = this.children.filter((x) => x !== o) }
    traverse(f) { f(this); for (const c of this.children) c.traverse(f) }
  }
  let hit = null
  let floor = {x: 0, z: 0}
  const T = {
    sRGBEncoding: "srgb", DoubleSide: "double",
    WebGLRenderer: class {
      constructor() {
        this.domElement = {style: {}, listeners: {}, addEventListener(t, f) { this.listeners[t] = f }, getBoundingClientRect: () => ({left: 0, top: 0, width: 100, height: 200}), setPointerCapture() {}}
      }
      setPixelRatio(r) { this.ratio = r }
      setSize(w, h) { this.size = [w, h] }
      render(scene, camera) { log.renders.push(camera) }
      dispose() { log.disposed = true }
    },
    Scene: class extends Obj {}, Group: class extends Obj {},
    HemisphereLight: class extends Obj {}, DirectionalLight: class extends Obj {},
    Mesh: class extends Obj { constructor(geometry, material) { super(); Object.assign(this, {geometry, material}) } },
    CircleGeometry: class { dispose() {} }, BoxGeometry: class { dispose() {} },
    BufferGeometry: class { setAttribute(n, a) { this[n] = a } computeVertexNormals() {} dispose() { log.disposedGeometry = (log.disposedGeometry || 0) + 1 } },
    Float32BufferAttribute: class { constructor(a, n) { Object.assign(this, {a, n}) } },
    Color: class { constructor(hex) { this.hex = hex } convertSRGBToLinear() { return this } },
    MeshStandardMaterial: class { constructor(o) { Object.assign(this, o) } },
    OrthographicCamera: class extends Obj { lookAt(...p) { this.at = p } updateProjectionMatrix() {} },
    PerspectiveCamera: class extends Obj { updateProjectionMatrix() {} },
    OrbitControls: class { constructor() { this.target = vec(); this.listeners = {} } addEventListener(t, f) { this.listeners[t] = f } update() { log.updated = true } },
    Plane: class { constructor(n, c) { this.normal = n; this.constant = c } },
    Vector2: class { constructor(x, y) { Object.assign(this, {x, y}) } },
    Vector3: class { constructor(x = 0, y = 0, z = 0) { Object.assign(this, {x, y, z}) } },
    BoxHelper: class extends Obj { setFromObject(o) { this.on = o } },
    Raycaster: class {
      constructor() { this.ray = {intersectPlane: (plane, point) => (floor ? Object.assign(point, floor) : null)} }
      setFromCamera(ndc, camera) { this.ndc = ndc; this.camera = camera }
      intersectObjects() { return hit ? [{object: hit}] : [] }
    },
    GLTFLoader: class { load(url, ok, progress, no) { log.loads.push({url, ok, no}) } },
  }
  return {T, log, Obj, setHit: (o) => (hit = o), setFloor: (f) => (floor = f)}
}

function setup(sceneFacts = facts, three = fakeThree()) {
  const frames = []
  const status = {textContent: ""}
  const canvasBox = {clientWidth: 360, clientHeight: 640, appendChild(el) { this.child = el }}
  const buttons = ["top", "3d"].map((v) => ({dataset: {view: v}, attrs: {}, setAttribute(k, x) { this.attrs[k] = x }}))
    .concat(["inside", "roof"].map((v) => ({dataset: {level: v}, attrs: {}, setAttribute(k, x) { this.attrs[k] = x }})))
  let observed = null
  const win = {
    THREE: three.T,
    devicePixelRatio: 3,
    requestAnimationFrame: (f) => (frames.push(f), frames.length),
    ResizeObserver: class { constructor(f) { observed = f } observe() {} disconnect() { three.log.disconnected = true } },
  }
  const attrs = {"data-scene": JSON.stringify(sceneFacts), "data-item": null}
  const listeners = {}
  const el = {
    ownerDocument: {defaultView: win},
    getAttribute: (k) => attrs[k],
    addEventListener: (t, f) => (listeners[t] = f),
    querySelector: (sel) => (sel === "[data-canvas]" ? canvasBox : status),
    querySelectorAll: (sel) => buttons.filter((b) => (sel.includes("data-view") ? b.dataset.view : b.dataset.level)),
  }
  const pushed = []
  const hook = Object.assign({el, pushEvent: (n, p, cb) => (pushed.push([n, p]), cb && cb())}, vanSceneHook(() => Promise.resolve()))
  const flush = () => { while (frames.length) frames.shift()() }
  return {hook, three, attrs, status, canvasBox, buttons, listeners, pushed, flush, frames, resize: () => observed(), win}
}

const click = (t, b) => t.listeners.click({target: {closest: () => b}})

test("the hook draws the van from above, with its items, at the next frame", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const {renderer, group, top, eye} = t.hook.three
  assert.equal(renderer.ratio, 2)
  assert.equal(t.canvasBox.child, renderer.domElement)
  // Two items: one of the floor, one of the roof.
  assert.equal(group.children.length, 2)
  assert.deepEqual(group.children.map((g) => g.visible), [true, false])
  // One draw for all the changes before the next frame.
  assert.equal(t.frames.length, 1)
  t.flush()
  assert.deepEqual(t.three.log.renders, [top])
  // The view from above looks down, with the front at the top of a tall canvas.
  assert.deepEqual(top.up, {...top.up, x: 0, y: 0, z: 1})
  assert.equal(top.position.y, 20)
  // The 3D view starts from its place, farther on a narrow canvas.
  near(eye.position.y, TARGET[1] + EYE[1] * reach(360 / 640))
  // A van with no model of World has a simple shell.
  assert.ok(t.hook.three.scene.children.some((o) => o.children.length === 4))
})

test("the model of World loads, with the cut of the roof", async () => {
  const t = setup({...facts, van: {...facts.van, world: "/scene/models/van.gltf.json"}})
  t.hook.mounted()
  await t.hook.ready
  assert.match(t.status.textContent, /Loading/)
  const [{url, ok, no}] = t.three.log.loads
  assert.equal(url, "/scene/models/van.gltf.json")
  const model = new t.three.Obj()
  const mesh = new t.three.Obj()
  mesh.isMesh = true
  mesh.material = {}
  model.add(mesh, new t.three.Obj())
  ok({scene: model})
  assert.equal(mesh.material.side, "double")
  assert.deepEqual(mesh.material.clippingPlanes, [t.hook.three.cut])
  assert.equal(t.status.textContent, "")
  no(new Error("no file"))
  assert.match(t.status.textContent, /did not load/)
})

test("three.js that does not load gives a note", async () => {
  const t = setup()
  t.hook.load = null
  Object.assign(t.hook, vanSceneHook(() => Promise.reject(new Error("no"))))
  t.hook.mounted()
  await t.hook.ready
  assert.match(t.status.textContent, /did not load/)
  // With no scene, the buttons, a new scene and the end do nothing else.
  click(t, t.buttons[1])
  t.hook.updated()
  t.hook.destroyed()
  assert.equal(t.hook.three, undefined)
})

test("the buttons: the 3D view, and the roof with its items", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  click(t, null)
  click(t, t.buttons[1])
  assert.equal(t.buttons[1].attrs["aria-pressed"], "true")
  assert.equal(t.buttons[0].attrs["aria-pressed"], "false")
  assert.equal(t.hook.three.controls.enabled, true)
  t.flush()
  assert.equal(t.three.log.renders.at(-1), t.hook.three.eye)
  click(t, t.buttons[3])
  assert.equal(t.hook.three.cut.constant, 100)
  assert.deepEqual(t.hook.three.group.children.map((g) => g.visible), [false, true])
  click(t, t.buttons[2])
  assert.equal(t.hook.three.cut.constant, CUT)
  // A turn of the 3D view draws, and the size no longer moves the eye.
  t.hook.three.controls.listeners.change()
  t.hook.three.controls.listeners.start()
  t.hook.three.eye.position.set(9, 9, 9)
  t.resize()
  assert.equal(t.hook.three.eye.position.x, 9)
})

test("a wide canvas has the front at the right; a hidden canvas does not draw", async () => {
  const t = setup()
  // A browser with no pixel ratio draws one pixel for each pixel.
  delete t.win.devicePixelRatio
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  t.canvasBox.clientWidth = 900
  t.canvasBox.clientHeight = 400
  t.resize()
  assert.equal(t.hook.three.top.up.x, 1)
  assert.equal(t.hook.three.renderer.ratio, 1)
  t.flush()
  t.canvasBox.clientWidth = 0
  t.resize()
  assert.equal(t.frames.length, 0)
})

test("a new scene from the server: the items again, and the chosen item has its box", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  t.attrs["data-item"] = "i1"
  t.attrs["data-scene"] = JSON.stringify({...facts, items: [facts.items[0]]})
  t.hook.updated()
  t.flush()
  assert.equal(t.hook.three.group.children.length, 1)
  assert.ok(t.three.log.disposedGeometry > 0)
  assert.equal(t.hook.three.highlight.visible, true)
  assert.equal(t.hook.three.highlight.on, t.hook.three.group.children[0])
  t.hook.destroyed()
  assert.ok(t.three.log.disposed && t.three.log.disconnected)
})

// A pointer event at a point of the canvas.
const at = (x, y) => ({clientX: x, clientY: y, pointerId: 1, target: {setPointerCapture() {}}})

test("from above: a drag of an item sends its new center and its zone", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  t.flush()
  const canvas = t.hook.three.renderer.domElement
  assert.equal(canvas.style.touchAction, "none")
  const item = t.hook.three.group.children[0]
  // The ray hits a mesh of the item: its group is the item.
  const mesh = item.children[0]
  t.three.setHit(mesh)
  t.three.setFloor({x: 0, z: 0})
  canvas.listeners.pointerdown(at(50, 50))
  // A small move is not a drag yet.
  canvas.listeners.pointermove(at(51, 51))
  assert.equal(item.position.x, 0)
  t.three.setFloor({x: 5 * INCH, z: 10 * INCH})
  canvas.listeners.pointermove(at(80, 90))
  near(item.position.x, 5 * INCH), near(item.position.z, 10 * INCH)
  canvas.listeners.pointerup(at(80, 90))
  // The item is 30 by 20 after its turn: its center was at 25, 20.
  assert.deepEqual(t.pushed, [["place_item", {id: "i1", room: "bed", x: 30, y: 30}]])
})

test("from above: a drop out of the zones keeps the zone of the item", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const canvas = t.hook.three.renderer.domElement
  t.three.setHit(t.hook.three.group.children[0])
  t.three.setFloor({x: 0, z: 0})
  canvas.listeners.pointerdown(at(50, 50))
  t.three.setFloor({x: 0, z: 200 * INCH})
  canvas.listeners.pointermove(at(50, 150))
  // The floor goes away under the pointer: the item stays where it is.
  t.three.setFloor(null)
  canvas.listeners.pointermove(at(50, 160))
  canvas.listeners.pointerup(at(50, 160))
  assert.equal(t.pushed[0][1].room, "bed")
})

test("a tap on an item opens it; a tap on the floor chooses its zone", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const canvas = t.hook.three.renderer.domElement
  t.three.setHit(t.hook.three.group.children[0])
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointerup(at(52, 50))
  assert.deepEqual(t.pushed.at(-1), ["open_item", {id: "i1"}])
  // A tap on the floor of a zone.
  t.three.setHit(null)
  t.three.setFloor({x: 0, z: BACK + 10 * INCH})
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointerup(at(50, 50))
  assert.deepEqual(t.pushed.at(-1), ["select_room", {id: "bed"}])
  // A tap out of the zones, and a long move with no item, do nothing.
  const count = t.pushed.length
  t.three.setFloor({x: 0, z: 100})
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointerup(at(50, 50))
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointermove(at(90, 90))
  canvas.listeners.pointerup(at(90, 90))
  // An up with no down, and a tap where the floor is not under the ray.
  canvas.listeners.pointerup(at(0, 0))
  t.three.setFloor(null)
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointerup(at(50, 50))
  assert.equal(t.pushed.length, count)
})

test("in 3D a drag turns the van; a tap opens an item; a cancel puts an item back", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  const canvas = t.hook.three.renderer.domElement
  click(t, t.buttons[1])
  const item = t.hook.three.group.children[0]
  t.three.setHit(item)
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointermove(at(90, 90))
  assert.equal(item.position.x, 0)
  canvas.listeners.pointerup(at(50, 50))
  assert.deepEqual(t.pushed.at(-1), ["open_item", {id: "i1"}])
  // A tap on the floor in 3D chooses nothing.
  t.three.setHit(null)
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointerup(at(50, 50))
  assert.equal(t.pushed.length, 1)
  // From above, a cancel in the middle of a drag puts the item back.
  click(t, t.buttons[0])
  t.three.setHit(item)
  t.three.setFloor({x: 0, z: 0})
  canvas.listeners.pointerdown(at(50, 50))
  t.three.setFloor({x: 1, z: 1})
  canvas.listeners.pointermove(at(90, 90))
  canvas.listeners.pointercancel()
  assert.equal(item.position.x, 0)
  canvas.listeners.pointercancel()
  canvas.listeners.pointermove(at(90, 90))
  // A down where the floor is not under the ray: no drag of the item.
  t.three.setFloor(null)
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointermove(at(90, 90))
  assert.equal(item.position.x, 0)
})

test("the roof: a pick looks at the roof, and an item of the roof sits on it", async () => {
  const t = setup()
  t.hook.mounted()
  await t.hook.ready
  click(t, t.buttons[3])
  const canvas = t.hook.three.renderer.domElement
  t.three.setHit(null)
  t.three.setFloor({x: 0, z: BACK + 100 * INCH})
  canvas.listeners.pointerdown(at(50, 50))
  canvas.listeners.pointerup(at(50, 50))
  assert.deepEqual(t.pushed.at(-1), ["select_room", {id: "roof"}])
  // The mesh of the item of the roof is over the roof of the van.
  const roofItem = t.hook.three.group.children[1].children[0]
  const ys = roofItem.geometry.position.a.filter((_, i) => i % 3 === 1)
  assert.ok(Math.min(...ys) >= ROOF + 3 * INCH - 1e-9)
})
