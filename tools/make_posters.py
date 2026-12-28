# -*- coding: utf-8 -*-
"""单张海报批量生成（GitHub 主页同款极简风，两套尺寸）：
- AGC 应用截图：1080x1920（9:16，华为 AGC 手机截图规格）
- 公众号配图：1242x1660（3:4，公众号图片帖标准）
版式：浅灰白渐变底 + 顶部 2 字标题 + 标题下方一条蓝色短横线（同 banner eyebrow 的样式）+ 正中一台手机
（不倾斜、华为三挖孔、完整不裁切、投影）。复用 make_github_gallery 的 background/phone/place_phone。
输入 dist/store/raw/raw_*.jpeg → 输出 dist/store/posters/{agc,gzh}/*.png
用法: python tools/make_posters.py
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_github_gallery import background, place_phone, FB, S, INK, ACCENT, P

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_BASE = os.path.join(ROOT, 'dist', 'store', 'posters')
OUT_AGC = os.path.join(OUT_BASE, 'agc')
OUT_GZH = os.path.join(OUT_BASE, 'gzh')

SHOT_H = 2832 / 1316  # 真机截图高宽比

# 12 张真机截图 → 极简 2 字标题
SHOTS = [
    ('01-chat', 'raw_chat.jpeg', '对话'),
    ('02-sessions', 'raw_sessions.jpeg', '会话'),
    ('03-appearance', 'raw_appearance.jpeg', '外观'),
    ('04-connect', 'raw_connect.jpeg', '连接'),
    ('05-files', 'raw_files.jpeg', '文件'),
    ('06-swipe', 'raw_swipe.jpeg', '整理'),
    ('07-approval', 'raw_approval.jpeg', '审批'),
    ('08-search', 'raw_search.jpeg', '搜索'),
    ('09-models', 'raw_models.jpeg', '模型'),
    ('10-usage', 'raw_usage.jpeg', '用量'),
    ('11-cron', 'raw_cron.jpeg', '任务'),
    ('12-about', 'raw_about.jpeg', '关于'),
]

PRESETS = {
    'agc': dict(W=1080, H=1920, title_y=96, title_size=84, dash_gap=22, dash_w=52, dash_h=5,
                phone_top=246, bottom_pad=34, side_pad=86, out=OUT_AGC, name='1080x1920'),
    'gzh': dict(W=1242, H=1660, title_y=68, title_size=76, dash_gap=18, dash_w=48, dash_h=5,
                phone_top=200, bottom_pad=24, side_pad=96, out=OUT_GZH, name='1242x1660'),
}


def build(slug, raw, label, pr):
    W, H = pr['W'], pr['H']
    canvas = background(W, H, glow=(W // 2, 250, 520))
    d = ImageDraw.Draw(canvas)
    # 2 字标题
    f = ImageFont.truetype(FB, P(pr['title_size']))
    d.text((P(W // 2), P(pr['title_y'])), label, font=f, fill=INK, anchor='ma')
    # 标题下的蓝色短横线（同 banner eyebrow 的短条）
    dy = pr['title_y'] + round(pr['title_size'] * 1.06) + pr['dash_gap']
    dw, dh = P(pr['dash_w']) // 2, P(pr['dash_h'])
    d.rounded_rectangle([P(W // 2) - dw, P(dy), P(W // 2) + dw, P(dy) + dh], radius=dh // 2, fill=ACCENT)
    # 正中手机：按可用高度算内宽，不超左右边距
    avail_h = H - pr['phone_top'] - pr['bottom_pad']
    inner = min(W - pr['side_pad'] * 2 - 28, round(avail_h / SHOT_H - 28))
    cy = pr['phone_top'] + avail_h / 2
    place_phone(canvas, raw, W // 2, cy, inner, angle=0)
    os.makedirs(pr['out'], exist_ok=True)
    out = os.path.join(pr['out'], f'{slug}-{pr["name"]}.png')
    canvas.convert('RGB').resize((W, H), Image.LANCZOS).save(out, 'PNG', optimize=True)
    print('ok', os.path.relpath(out, ROOT), f'{W}x{H}')


def montage(key, cols=6, thumb_w=200, pad=8):
    folder = PRESETS[key]['out']
    files = sorted(f for f in os.listdir(folder) if f.endswith('.png'))
    ims = []
    for f in files:
        im = Image.open(os.path.join(folder, f))
        ims.append(im.resize((thumb_w, round(thumb_w * im.height / im.width)), Image.LANCZOS))
    rows = (len(ims) + cols - 1) // cols
    th = ims[0].height
    sheet = Image.new('RGB', (cols * (thumb_w + pad) + pad, rows * (th + pad) + pad), (30, 32, 36))
    for i, im in enumerate(ims):
        r, c = divmod(i, cols)
        sheet.paste(im, (pad + c * (thumb_w + pad), pad + r * (th + pad)))
    out = os.path.join(OUT_BASE, f'_preview-{key}.jpg')
    sheet.save(out, 'JPEG', quality=88)
    print('ok', os.path.relpath(out, ROOT), sheet.size)


if __name__ == '__main__':
    for key in ('agc', 'gzh'):
        pr = PRESETS[key]
        for slug, raw, label in SHOTS:
            build(slug, raw, label, pr)
        montage(key)
