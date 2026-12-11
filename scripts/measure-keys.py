#!/usr/bin/env python3
"""从键盘截图量按键位置，用来对照系统键盘调整 Keyboard/PinyinKeyboardView.swift 里的尺寸。

用法：python3 scripts/measure-keys.py 截图.png [屏幕宽度pt，默认按 3 倍图换算]
输出每一行按键的左边位置和宽度（单位 pt）。深色模式截图效果最好。
需要：pip install pillow
"""
import sys
from PIL import Image

im = Image.open(sys.argv[1]).convert("RGB")
W, H = im.size
scale = W / float(sys.argv[2]) if len(sys.argv) > 2 else 3.0
px = im.load()
lum = lambda p: sum(p) / 3
bg = lum(px[3, int(H * 0.8)])
thr = bg + 18

def runs_x(y):
    out, inside, st = [], False, 0
    for x in range(W):
        k = lum(px[x, y]) > thr
        if k and not inside: st, inside = x, True
        if not k and inside:
            if x - st > 15: out.append((round(st / scale, 1), round((x - st) / scale, 1)))
            inside = False
    return out

# 在第二行的 a 键位置纵向扫描，找出每一排按键的上下边
xa = int(28 * scale + 18 * scale)
rows, inside, st = [], False, 0
for y in range(int(H * 0.55), H):
    k = lum(px[xa, y]) > thr
    if k and not inside: st, inside = y, True
    if not k and inside:
        if y - st > 30: rows.append((st, y))
        inside = False
for a, b in rows:
    print(f"行 y={a/scale:.1f}–{b/scale:.1f}pt（高 {(b-a)/scale:.1f}）：", runs_x((a + b) // 2))
