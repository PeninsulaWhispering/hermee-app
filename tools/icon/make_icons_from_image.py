# -*- coding: utf-8 -*-
"""从用户提供的图标截图（圆角方形 + 深色底）生成上架所需各尺寸图标。
方法：
 1) 每行采样低饱和亮区 → 重建竖向渐变背景（全出血，无圆角/无深色底）；
 2) 用「与行背景色差很小」从图片边界泛洪，泛洪不到的就是折纸鹤前景（封闭区域自动保留，
    避免浅色折面被误判成背景）；
 3) 内容区掩码腐蚀 4px 去掉圆角深色底与抗锯齿边；
 4) 输出：分层图标 hermeshi_bg/fg (1024)、AppScope app_icon、dist/store/icons/ 多尺寸。
用法：python tools/icon/make_icons_from_image.py <source.jpg>
"""
import sys, os
from collections import deque
from PIL import Image, ImageFilter

SRC = sys.argv[1] if len(sys.argv) > 1 else r'D:\Program Files\Hermes\cache\documents\files\sky-part-day.jpg'
im = Image.open(SRC).convert('RGB')
w, h = im.size
px = im.load()

# 1) 每行背景色：低饱和亮像素平均 → 缺失行线性插值 → 平滑
rowc = []
for y in range(h):
    s = [0, 0, 0]; n = 0
    for x in range(w):
        r, g, b = px[x, y]
        if min(r, g, b) > 198 and max(r, g, b) - min(r, g, b) < 42:
            s[0] += r; s[1] += g; s[2] += b; n += 1
    rowc.append((s[0] / n, s[1] / n, s[2] / n) if n >= 40 else None)
valid = [i for i, c in enumerate(rowc) if c]
for y in range(h):
    if rowc[y] is None:
        lo = max([i for i in valid if i < y], default=None)
        hi = min([i for i in valid if i > y], default=None)
        if lo is None: rowc[y] = rowc[hi]
        elif hi is None: rowc[y] = rowc[lo]
        else:
            t = (y - lo) / (hi - lo)
            rowc[y] = tuple(rowc[lo][k] + (rowc[hi][k] - rowc[lo][k]) * t for k in range(3))
sm = []
for y in range(h):
    seg = rowc[max(0, y - 6):min(h, y + 7)]
    sm.append(tuple(sum(c[k] for c in seg) / len(seg) for k in range(3)))
rowc = sm

def is_bg(x, y):
    c = rowc[y]
    r, g, b = px[x, y]
    return max(abs(r - c[0]), abs(g - c[1]), abs(b - c[2])) < 14

# 2) 边界泛洪
ext = [[False] * w for _ in range(h)]
q = deque()
for x in range(w):
    for y in (0, h - 1):
        if is_bg(x, y) and not ext[y][x]: ext[y][x] = True; q.append((x, y))
for y in range(h):
    for x in (0, w - 1):
        if is_bg(x, y) and not ext[y][x]: ext[y][x] = True; q.append((x, y))
while q:
    x, y = q.popleft()
    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nx, ny = x + dx, y + dy
        if 0 <= nx < w and 0 <= ny < h and not ext[ny][nx] and is_bg(nx, ny):
            ext[ny][nx] = True; q.append((nx, ny))

# 3) 内容掩码：圆角矩形外（四角深色底）排除。几何法（圆角半径 R≈191，四角圆心内缩 R）
xL, xR, yT, yB = 3, w - 1, 1, h - 2
R = 191
def inside_round(x, y):
    cx = xL + R if x < xL + R else (xR - R if x > xR - R else x)
    cy = yT + R if y < yT + R else (yB - R if y > yB - R else y)
    if cx == x and cy == y:
        return True
    return (x - cx) ** 2 + (y - cy) ** 2 <= (R - 2) ** 2
mask = Image.new('L', (w, h), 0); mp = mask.load()
for y in range(h):
    for x in range(w):
        if inside_round(x, y): mp[x, y] = 255
mask = mask.filter(ImageFilter.MinFilter(9)); mp = mask.load()

# 4) 前景 & 背景
fg = Image.new('RGBA', (w, h)); fp = fg.load()
for y in range(h):
    for x in range(w):
        if mp[x, y] and not ext[y][x]:
            r, g, b = px[x, y]
            fp[x, y] = (r, g, b, 255)
bg = Image.new('RGB', (w, h)); bp = bg.load()
for y in range(h):
    c = tuple(int(v) for v in rowc[y])
    for x in range(w): bp[x, y] = c

# 5) 裁正方形（842 区域，纵向居中）→ 1024
sq = min(w - 3, h - 5); x0 = 3; y0 = 1 + (h - 1 - sq) // 2
box = (x0, y0, x0 + sq, y0 + sq)
bg1024 = bg.crop(box).resize((1024, 1024), Image.LANCZOS).convert('RGBA')
fg1024 = fg.crop(box).resize((1024, 1024), Image.LANCZOS)
full1024 = Image.alpha_composite(bg1024, fg1024).convert('RGB')

base = 'entry/src/main/resources/base/media/'
fg1024.save(base + 'hermeshi_fg.png')
bg1024.save(base + 'hermeshi_bg.png')
full1024.save('AppScope/resources/base/media/app_icon.png')
os.makedirs('dist/store/icons', exist_ok=True)
for s in (1024, 512, 256, 216, 192, 144, 96, 72):
    out = full1024.resize((s, s), Image.LANCZOS)
    out.save(f'dist/store/icons/icon-{s}.png')
    if s in (1024, 216):
        out.save(f'dist/store/icon-{s}.png')
print('icons written:', sorted(os.listdir('dist/store/icons')))
