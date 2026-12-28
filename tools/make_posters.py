# -*- coding: utf-8 -*-
"""单张海报批量生成（两套尺寸）：
- AGC 应用截图：1080x1920（9:16，华为 AGC 手机截图规格）
- 公众号配图：1242x1660（3:4，公众号图片帖标准）
每张 = 顶部两行大标题 + 卖点（菱形横线装饰）+ 副卖点 + 带三挖孔的手机壳 + 真机截图（轻微倾斜、投影）。
2x 超采样绘制后缩到目标尺寸。
输入 dist/store/raw/raw_*.jpeg → 输出 dist/store/posters/{agc,gzh}/
用法: python tools/make_posters.py
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_github_gallery import hole_sprite  # 三挖孔镜头（真机观感）

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, 'dist', 'store', 'raw')
OUT_AGC = os.path.join(ROOT, 'dist', 'store', 'posters', 'agc')
OUT_GZH = os.path.join(ROOT, 'dist', 'store', 'posters', 'gzh')

S = 2
FONT_B = r'C:\Windows\Fonts\msyhbd.ttc'
FONT_R = r'C:\Windows\Fonts\msyh.ttc'

INK = (17, 20, 24, 255)
SUB = (92, 100, 110, 255)
ACCENT = (43, 116, 255, 255)
ORNA = (176, 184, 194, 255)

# 12 张真机截图 → 海报文案
SHOTS = [
    dict(slug='01-chat', raw='raw_chat.jpeg',
         head=['自建网关随身带', '随时和 AI 助手对话'], label='AI 对话',
         sub='流式输出 · Markdown 渲染 · 气泡可调'),
    dict(slug='02-sessions', raw='raw_sessions.jpeg',
         head=['历史会话都在这里', '搜索切换一步到位'], label='会话管理',
         sub='搜索 · 筛选 · 置顶改名 · 多选删除'),
    dict(slug='03-appearance', raw='raw_appearance.jpeg',
         head=['界面随心调', '浅色深色自由切换'], label='个性外观',
         sub='主题 · 强调色 · 气泡色 · 字号'),
    dict(slug='04-connect', raw='raw_connect.jpeg',
         head=['连上你的网关', '数据只在你自己手里'], label='安全连接',
         sub='多服务器收藏 · 密码保险箱'),
    dict(slug='05-files', raw='raw_files.jpeg',
         head=['手机上看文件树', '网关工作目录一屏展开'], label='文件树',
         sub='只读浏览 · 目录逐层展开'),
    dict(slug='06-swipe', raw='raw_swipe.jpeg',
         head=['左滑就出快捷键', '置顶删除一步到位'], label='快捷操作',
         sub='左滑置顶 · 删除'),
    dict(slug='07-approval', raw='raw_approval.jpeg',
         head=['危险操作先问过你', '审批三档自己定'], label='审批模式',
         sub='手动 · 智能 · 关闭'),
    dict(slug='08-search', raw='raw_search.jpeg',
         head=['翻长对话不用爬楼', '关键字高亮逐个跳'], label='会话内搜索',
         sub='即时高亮 · 命中计数'),
    dict(slug='09-models', raw='raw_models.jpeg',
         head=['主模型加备用链', '挂了自动接下一个'], label='模型设置',
         sub='fallback 服务商链自动兜底'),
    dict(slug='10-usage', raw='raw_usage.jpeg',
         head=['花了多少心里有数', '按日按模型都看清'], label='用量统计',
         sub='tokens · 调用次数 · 费用估算'),
    dict(slug='11-cron', raw='raw_cron.jpeg',
         head=['到点它自己干活', '结果自动送回来'], label='例行任务',
         sub='cron 定时 · 结果投递'),
    dict(slug='12-about', raw='raw_about.jpeg',
         head=['关于页干干净净', '版本协议一目了然'], label='关于与协议',
         sub='Apache-2.0 开源 · 隐私政策'),
]

# 两套尺寸预设
PRESETS = {
    'agc': dict(W=1080, H=1920, head_size=78, head_y=104, head_gap=106,
                lab_size=52, sub_size=33, lab_gap=26, sub_gap=80,
                phone_top=604, phone_bottom_pad=46, tilt=-7, side_pad=110,
                orna_len=84, out=OUT_AGC, name='1080x1920'),
    'gzh': dict(W=1242, H=1660, head_size=68, head_y=78, head_gap=92,
                lab_size=46, sub_size=30, lab_gap=18, sub_gap=70,
                phone_top=452, phone_bottom_pad=28, tilt=-6, side_pad=110,
                orna_len=78, out=OUT_GZH, name='1242x1660'),
}


def P(v):
    return int(round(v * S))


def font(size, bold=True):
    return ImageFont.truetype(FONT_B if bold else FONT_R, P(size))


def background(w, h):
    bg = Image.new('RGB', (P(w), P(h)), (244, 245, 247))
    px = bg.load()
    for y in range(P(h)):
        t = min(1.0, (y / S) / 900.0)
        e = t * t * (3 - 2 * t)
        row = (int(244 + 11 * e), int(245 + 10 * e), int(247 + 8 * e))
        for x in range(P(w)):
            px[x, y] = row
    return bg.convert('RGBA')


def text_w(d, text, f):
    return d.textlength(text, font=f)


def centered(d, w, y, text, f, fill=INK):
    tw = text_w(d, text, f)
    d.text(((P(w) - tw) / 2, P(y)), text, font=f, fill=fill)


def diamond(d, cx, cy, r, fill=ACCENT):
    d.polygon([(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)], fill=fill)


def ornament(d, side, text_edge_x, cy, length):
    xe = P(text_edge_x)
    x0 = xe + side * P(22)
    x1 = x0 + side * P(length)
    thick = P(4)
    cy_i = P(cy)
    xa, xb = min(x0, x1), max(x0, x1)
    d.rounded_rectangle([xa, cy_i - thick // 2, xb, cy_i + thick // 2], radius=thick // 2, fill=ORNA)
    diamond(d, x0, cy_i, P(8), ACCENT)


def phone_layer(raw_path, inner_w, radius=52, bezel=16):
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
    # 华为三挖孔
    hr = max(5 * S, round(iw * 0.0158))
    hy = bz + round(iw * 0.0705)
    hgap = round(hr * 4.7)
    sp = hole_sprite(hr)
    for k in (-1, 0, 1):
        hx = bz + iw // 2 + k * hgap
        body.alpha_composite(sp, (hx - sp.width // 2, hy - sp.height // 2))
    # 阴影
    shd = Image.new('RGBA', (ow + P(160), oh + P(160)), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shd)
    sd.rounded_rectangle([P(80), P(80), P(80) + ow, P(80) + oh], radius=rad_out, fill=(18, 28, 42, 110))
    shd = shd.filter(ImageFilter.GaussianBlur(P(34)))
    return body, shd


def build(cfg, pr):
    W, H = pr['W'], pr['H']
    canvas = background(W, H)
    d = ImageDraw.Draw(canvas)

    # 两行大标题
    f_head = font(pr['head_size'], True)
    y = pr['head_y']
    for line in cfg['head']:
        centered(d, W, y, line, f_head)
        y += pr['head_gap']

    # 卖点 + 两侧装饰 + 副卖点
    f_lab = font(pr['lab_size'], True)
    f_sub = font(pr['sub_size'], False)
    lab_y = y + pr['lab_gap']
    lw = text_w(d, cfg['label'], f_lab) / S
    cy = lab_y + pr['lab_size'] * 0.68
    ornament(d, -1, (W - lw) / 2, cy, pr['orna_len'])
    ornament(d, +1, (W + lw) / 2, cy, pr['orna_len'])
    d = ImageDraw.Draw(canvas)
    centered(d, W, lab_y, cfg['label'], f_lab)
    centered(d, W, lab_y + pr['sub_gap'], cfg['sub'], f_sub, SUB)

    # 手机（整屏完整、轻微倾斜）
    inner_w = W - pr['side_pad'] * 2 - 34  # 逻辑像素；超高的手机由下面的等比缩放按高度兜住
    body, shd = phone_layer(os.path.join(RAW, cfg['raw']), inner_w=inner_w)
    body_r = body.rotate(pr['tilt'], resample=Image.BICUBIC, expand=True)
    shd_r = shd.rotate(pr['tilt'], resample=Image.BICUBIC, expand=True)

    top = pr['phone_top']
    bottom = H - pr['phone_bottom_pad']
    avail_h = P(bottom - top)
    avail_w = P(W - 60)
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

    os.makedirs(pr['out'], exist_ok=True)
    out = os.path.join(pr['out'], f"{cfg['slug']}-{pr['name']}.png")
    canvas.convert('RGB').resize((W, H), Image.LANCZOS).save(out, 'PNG', optimize=True)
    print('ok', os.path.relpath(out, ROOT), f'{W}x{H}')


def montage(key, cols=6, thumb_w=200, pad=8):
    """把一套海报拼成总览图，便于一眼过目：_preview-<key>.jpg"""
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
    out = os.path.join(os.path.dirname(folder), f'_preview-{key}.jpg')
    sheet.save(out, 'JPEG', quality=88)
    print('ok', os.path.relpath(out, ROOT), sheet.size)


if __name__ == '__main__':
    for key in ('agc', 'gzh'):
        pr = PRESETS[key]
        for cfg in SHOTS:
            build(cfg, pr)
        montage(key)
