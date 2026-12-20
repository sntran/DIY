# Makes priv/static/van-planner/index.html from my van planner (one HTML
# page, as I export it), for the page Van of DIY:
#
#   python3 scripts/van_planner.py PLANNER.html priv/static/van-planner/index.html
#
# The page gets three.js from three/ (a copy of three@0.128.0), not from a
# CDN, and no fonts from Google. In a frame, the page talks with the hook
# VanPlanner (assets/js/van_planner.js). The models of World go in
# priv/static/van-planner/models.

import sys, re
src, dst = sys.argv[1], sys.argv[2]
lines = open(src, encoding='utf8').read().split('\n')
# The export has a first line and a last line of its own.
assert lines[0].startswith('<!doctype html><html><head><meta charset=utf8>')
lines = lines[1:]
while lines and lines[-1].strip() in ('', '</body></html>'):
    lines.pop()
s = '\n'.join(lines) + '\n'
def rep(a, b, n=1):
    global s
    assert s.count(a) == n, (a[:80], s.count(a))
    s = s.replace(a, b)
# No fonts from Google: the page keeps its data on the device.
s = re.sub(r'<link rel="preconnect" href="https://fonts\.googleapis\.com">\n', '', s)
s = re.sub(r'<link href="https://fonts\.googleapis\.com/[^"]*" rel="stylesheet">\n', '', s)
assert 'googleapis' not in s
# three.js from DIY itself, not from a CDN.
rep("const CDN='https://cdn.jsdelivr.net/npm/three@0.128.0/';", "const CDN='three/';")
# A short header: the seats with belts.
i = s.index('<header>'); j = s.index('</header>') + len('</header>')
s = s[:i] + '<header>\n  <div class="count"><div class="big" id="count">12</div><span>seats with belts</span></div>\n</header>' + s[j:]
# The long notes fold away.
i = s.index('<p class="note" id="note3d" hidden>'); j = s.index('</p>', i) + 4
body = s[i + len('<p class="note" id="note3d" hidden>'):j - 4]
s = s[:i] + '<details class="note" id="note3d" hidden><summary>About the 3D view</summary><p>' + body + '</p></details>' + s[j:]
rep('    <div class="card"><h2>Sizes</h2>\n', '    <div class="card"><details><summary><h2 style="display:inline">Sizes and sources</h2></summary>\n')
i = s.index('<details><summary><h2 style="display:inline">Sizes and sources</h2></summary>')
j = s.index('    <div class="card"><h2>Layout data</h2>', i)
k = s.rindex('</div>', i, j)
s = s[:k] + '</details></div>' + s[k + len('</div>'):]
# In DIY the page is in a frame: its plan comes from the build, and goes back to it.
rep("let S={...fromPreset(PRESETS[0]),items:newItems(),parts:[],next:0};\ntry{let saved=JSON.parse(localStorage.getItem(KEY));if(!saved)saved=JSON.parse(localStorage.getItem(OLD_KEY));\n  if(saved&&saved.seats&&PIECES.every(q=>saved.seats[q.id])&&saved.items){const base=newItems();for(const id of ITEM_IDS)if(!saved.items[id])saved.items[id]=base[id];\n    if(!Array.isArray(saved.parts))saved.parts=[];saved.next=Math.max(saved.next||0,...saved.parts.map(p=>parseInt(String(p.id).slice(1))||0));S=saved}}catch(e){}",
"""// In DIY the page is in a frame of the page Van: the plan comes from the build of DIY, and each change goes back to it
// (a message to the page Van). Alone, the page keeps the plan on this device.
const EMBED=window.parent!==window;
const tell=m=>{if(EMBED)window.parent.postMessage(m,location.origin)};
// A stored plan, made whole, or null when it is not a plan.
function fit(saved){if(!(saved&&typeof saved==='object'&&saved.seats&&PIECES.every(q=>saved.seats[q.id])&&saved.items&&typeof saved.items==='object'))return null;
  const base=newItems();for(const id of ITEM_IDS)if(!saved.items[id])saved.items[id]=base[id];
  if(!Array.isArray(saved.parts))saved.parts=[];saved.next=Math.max(saved.next||0,...saved.parts.map(p=>parseInt(String(p.id).slice(1))||0));return saved}
let S={...fromPreset(PRESETS[0]),items:newItems(),parts:[],next:0};
if(!EMBED)try{let saved=JSON.parse(localStorage.getItem(KEY));if(!saved)saved=JSON.parse(localStorage.getItem(OLD_KEY));S=fit(saved)||S}catch(e){}""")
rep("const save=()=>{try{localStorage.setItem(KEY,JSON.stringify(S))}catch(e){}};",
    "const save=()=>{if(EMBED)tell({type:'diy-van-plan',plan:S});else try{localStorage.setItem(KEY,JSON.stringify(S))}catch(e){}};")
rep("setPlanView(planView);update();if(location.hash==='#3d')show('3d');\n}",
"""setPlanView(planView);update();if(location.hash==='#3d')show('3d');
// The page Van gives the plan of its van (null for a van with no plan yet), and it sizes the frame to the page.
window.addEventListener('message',e=>{if(e.origin!==location.origin||e.source!==window.parent)return;const d=e.data;
  if(!d||d.type!=='diy-van-plan')return;S=fit(d.plan)||{...fromPreset(PRESETS[0]),items:newItems(),parts:[],next:0};sel=null;hist=[];update()});
if(EMBED){new ResizeObserver(()=>tell({type:'diy-van-height',h:document.documentElement.scrollHeight})).observe(document.body);tell({type:'diy-van-ready'})}
}""")
open(dst, 'w', encoding='utf8').write(s)
print(len(s))
# Fewer words (the page Van of DIY).
s = open(dst, encoding='utf8').read()
def rep2(a, b):
    global s
    assert s.count(a) == 1, a[:60]
    s = s.replace(a, b)
rep2("Tap a seat, an item or a part to pick it. Drag it to move it, or out of the van to put it back in the inventory. Make a bed or a galley under Build.",
     "Tap a seat, an item or a part, then drag it. Drag it out of the van to take it out.")
rep2("Drag a beam, a bed or a galley up or down to set its height. Drag a seat or an item along the van.",
     "Drag a bed or a galley up or down. Drag a seat or an item along the van.")
# In a frame, the page of DIY shows through.
rep2("body{margin:0;background:var(--bg);", "html.embed body{background:transparent}\nbody{margin:0;background:var(--bg);")
rep2("<body>\n", "<body>\n<script>if(window.parent!==window)document.documentElement.classList.add('embed')</script>\n")
open(dst, 'w', encoding='utf8').write(s)
s = open(dst, encoding='utf8').read()
rep2("html.embed body{background:transparent}\n", "html.embed body{background:transparent}\nhtml.embed .tool{background:transparent}\n")
open(dst, 'w', encoding='utf8').write(s)
# DIY keeps the plan in its build, and its own export has it: no data card in the frame.
s = open(dst, encoding='utf8').read()
rep2('<div class="card"><h2>Layout data</h2>', '<div class="card" id="layoutdata"><h2>Layout data</h2>')
rep2("html.embed .tool{background:transparent}\n", "html.embed .tool{background:transparent}\nhtml.embed #layoutdata{display:none}\n")
open(dst, 'w', encoding='utf8').write(s)
# A link to a source opens in a new tab, not in the frame.
s = open(dst, encoding='utf8').read()
rep2('<meta charset="utf-8">', '<meta charset="utf-8">\n<base target="_blank">')
open(dst, 'w', encoding='utf8').write(s)
