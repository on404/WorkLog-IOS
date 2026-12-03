import re, sys, xml.etree.ElementTree as ET
def conv(t, formatted=True):
    if t is None: t = ""
    if len(t) > 1 and t.startswith('"') and t.endswith('"') and not t.endswith('\\"'): t = t[1:-1]
    t = t.replace("\\'", "'").replace('\\"', '"').replace("\\n", "\n").replace("\\@", "@").replace("\\?", "?")
    t = re.sub(r"%(\d+\$)?s", lambda m: "%" + (m.group(1) or "") + "@", t)
    if not formatted:
        t = t.replace("%", "%%")
    return t
def text(el):
    s = (el.text or "")
    for c in el: s += ET.tostring(c, encoding="unicode", method="text")
    return s.strip()
def esc(s): return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
src, dst = sys.argv[1], sys.argv[2]
root = ET.parse(src).getroot()
out = []
for el in root:
    name = el.get("name")
    if el.tag == "string":
        out.append(f'"{name}" = "{esc(conv(text(el), el.get("formatted") != "false"))}";')
    elif el.tag == "plurals":
        for it in el:
            out.append(f'"{name}_{it.get("quantity")}" = "{esc(conv(text(it)))}";')
    elif el.tag == "string-array":
        for i, it in enumerate(el):
            out.append(f'"{name}_{i}" = "{esc(conv(text(it)))}";')
open(dst, "w").write("\n".join(out) + "\n")
print(dst, len(out))
