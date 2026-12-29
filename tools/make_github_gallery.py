# -*- coding: utf-8 -*-
"""GitHub README 展示图生成：
- docs/screenshots/banner.png  1600x900 横幅：左文案 + 右 3 台手机
- docs/screenshots/showcase.png 1600x760 五机横排展示
- docs/screenshots/features.png 1600x1760 特色功能海报（4x2 八张带标题的手机图）
用 2x 超采样绘制后缩到目标尺寸，线条文字锐利。
输入 dist/store/raw/raw_*.jpeg
"""
import os
import math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, 'dist', 'store', 'raw')
OUT = os.path.join(ROOT, 'docs', 'screenshots')

FB = r'C:\Windows\Fonts\msyhbd.ttc'
FR = r'C:\Windows\Fonts\msyh.ttc'
INK = (17, 20, 24)
SUB = (92, 100, 110)
ACCENT = (43, 116, 255)
ORNA = (206, 213, 222)
S = 2


def P(v):
    return int(round(v * S))


def font(size, bold=True):
    return ImageFont.truetype(FB if bold else FR, P(size))


def background(w, h, glow=(1340, 380, 520)):
    bg = Image.new('RGB', (P(w), P(h)), (247, 249, 252))
    px = bg.load()
    for y in range(P(h)):
        t = y / P(h)
        r = int(247 - 4 * t)
        g = int(249 - 3 * t)
        b = int(252 - 1 * t)
        for x in range(P(w)):
            px[x, y] = (r, g, b)
    layer = Image.new('RGBA', (P(w), P(h)), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    gx, gy, gr = glow
    d.ellipse([P(gx - gr), P(gy - gr), P(gx + gr), P(gy + gr)], fill=(43, 116, 255, 26))
    layer = layer.filter(ImageFilter.GaussianBlur(P(90)))
    out = bg.convert('RGBA')
    out.alpha_composite(layer)
    return out


def phone(raw_path, inner_w, radius=46, bezel=14, hole_k=1.28):
    shot = Image.open(os.path.join(RAW, raw_path)).convert('RGB')
    sw, sh = shot.size
    iw = P(inner_w)
    ih = round(iw * sh / sw)
    shot = shot.resize((iw, ih), Image.LANCZOS)
    mask = Image.new('L', (iw, ih), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, iw - 1, ih - 1], radius=P(radius), fill=255)
    screen = shot.convert('RGBA')
    screen.putalpha(mask)
    bz = P(bezel)
    ow, oh = iw + bz * 2, ih + bz * 2
    ro = P(radius) + bz
    body = Image.new('RGBA', (ow, oh), (0, 0, 0, 0))
    bd = ImageDraw.Draw(body)
    bd.rounded_rectangle([0, 0, ow - 1, oh - 1], radius=ro, fill=(18, 19, 22, 255))
    bd.rounded_rectangle([2 * S, 2 * S, ow - 2 * S, oh - 2 * S], radius=ro - 2 * S,
                         outline=(80, 84, 92, 255), width=S + 1)
    body.alpha_composite(screen, (bz, bz))
    # 华为标志性的顶部三挖孔：与状态栏同高、居中并排三颗，柔和灰阶镜片 + 左上斜向反光（无硬描边，参照真机截图）
    hr = max(5 * S, round(iw * 0.0158 * hole_k))
    hy = bz + round(iw * 0.0600)  # 与状态栏图标行（时间/电量）垂直居中对齐
    hgap = round(hr * 3.4)   # 间距调小（1.7 倍直径）
    sp = hole_sprite(hr)
    for k in (-1, 0, 1):
        hx = bz + iw // 2 + k * hgap
        body.alpha_composite(sp, (hx - sp.width // 2, hy - sp.height // 2))
    # 阴影
    pad = P(60)
    shd = Image.new('RGBA', (ow + pad * 2, oh + pad * 2), (0, 0, 0, 0))
    ImageDraw.Draw(shd).rounded_rectangle([pad, pad, pad + ow, pad + oh], radius=ro,
                                          fill=(18, 28, 42, 110))
    shd = shd.filter(ImageFilter.GaussianBlur(P(26)))
    return body, shd


def hole_sprite(radius):
    """华为真机观感的三挖孔镜头（按参考图）：镜片为深灰渐变（不是纯黑死圈），左上有一道斜向柔和反光，
    边缘靠阴影软化，无彩色描边。按 4 倍超采样绘制再缩回，得到平滑边缘。"""
    ss = 4
    R = radius * ss
    pad = 5 * ss
    size = (R + pad) * 2
    cx = cy = size // 2
    img = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # 外沿阴影（镜圈边缘略压暗，让圆和屏幕交界变柔和）
    d.ellipse([cx - R - 2 * ss, cy - R - 2 * ss, cx + R + 2 * ss, cy + R + 2 * ss], fill=(0, 0, 0, 110))
    # 镜片基底：内亮外暗的灰阶层次
    for k, col in [(1.0, (34, 35, 39)), (0.88, (30, 31, 35)), (0.70, (26, 27, 31)),
                   (0.50, (22, 23, 26)), (0.32, (18, 19, 21))]:
        rr = max(1, round(R * k))
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], fill=col + (255,))
    # 左上斜向反光：一条细长光斑 + 一个小亮点
    lay = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    ld = ImageDraw.Draw(lay)
    hx, hy = cx - round(R * 0.30), cy - round(R * 0.30)
    ld.ellipse([hx - round(R * 0.26), hy - round(R * 0.09), hx + round(R * 0.26), hy + round(R * 0.09)],
               fill=(158, 166, 182, 78))
    hx2, hy2 = cx - round(R * 0.44), cy - round(R * 0.06)
    ld.ellipse([hx2 - round(R * 0.09), hy2 - round(R * 0.09), hx2 + round(R * 0.09), hy2 + round(R * 0.09)],
               fill=(205, 214, 228, 95))
    lay = lay.filter(ImageFilter.GaussianBlur(max(1, round(R * 0.10))))
    mask = Image.new('L', (size, size), 0)
    ImageDraw.Draw(mask).ellipse([cx - R + ss, cy - R + ss, cx + R - ss, cy + R - ss], fill=255)
    img = Image.composite(Image.alpha_composite(img, lay), img, mask)
    return img.resize((size // ss, size // ss), Image.LANCZOS)


def place_phone(canvas, raw_path, cx, cy, inner_w, angle=0.0, hole_k=1.28):
    body, shd = phone(raw_path, inner_w, hole_k=hole_k)
    if abs(angle) > 0.01:
        body = body.rotate(angle, resample=Image.BICUBIC, expand=True)
        shd = shd.rotate(angle, resample=Image.BICUBIC, expand=True)
    bx = P(cx) - body.width // 2
    by = P(cy) - body.height // 2
    canvas.alpha_composite(shd, (bx - (shd.width - body.width) // 2,
                                 by - (shd.height - body.height) // 2 + P(16)))
    canvas.alpha_composite(body, (bx, by))


def chip(d, x, y, text, f, fg=(55, 65, 81), bg=(255, 255, 255), border=(224, 230, 238)):
    tw = d.textlength(text, font=f)
    padx, h = P(18), P(42)
    w = tw + padx * 2
    d.rounded_rectangle([x, y, x + w, y + h], radius=h // 2, fill=bg, outline=border, width=S)
    d.text((x + padx, y + (h - P(22)) / 2 - P(1)), text, font=f, fill=fg)
    return w


def banner(out_path):
    w, h = 1600, 900
    c = background(w, h, glow=(1320, 400, 520))
    d = ImageDraw.Draw(c)
    # 左侧文案
    x = 92
    f_eyebrow = font(24, True)
    d.rounded_rectangle([P(x), P(150), P(x + 46), P(150 + 5)], radius=P(3), fill=ACCENT)
    d.text((P(x), P(122)), 'HarmonyOS  ·  ArkTS 原生', font=f_eyebrow, fill=ACCENT)
    d.text((P(x), P(196)), '鹤觅', font=font(92, True), fill=INK)
    d.text((P(x), P(330)), '连接你自己部署的 Hermes Agent 网关', font=font(38, False), fill=INK)
    d.text((P(x), P(386)), '在手机上随时与 AI 助手对话', font=font(38, False), fill=INK)
    f_chip = font(24, False)
    cw = 0
    for t in ['流式输出', '工具调用', '审批交互', '浅色 / 深色']:
        n = chip(d, P(x) + cw, P(486), t, f_chip)
        cw += n + P(14)
    cw = 0
    for t in ['不收集个人信息', '无广告与统计 SDK']:
        n = chip(d, P(x) + cw, P(546), t, f_chip, fg=(31, 88, 200), bg=(238, 245, 255), border=(204, 222, 252))
        cw += n + P(14)
    d.text((P(x), P(632)), '开源 · Apache-2.0', font=font(24, False), fill=SUB)
    d.text((P(x), P(672)), 'github.com/PeninsulaWhispering/hermee-app', font=font(24, False), fill=SUB)

    # 右侧三台手机（扇形：左后 会话列表 / 中 对话页 / 右后 外观页；不用连接页截图，避免露出旧示例内网 IP）
    place_phone(c, 'raw_sessions.jpeg', 992, 520, 286, angle=8)
    place_phone(c, 'raw_appearance.jpeg', 1372, 520, 266, angle=-8)
    place_phone(c, 'raw_chat.jpeg', 1204, 498, 340, angle=0)

    c.convert('RGB').resize((w, h), Image.LANCZOS).save(out_path, 'PNG', optimize=True)
    print('ok', out_path)


def showcase(out_path):
    w, h = 1600, 780
    c = background(w, h, glow=(800, 300, 520))
    phones = [
        ('raw_connect.jpeg', 236, 396, 4, 252),
        ('raw_appearance.jpeg', 520, 388, 2, 256),
        ('raw_sessions.jpeg', 800, 378, 0, 282),
        ('raw_chat.jpeg', 1080, 372, -2, 300),
        ('raw_about.jpeg', 1360, 388, -4, 252),
    ]
    for raw, cx, cy, ang, iw in phones:
        place_phone(c, raw, cx, cy, iw, angle=ang)
    c.convert('RGB').resize((w, h), Image.LANCZOS).save(out_path, 'PNG', optimize=True)
    print('ok', out_path)


FEATURES = [
    ('raw_files.jpeg', '文件树面板', '会话工作目录树，手机上直接翻'),
    ('raw_swipe.jpeg', '左滑置顶 · 删除', '列表左滑露出置顶与删除，快整理'),
    ('raw_approval.jpeg', '审批模式', '手动 / 智能 / 关闭，危险操作先问你'),
    ('raw_search.jpeg', '会话内搜索', '关键字即时高亮并逐个跳转'),
    ('raw_chat.jpeg', '聊天气泡', '深浅双主题，气泡随强调色走'),
    ('raw_models.jpeg', '模型设置', '主模型 + 备用模型链自动兜底'),
    ('raw_usage.jpeg', '用量统计', '按日 token / 按模型费用一目了然'),
    ('raw_cron.jpeg', '例行任务', '到点让智能体自动干完把结果送回来'),
    ('raw_subagents.jpeg', '子智能体并行', '一句话派 3 个子智能体同时干，完成后自动汇总'),
]


def features(out_path):
    w, cols, rows = 1600, 3, 3
    header_h, cell_w, gap_x, gap_y = 176, 1600 // cols, 0, 0
    inner_w, phone_h = 300, round(300 * 2832 / 1316) + 28
    label_block, top_pad, bot_pad = 96, 28, 46
    row_h = phone_h + label_block + 40
    h = header_h + top_pad + rows * row_h + bot_pad
    c = background(w, h, glow=(800, 260, 560))
    d = ImageDraw.Draw(c)
    # 头部
    d.rounded_rectangle([P(90), P(50), P(136), P(55)], radius=P(3), fill=ACCENT)
    d.text((P(90), P(72)), '特色功能', font=font(54, True), fill=INK)
    d.text((P(90), P(142)), '不只是聊天：文件树 · 滑动操作 · 审批模式 · 子智能体 · 会话搜索 · 模型设置 · 用量统计 · 例行任务',
           font=font(24, False), fill=SUB)
    # 3x3 网格
    for i, (raw, title, desc) in enumerate(FEATURES):
        r, col = divmod(i, cols)
        cx = (w - cols * cell_w) // 2 + col * cell_w + cell_w // 2
        cy = header_h + top_pad + r * row_h + phone_h // 2
        place_phone(c, raw, cx, cy, inner_w, angle=0)
        ty = cy + phone_h // 2 + 22
        d.text((P(cx), P(ty)), title, font=font(26, True), fill=INK, anchor='ma')
        d.text((P(cx), P(ty + 38)), desc, font=font(19, False), fill=SUB, anchor='ma')
    c.convert('RGB').resize((w, h), Image.LANCZOS).save(out_path, 'PNG', optimize=True)
    print('ok', out_path, f'{w}x{h}')


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    banner(os.path.join(OUT, 'banner.png'))
    showcase(os.path.join(OUT, 'showcase.png'))
    features(os.path.join(OUT, 'features.png'))
