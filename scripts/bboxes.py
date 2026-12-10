#!/usr/bin/env python3
"""Compare ink bounding boxes of UI regions in mockup (1x or 2x, measured at full res) vs preview.  bboxes.py <name>"""
import sys
from PIL import Image
name = sys.argv[1]
M = Image.open(f"docs/mockups/{name}.png").convert("RGB")
P = Image.open(f"docs/screens/{name}.png").convert("RGB")
REG = {  # name: (x0,y0,x1,y1) in 480-space, region to scan
 "hdr-icon": (20,25,44,52), "hdr-title": (44,25,300,52), "clock": (300,25,404,52), "settings-icon": (424,25,460,51),
 # card: status layout (lead-in, title, sub); Checking/Bring/offline cards have no lead-in
 "card-icon-tile": (390,82,452,140), "card-lead": (30,90,380,124), "card-title": (30,124,380,172),
 "card-sub1": (30,172,440,198), "card-sub2": (30,198,440,224),
 "ask-icon": (30,322,100,356), "ask-label": (30,360,230,420), "mine-label": (255,324,455,348), "mine-state": (255,350,455,386), "mine-action": (255,388,455,416),
 "footer": (20,438,460,462),
}
def bbox(im, r, scale):
    x0,y0,x1,y1 = [int(v*scale) for v in r]
    c = im.crop((x0,y0,x1,y1)); w,h = c.size
    px = c.load(); bg = px[0,0] if False else None
    # background = most common corner colour
    bg = px[1,1]
    xs=[];ys=[]
    for y in range(h):
        for x in range(w):
            p = px[x,y]
            if sum(abs(p[i]-bg[i]) for i in range(3)) > 60*(1 if scale==1 else 1):
                xs.append(x); ys.append(y)
    if not xs: return None
    return (round((min(xs))/scale+r[0],1), round(min(ys)/scale+r[1],1), round((max(xs)+1)/scale+r[0],1), round((max(ys)+1)/scale+r[1],1))
for k,r in REG.items():
    a=bbox(M,r,M.size[0]//480); b=bbox(P,r,1)
    d = tuple(round(b[i]-a[i],1) for i in range(4)) if a and b else None
    print(f"{k:15s} mock={a} prev={b} delta={d}")
