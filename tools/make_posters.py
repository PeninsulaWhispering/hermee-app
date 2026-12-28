# -*- coding: utf-8 -*-
"""单张海报批量生成（GitHub 主页同款极简风，两套尺寸）：
- AGC 应用截图：1080x1920（9:16）
- 公众号配图：1242x1660（3:4）
版式（顶部文案 + 正中手机，不倾斜）：
  2 字标题  →  蓝色短横线  →  一行描述  →  手机（华为三挖孔、完整不裁切、投影）
复用 make_github_gallery 的 background/phone/place_phone。
输入 dist/store/raw/raw_*.jpeg → 输出 dist/store/posters/{agc,gzh}/*.png
用法: python tools/make_posters.py [slug ...]   # 不给 slug 则全部
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_github_gallery as g
from make_github_gallery import background, place_phone, FB, FR, INK, SUB, ACCENT, P, S

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_BASE = os.path.join(ROOT, 'dist', 'store', 'posters')
OUT_AGC = os.path.join(OUT_BASE, 'agc')
OUT_GZH = os.path.join(OUT_BASE, 'gzh')
OUT_GZH_LIGHT = os.path.join(OUT_BASE, 'gzh-light')

SHOT_H = 2832 / 1316  # 真机截图高宽比

# slug, raw, 2 字标题, 一行描述
SHOTS = [
    ('01-chat', 'raw_chat.jpeg', '聊天气泡', '深浅双主题，气泡随强调色走'),
    ('02-sessions', 'raw_sessions.jpeg', '会话列表', '搜索 · 筛选 · 置顶改名'),
    ('03-appearance', 'raw_appearance.jpeg', '个性外观', '主题 · 强调色 · 气泡色'),
    ('04-connect', 'raw_connect.jpeg', '安全连接', '多服务器收藏 · 密码保险箱'),
    ('05-files', 'raw_files.jpeg', '文件树', '会话工作目录树，手机上直接翻'),
    ('06-swipe', 'raw_swipe.jpeg', '快捷操作', '列表左滑露出置顶与删除'),
    ('07-approval', 'raw_approval.jpeg', '审批模式', '手动 / 智能 / 关闭，危险操作先问你'),
    ('08-search', 'raw_search.jpeg', '会话搜索', '关键字即时高亮并逐个跳转'),
    ('09-models', 'raw_models.jpeg', '模型设置', '主模型 + 备用模型链自动兜底'),
    ('10-usage', 'raw_usage.jpeg', '用量统计', '按日 token / 按模型费用一目了然'),
    ('11-cron', 'raw_cron.jpeg', '例行任务', '到点让智能体自动干完把结果送回来'),
    ('12-about', 'raw_about.jpeg', '关于应用', '版本 · 协议 · 开源许可'),
]

_GZH = dict(W=1242, H=1660, title_y=44, title_size=68, bar_h=11, bar_gap=8,
            desc_gap=22, desc_size=29, phone_top=214, bottom_pad=24, side_pad=96, name='1242x1660')
PRESETS = {
    'agc': dict(W=1080, H=1920, title_y=64, title_size=78, bar_h=13, bar_gap=10,
                desc_gap=26, desc_size=32, phone_top=280, bottom_pad=34, side_pad=86,
                out=OUT_AGC, name='1080x1920'),
    'gzh': dict(_GZH, out=OUT_GZH),
    # 公众号浅色主题版：同样的 3:4 版式，截图换成浅色主题（raw_light/）
    'gzh-light': dict(_GZH, out=OUT_GZH_LIGHT),
}
# 每个套装用的截图目录
RAW_DIRS = {
    'agc': os.path.join(ROOT, 'dist', 'store', 'raw'),
    'gzh': os.path.join(ROOT, 'dist', 'store', 'raw'),
    'gzh-light': os.path.join(ROOT, 'dist', 'store', 'raw_light'),
}


def build(slug, raw, title, desc, pr):
    W, H = pr['W'], pr['H']
    canvas = background(W, H, glow=(W // 2, 250, 520))
    d = ImageDraw.Draw(canvas)
    # 标题（如「聊天气泡」）：蓝色短横线画在头两个字正下方，宽度只覆盖前两个字
    ft = ImageFont.truetype(FB, P(pr['title_size']))
    bbox = d.textbbox((P(W // 2), P(pr['title_y'])), title, font=ft, anchor='ma')
    total_w = bbox[2] - bbox[0]
    head2 = title[:2]
    head_w = d.textlength(head2, font=ft)
    bar_h = P(pr['bar_h'])
    bar_top = bbox[3] + P(pr['bar_gap'])   # 线在字底下方留 gap 像素，不与字体重合
    d.rounded_rectangle([bbox[0], bar_top, bbox[0] + round(head_w), bar_top + bar_h],
                        radius=bar_h // 2, fill=ACCENT)
    d.text((P(W // 2), P(pr['title_y'])), title, font=ft, fill=INK, anchor='ma')
    dy = round((bar_top + bar_h) / S)
    # 一行描述
    fd = ImageFont.truetype(FR, P(pr['desc_size']))
    desc_y = dy + pr['desc_gap']
    d.text((P(W // 2), P(desc_y)), desc, font=fd, fill=SUB, anchor='ma')
    # 正中手机（不倾斜）；起始位置按描述实际底边留白
    dbbox = d.textbbox((P(W // 2), P(desc_y)), desc, font=fd, anchor='ma')
    phone_top = max(pr['phone_top'], round(dbbox[3] / S) + 44)
    avail_h = H - phone_top - pr['bottom_pad']
    inner = min(W - pr['side_pad'] * 2 - 28, round(avail_h / SHOT_H - 28))
    cy = phone_top + avail_h / 2
    place_phone(canvas, raw, W // 2, cy, inner, angle=0)
    os.makedirs(pr['out'], exist_ok=True)
    out = os.path.join(pr['out'], f'{slug}-{pr["name"]}.png')
    canvas.convert('RGB').resize((W, H), Image.LANCZOS).save(out, 'PNG', optimize=True)
    print('ok', os.path.relpath(out, ROOT), f'{W}x{H}')


def montage(key, cols=6, thumb_w=200, pad=8):
    folder = PRESETS[key]['out']
    files = sorted(f for f in os.listdir(folder) if f.endswith('.png'))
    if not files:
        return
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
    want = [a for a in sys.argv[1:] if not a.startswith('-')]
    for key in ('agc', 'gzh', 'gzh-light'):
        g.RAW = RAW_DIRS[key]
        pr = PRESETS[key]
        for slug, raw, title, desc in SHOTS:
            if want and slug not in want and slug.split('-')[1] not in want and title not in want:
                continue
            build(slug, raw, title, desc, pr)
        if not want:
            montage(key)
