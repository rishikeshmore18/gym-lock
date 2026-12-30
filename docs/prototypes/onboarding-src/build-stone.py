"""Builds ob_stone.html for the app from the approved prototype's parts.

    python3 build-stone.py PROTOTYPE_DIR OUTPUT.html

PROTOTYPE_DIR holds index.html, gl3.js, stone3d.js, cinzel.woff2 and stone/*.webp.
"""
import base64, json, pathlib, re, sys

src, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
here = pathlib.Path(__file__).parent
b64 = lambda p: base64.b64encode(p.read_bytes()).decode()

page = (src / "index.html").read_text()
start = page.index("const stoneWords=")
words = page[start:page.index("const PLAN=()=>", start)]

gl = (src / "gl3.js").read_text()
# In the app there is no server: the shape and the textures travel inside the page.
gl, n1 = re.subn(r'new Promise\(\((\w+),(\w+)\)=>\{let (\w+)=document\.createElement\("script"\);\3\.src=La\+"stone3d\.js".*?document\.head\.append\(\3\)\}\)', "Promise.resolve(window.STONE)", gl)
gl, n2 = re.subn(r"eg\.load\(La\+i,", "eg.load(window.STONE_TEX[i],", gl)
assert n1 == 1 and n2 == 1, (n1, n2)

tex = {f"stone/{k}.webp": "data:image/webp;base64," + b64(src / "stone" / f"{k}.webp") for k in ["sL", "sR", "sT", "crack", "glow"]}
safe = lambda s: s.replace("</script", "<\\/script")
html = (here / "stone.src.html").read_text()
for key, value in {"CINZEL": b64(src / "cinzel.woff2"), "TEX": json.dumps(tex), "STONE3D": safe((src / "stone3d.js").read_text()), "GL3": safe(gl), "WORDS": words}.items():
    html = html.replace("{{" + key + "}}", value)
out.write_text(html)
print(out, len(html))
