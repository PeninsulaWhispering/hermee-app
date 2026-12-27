# -*- coding: utf-8 -*-
"""商店截图海报生成（v2）：浅灰白底 + 顶部两行大标题 + 卖点（两侧菱形线条装饰，不留糊的月桂）
+ 黑色圆角手机外框（微倾斜、整屏完整不裁切、投影）里嵌真机截图。
以 2 倍画布绘制再缩到 1080x1920，线条/文字边缘锐利。
输入 dist/store/raw/raw_*.jpeg (1316x2832) → 输出 dist/store/shot-N-1080x1920.png
用法: python tools/make_store_posters.py
"""
import os
import math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, 'dist', 'store', 'raw')
OUT = os.path.join(ROOT, 'dist', 'store')

W, H = 1080, 1920
S = 2  # 超采样倍数

FONT_B = r'C:\Windows\Fonts\msyhbd.ttc'
FONT_R = r'C:\Windows\Fonts\msyh.ttc'

SHOTS = [
    dict(raw='raw_chat.jpeg', out='shot-1-1080x1920.png',
         head=['自建网关随身带', '随时和 AI 助手对话'], label='AI 对话',
         sub='流式输出 · Markdown 渲染'),
    dict(raw='raw_sessions.jpeg', out='shot-2-1080x1920.png',
         head=['历史会话都在这里', '搜索切换一步到位'], label='会话管理',
         sub='搜索 · 筛选 · 置顶改名'),
    dict(raw='raw_appearance.jpeg', out='shot-3-1080x1920.png',
         head=['界面随心调', '浅色深色自由切换'], label='个性外观',
         sub='主题 · 强调色 · 气泡色'),
    dict(raw='raw_connect.jpeg', out='shot-4-1080x1920.png',
         head=['连上你的网关', '数据只在你自己手里'], label='安全连接',
         sub='强制 HTTPS · 密码保险箱'),
    dict(raw='raw_consent.jpeg', out='shot-5-1080x1920.png',
         head=['隐私同意明明白白', '不收集你的个人信息'], label='隐私合规',
         sub='首启同意 · 随时退出'),
]

INK = (17, 20, 24, 255)
SUB = (92, 100, 110, 255)
ACCENT = (43, 116, 255, 255)   # 与 App 强调色一致的蓝，做装饰线/菱形
ORNA = (176, 184, 194, 255)


def P(v):
    return int(round(v * S))


def font(size, bold=True):
    return ImageFont.truetype(FONT_B if bold else FONT_R, P(size))


def background():
    bg = Image.new('RGB', (P(W), P(H)), (244, 245, 247))
    px = bg.load()
    for y in range(P(H)):
        t = min(1.0, (y / S) / 900.0)
        e = t * t * (3 - 2 * t)
        r = int(244 + 11 * e)
        g = int(245 + 10 * e)
        b = int(247 + 8 * e)
        row = (r, g, b)
        for x in range(P(W)):
            px[x, y] = row
    return bg.convert('RGBA')


def text_w(d, text, f):
    return d.textlength(text, font=f)


def centered(d, y, text, f, fill=INK):
    w = text_w(d, text, f)
    d.text(((P(W) - w) / 2, P(y)), text, font=f, fill=fill)


def diamond(d, cx, cy, r, fill=ACCENT):
    """实心菱形（旋转 45° 的方块），2x 画布上直接画，边缘锐利。"""
    pts = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
    d.polygon(pts, fill=fill)


def ornament(d, side, text_edge_x, cy, length=84):
    """卖点两侧装饰：一条细横线 + 靠文字一端的小菱形。"""
    xe = P(text_edge_x)
    x0 = xe + side * P(22)
    x1 = x0 + side * P(length)
    thick = P(4)
    cy_i = P(cy)
    # 横线（圆头）
    xa, xb = min(x0, x1), max(x0, x1)
    d.rounded_rectangle([xa, cy_i - thick // 2, xb, cy_i + thick // 2],
                        radius=thick // 2, fill=ORNA)
    # 菱形放在靠文字一端
    diamond(d, x0, cy_i, P(8), ACCENT)


def phone_layer(raw_path, inner_w=548, radius=52, bezel=16):
    """返回 (手机图层 RGBA, 阴影图层 RGBA)，整屏完整、不裁切。"""
    shot = Image.open(raw_path).convert('RGB')
    sw, sh = shot.size
    iw, ih = P(inner_w), round(P(inner_w) * sh / sw)
    shot = shot.resize((iw, ih), Image.LANCZOS)
    rad_in = P(radius)
    mask = Image.new('L', (iw, ih), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, iw - 1, ih - 1], radius=rad_in, fill=255)
    screen = shot.convert('RGBA')
    screen.putalpha(mask)

    bz = P(bezel)
    ow, oh = iw + bz * 2, ih + bz * 2
    rad_out = rad_in + bz
    body = Image.new('RGBA', (ow, oh), (0, 0, 0, 0))
    bd = ImageDraw.Draw(body)
    bd.rounded_rectangle([0, 0, ow - 1, oh - 1], radius=rad_out, fill=(18, 19, 22, 255))
    bd.rounded_rectangle([3 * S, 3 * S, ow - 3 * S, oh - 3 * S], radius=rad_out - 3 * S,
                         outline=(78, 82, 90, 255), width=2 * S)
    body.alpha_composite(screen, (bz, bz))

    # 阴影：机身剪影模糊
    shd = Image.new('RGBA', (ow + P(160), oh + P(160)), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shd)
    sd.rounded_rectangle([P(80), P(80), P(80) + ow, P(80) + oh], radius=rad_out,
                         fill=(18, 28, 42, 110))
    shd = shd.filter(ImageFilter.GaussianBlur(P(34)))
    return body, shd


def build(cfg):
    canvas = background()
    d = ImageDraw.Draw(canvas)

    # 两行大标题
    f_head = font(78, True)
    y = 104
    for line in cfg['head']:
        centered(d, y, line, f_head)
        y += 106

    # 卖点 + 两侧装饰
    f_lab = font(52, True)
    f_sub = font(33, False)
    lab_y = y + 26
    lw = text_w(d, cfg['label'], f_lab) / S  # 逻辑像素
    cy = lab_y + 36
    ornament(d, -1, (W - lw) / 2, cy)
    ornament(d, +1, (W + lw) / 2, cy)
    d = ImageDraw.Draw(canvas)
    centered(d, lab_y, cfg['label'], f_lab)
    centered(d, lab_y + 80, cfg['sub'], f_sub, SUB)

    # 手机：整屏完整 + 微倾斜（-7°，顶向右偏）
    angle = -7
    body, shd = phone_layer(os.path.join(RAW, cfg['raw']))
    body_r = body.rotate(angle, resample=Image.BICUBIC, expand=True)
    shd_r = shd.rotate(angle, resample=Image.BICUBIC, expand=True)

    # 可用区域：文案下方 ~ 底部留白
    top = 604
    bottom = H - 46
    avail_h = P(bottom - top)
    avail_w = P(W - 110)
    bw, bh = body_r.size
    scale = min(avail_w / bw, avail_h / bh)
    if scale < 1.0:
        nw, nh = round(bw * scale), round(bh * scale)
        body_r = body_r.resize((nw, nh), Image.LANCZOS)
        shd_r = shd_r.resize((round(shd_r.width * scale), round(shd_r.height * scale)), Image.LANCZOS)

    cx = P(W) // 2
    cy_ = P(top) + avail_h // 2
    bx, by = cx - body_r.width // 2, cy_ - body_r.height // 2
    canvas.alpha_composite(shd_r, (bx - (shd_r.width - body_r.width) // 2,
                                   by - (shd_r.height - body_r.height) // 2 + P(10)))
    canvas.alpha_composite(body_r, (bx, by))

    out = os.path.join(OUT, cfg['out'])
    canvas.convert('RGB').resize((W, H), Image.LANCZOS).save(out, 'PNG', optimize=True)
    print('ok', out, Image.open(out).size)


if __name__ == '__main__':
    for c in SHOTS:
        build(c)
