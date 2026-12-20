// The hook VanScene: the van as one scene, drawn by the browser with
// three.js (DIYWeb.VanScene gives the facts of the scene in data-scene).
// It has two views of the same scene:
//
//   - From above: the person places the items. A drag moves an item, and
//     the drop sends "place_item" (the center of the item and its zone).
//     A tap on an item opens it ("open_item"). A tap on the floor chooses
//     the zone under it ("select_room").
//   - 3D: the person turns the van and looks. A tap on an item opens it.
//
// "Inside" cuts the van over the heads of the seats, and shows the items
// of the floor. "Roof" shows the whole van, and the items of
// the roof on it.
//
// The scene draws only after a change (a drag, a turn, a new size): so a
// phone does not draw when nothing moves.
//
// The numbers. The server gives inches on the level of the van: x from
// the side of the sliding door (0) to the side of the driver, y from the
// doors at the back (0) to the front, and z up from the floor. The model
// of World (sntran/World) has meters: X to the side of the driver from the
// middle, Y up from the ground, and Z to the front. Its floor is 0.73 m
// over the ground, and the doors at the back are at Z = -2.91 m on the
// floor (its front axle is at Z = 1.959 m, and the inner face of the doors
// is 4.869 m behind it).

export const INCH = 0.0254
export const FLOOR = 0.73
export const BACK = -2.91
// The cut of the van for "Inside": 58 in over the floor, over the heads
// of the seats of the cab, so the view from above shows the cab too. The
// height of the roof of the model of World, for the items of the roof.
export const CUT = 2.2
export const ROOF = 2.76
// The scripts of three.js 0.128 (priv/static/scene/three).
export const SCRIPTS = ["/scene/three/three.min.js", "/scene/three/GLTFLoader.js", "/scene/three/OrbitControls.js"]
// The 3D view starts from the back corner on the side of the door, a
// little up. A narrow canvas (a phone) starts farther, so the van fits.
export const TARGET = [0, 1, -0.4]
export const EYE = [-3.2, 5.2, -3.4]
export const reach = (aspect) => Math.min(Math.max(1.3 / aspect, 1), 2.2)
// A move of the pointer up to this far (pixels) is a tap, not a drag.
export const TAP = 5

// The colors of the materials of the models (the tops of the faces of
// assets/css/app.css), for a light scene. A class of a face ("i-glass",
// "i-steel-~") has the name of its material in it.
export const COLORS = {
  white: 0xfbfbfc, shade: 0xfff7d6, steel: 0xe5e7eb, gray: 0x9ca3af, dark: 0x50565f,
  wood: 0xd9a873, "light-wood": 0xf0d3a8, blue: 0x93c5fd, red: 0xf87171, cloth: 0xa5b4fc,
  copper: 0xe6a06a, pink: 0xfbcfe8, victron: 0x5fb0ea, orange: 0xffb429, titanium: 0xa7a29c,
  sage: 0xb4c2a6, linen: 0xf6efe2, leaf: 0x7fae63, clay: 0xc98b6b, rug: 0xc7b299,
  glass: 0x8ec5ec, "glass-dark": 0x2b3a52, black: 0x1f2328, screen: 0x1e40af,
  off: 0x9ca3af, shine: 0xffffff, vmetal: 0xb9bec6,
}
export const OTHER = 0xb8bec7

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
        const high = low.map(([px, py]) => [px, py, z + h])
        fan(low, out), fan(high, out), sides(low, high, out)
        material = part[3]
        break
      }
      case "cyl": {
        const [, [x, y, z], r, h] = part
        const low = circle([x, y], r, z)
        const high = circle([x, y], r, z + h)
        fan(low, out), fan(high, out), sides(low, high, out)
        material = part[4]
        break
      }
      case "prism": {
        const [low, high] = prismLoops(part)
        fan(low, out), fan(high, out), sides(low, high, out)
        material = part[part.length - 1]
        break
      }
      case "face":
        fan(part[1], out)
        material = part[3]
        break
      case "hull": {
        const [, loop, w] = part
        const left = loop.map((p) => lift("x", p, 0))
        const right = loop.map((p) => lift("x", p, w))
        fan(left, out), fan(right, out), sides(left, right, out)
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
// (meters) to a point of the van (meters, as the server's inches).
export function placement(item, parts, base) {
  const [[x0, y0, z0], [x1, y1, z1]] = bounds(parts)
  const [w, d, h] = [item.w * INCH, item.d * INCH, item.h * INCH]
  const ratio = (size, extent) => (extent === 0 ? 1 : size / extent)
  const [kx, ky, kz] = [ratio(w, x1 - x0), ratio(d, y1 - y0), ratio(h, z1 - z0)]
  const at = [item.x * INCH, item.y * INCH, base]
  return ([x, y, z]) => {
    const [rx, ry] = rotate([(x - x0) * kx, (y - y0) * ky], item.turn, [w, d])
    return [at[0] + rx, at[1] + ry, at[2] + (z - z0) * kz]
  }
}

// A quarter turn takes the front (y) to the right (x).
export function rotate([x, y], turn, [w, d]) {
  if (turn === 1) return [y, w - x]
  if (turn === 2) return [w - x, d - y]
  if (turn === 3) return [d - y, x]
  return [x, y]
}

// A point of the van (meters, as the server's inches) in the scene.
export const toScene = (van, [x, y, z]) => [x - (van.width * INCH) / 2, FLOOR + z, BACK + y]

// A point of the floor of the scene (X, Z) in inches of the van.
export const fromScene = (van, sx, sz) => ({x: (sx + (van.width * INCH) / 2) / INCH, y: (sz - BACK) / INCH})

// The zone of the floor (or of the roof) under a point in inches, or null.
export function zoneAt(scene, {x, y}, roof) {
  const zone = scene.zones.find(({place, plan: p}) => (place === "van_roof") === roof && x >= p.x && x <= p.x + p.w && y >= p.y && y <= p.y + p.d)
  return zone ? zone.id : null
}

// The extent of an item on the floor after its turn (inches).
export const extent = (item) => (item.turn % 2 === 1 ? [item.d, item.w] : [item.w, item.d])

// The center of an item that moves by (dx, dy) inches on the floor.
export function center(item, dx, dy) {
  const [ew, ed] = extent(item)
  return {x: Math.round(item.x + ew / 2 + dx), y: Math.round(item.y + ed / 2 + dy)}
}

// The box of a top view (meters of the scene) for a canvas: the van and a
// margin, with the front at the top of a tall canvas, or at the right of a
// wide one.
export function topBox(van, w, h) {
  const along = [BACK - 0.6, BACK + (van.length + van.cab) * INCH + 1.6]
  const across = (van.width * INCH) / 2 + 0.5
  const wide = w > h
  const [spanW, spanH] = wide ? [along[1] - along[0], 2 * across] : [2 * across, along[1] - along[0]]
  const scale = Math.min(w / spanW, h / spanH)
  return {wide, middle: (along[0] + along[1]) / 2, halfW: w / scale / 2, halfH: h / scale / 2}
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
export function vanSceneHook(load) {
  return {
    mounted() {
      this.win = this.el.ownerDocument.defaultView
      this.view = "top"
      this.level = "inside"
      this.facts = JSON.parse(this.el.getAttribute("data-scene"))
      this.el.addEventListener("click", (e) => this.button(e))
      this.ready = load().then(() => this.start(this.win.THREE), (error) => this.fail(error))
    },

    updated() {
      this.facts = JSON.parse(this.el.getAttribute("data-scene"))
      if (this.three) this.items(), this.draw()
    },

    destroyed() {
      if (this.three) this.three.renderer.dispose(), this.three.observer.disconnect()
    },

    fail(error) {
      const status = this.el.querySelector("[data-status]")
      status.textContent = "The picture of the van did not load. Load the page again."
      this.error = error
    },

    // A button of the view (data-view) or of the level (data-level).
    button(e) {
      const b = e.target.closest("button[data-view], button[data-level]")
      if (!b) return
      if (b.dataset.view) this.view = b.dataset.view
      if (b.dataset.level) this.level = b.dataset.level
      for (const x of this.el.querySelectorAll("button[data-view]")) x.setAttribute("aria-pressed", String(x.dataset.view === this.view))
      for (const x of this.el.querySelectorAll("button[data-level]")) x.setAttribute("aria-pressed", String(x.dataset.level === this.level))
      if (this.three) this.show()
    },

    start(T) {
      const box = this.el.querySelector("[data-canvas]")
      const renderer = new T.WebGLRenderer({antialias: true, alpha: true})
      renderer.setPixelRatio(Math.min(this.win.devicePixelRatio || 1, 2))
      renderer.outputEncoding = T.sRGBEncoding
      renderer.localClippingEnabled = true
      renderer.domElement.style.display = "block"
      box.appendChild(renderer.domElement)
      const scene = new T.Scene()
      scene.add(new T.HemisphereLight(0xffffff, 0x3a4048, 0.85))
      const sun = new T.DirectionalLight(0xffffff, 0.9)
      sun.position.set(-3, 8, -2)
      scene.add(sun)
      const ground = new T.Mesh(new T.CircleGeometry(12, 48), this.material(T, 0xb4bbc4))
      ground.rotation.x = -Math.PI / 2
      scene.add(ground)
      const top = new T.OrthographicCamera(-1, 1, 1, -1, 0.1, 50)
      const eye = new T.PerspectiveCamera(38, 1, 0.05, 100)
      const controls = new T.OrbitControls(eye, renderer.domElement)
      controls.target.set(...TARGET)
      controls.maxPolarAngle = Math.PI * 0.49
      controls.minDistance = 2
      controls.maxDistance = 14
      controls.addEventListener("change", () => this.draw())
      controls.addEventListener("start", () => (this.turned = true))
      const cut = new T.Plane(new T.Vector3(0, -1, 0), CUT)
      const group = new T.Group()
      scene.add(group)
      const highlight = new T.BoxHelper(undefined, 0xff6a13)
      scene.add(highlight)
      const observer = new this.win.ResizeObserver(() => this.size())
      observer.observe(box)
      this.three = {T, box, renderer, scene, top, eye, controls, cut, group, highlight, observer, colors: {}}
      this.shell()
      this.items()
      this.listen()
      this.show()
    },

    material(T, hex) {
      return new T.MeshStandardMaterial({
        color: new T.Color(hex).convertSRGBToLinear(),
        roughness: 0.75,
        side: T.DoubleSide,
        flatShading: true,
      })
    },

    // The body of the van: the model of World, or a simple shell.
    shell() {
      const {T, scene, cut} = this.three
      const van = this.facts.van
      const status = this.el.querySelector("[data-status]")
      if (!van.world) return scene.add(this.simple(T, van))
      status.textContent = "Loading the 3D model of the van…"
      new T.GLTFLoader().load(
        van.world,
        (gltf) => {
          gltf.scene.traverse((o) => {
            if (o.isMesh) o.material.side = T.DoubleSide, o.material.clippingPlanes = [cut]
          })
          scene.add(gltf.scene)
          status.textContent = ""
          this.draw()
        },
        undefined,
        (error) => this.fail(error),
      )
    },

    // A shell for a van with no model: its floor, and low walls round it.
    simple(T, van) {
      const g = new T.Group()
      const [w, l] = [van.width * INCH, (van.length + van.cab) * INCH]
      const part = (sw, sh, sd, x, y, z) => {
        const m = new T.Mesh(new T.BoxGeometry(sw, sh, sd), this.material(T, COLORS.white))
        m.position.set(x, y, z)
        g.add(m)
      }
      part(w, 0.04, l, 0, FLOOR - 0.02, BACK + l / 2)
      part(0.04, 0.3, l, -w / 2, FLOOR + 0.15, BACK + l / 2)
      part(0.04, 0.3, l, w / 2, FLOOR + 0.15, BACK + l / 2)
      part(w, 0.3, 0.04, 0, FLOOR + 0.15, BACK)
      return g
    },

    // The items: a mesh for each material of its model, at its place.
    items() {
      const {T, group} = this.three
      for (const child of [...group.children]) group.remove(child), child.traverse((o) => o.geometry && o.geometry.dispose())
      const van = this.facts.van
      for (const item of this.facts.items) {
        const parts = this.facts.looks[item.look]
        const base = (item.roof ? ROOF - FLOOR : 0) + item.z * INCH
        const place = placement(item, parts, base)
        const g = new T.Group()
        g.userData = {id: item.id, item}
        for (const {material, points: corners} of triangles(parts)) {
          const out = []
          for (let i = 0; i < corners.length; i += 3) out.push(...toScene(van, place(corners.slice(i, i + 3))))
          const geometry = new T.BufferGeometry()
          geometry.setAttribute("position", new T.Float32BufferAttribute(out, 3))
          geometry.computeVertexNormals()
          g.add(new T.Mesh(geometry, this.color(color(material))))
        }
        group.add(g)
      }
      this.show()
    },

    color(hex) {
      const {T, colors} = this.three
      colors[hex] = colors[hex] || this.material(T, hex)
      return colors[hex]
    },

    // The view and the level: the camera, the cut of the roof, and the
    // items of the level.
    show() {
      const {group, cut, controls} = this.three
      const roof = this.level === "roof"
      cut.constant = roof ? 100 : CUT
      for (const g of group.children) g.visible = g.userData.item.roof === roof
      controls.enabled = this.view === "3d"
      this.size()
    },

    size() {
      const {box, renderer, top, eye} = this.three
      const [w, h] = [box.clientWidth, box.clientHeight]
      if (!w || !h) return
      renderer.setSize(w, h)
      eye.aspect = w / h
      eye.updateProjectionMatrix()
      if (!this.turned) eye.position.set(...EYE.map((v, i) => TARGET[i] + v * reach(w / h))), this.three.controls.update()
      const b = topBox(this.facts.van, w, h)
      Object.assign(top, {left: -b.halfW, right: b.halfW, top: b.halfH, bottom: -b.halfH})
      top.position.set(0, 20, b.middle)
      top.up.set(b.wide ? 1 : 0, 0, b.wide ? 0 : 1)
      top.lookAt(0, 0, b.middle)
      top.updateProjectionMatrix()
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
      const {renderer, scene, highlight, group} = this.three
      const chosen = group.children.find((g) => g.userData.id === this.el.getAttribute("data-item"))
      highlight.visible = Boolean(chosen && chosen.visible)
      if (highlight.visible) highlight.setFromObject(chosen)
      renderer.render(scene, this.camera())
    },

    // The pointer: a drag of an item from above, or a tap.
    listen() {
      const canvas = this.three.renderer.domElement
      canvas.style.touchAction = "none"
      canvas.addEventListener("pointerdown", (e) => this.down(e))
      canvas.addEventListener("pointermove", (e) => this.move(e))
      canvas.addEventListener("pointerup", (e) => this.up(e))
      canvas.addEventListener("pointercancel", () => this.cancel())
    },

    // The point of the floor under the pointer (X, Z of the scene), and the
    // item under it.
    pick(e) {
      const {T, renderer, group} = this.three
      const r = renderer.domElement.getBoundingClientRect()
      const ndc = new T.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1)
      const ray = new T.Raycaster()
      ray.setFromCamera(ndc, this.camera())
      const hit = ray.intersectObjects(group.children.filter((g) => g.visible), true)[0]
      const plane = new T.Plane(new T.Vector3(0, 1, 0), -(this.level === "roof" ? ROOF : FLOOR))
      const point = new T.Vector3()
      const floor = ray.ray.intersectPlane(plane, point)
      let g = hit && hit.object
      while (g && !g.userData.id) g = g.parent
      return {item: g || null, floor: floor && {x: point.x, z: point.z}}
    },

    down(e) {
      const {item, floor} = this.pick(e)
      this.drag = {sx: e.clientX, sy: e.clientY, item, floor, moved: false}
      if (item && this.view === "top") e.target.setPointerCapture(e.pointerId)
    },

    move(e) {
      const drag = this.drag
      if (!drag || !drag.item || this.view !== "top" || !drag.floor) return
      if (!drag.moved && Math.hypot(e.clientX - drag.sx, e.clientY - drag.sy) <= TAP) return
      drag.moved = true
      const {floor} = this.pick(e)
      if (!floor) return
      drag.item.position.set(floor.x - drag.floor.x, 0, floor.z - drag.floor.z)
      this.draw()
    },

    up(e) {
      const drag = this.drag
      this.drag = null
      if (!drag) return
      const van = this.facts.van
      if (drag.item && drag.moved) {
        const item = drag.item.userData.item
        const p = drag.item.position
        const at = center(item, p.x / INCH, p.z / INCH)
        const room = zoneAt(this.facts, at, item.roof) || item.zone
        return this.pushEvent("place_item", {id: item.id, room, ...at}, () => this.items())
      }
      if (Math.hypot(e.clientX - drag.sx, e.clientY - drag.sy) > TAP) return
      if (drag.item) return this.pushEvent("open_item", {id: drag.item.userData.id})
      if (this.view === "top" && drag.floor) {
        const zone = zoneAt(this.facts, fromScene(van, drag.floor.x, drag.floor.z), this.level === "roof")
        if (zone) this.pushEvent("select_room", {id: zone})
      }
    },

    cancel() {
      if (this.drag && this.drag.item) this.drag.item.position.set(0, 0, 0), this.draw()
      this.drag = null
    },
  }
}
