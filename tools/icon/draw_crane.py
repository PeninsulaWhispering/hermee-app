# -*- coding: utf-8 -*-
"""鹤觅图标：按原创意矢量绘制折纸鹤（纯代码多边形，4x 超采样抗锯齿）。
运行：python tools/icon/draw_crane.py  → 生成 dist/store/icon-1024.png / icon-216.png 与分层图标资源。
"""
import sys
from PIL import Image, ImageDraw, ImageFilter

# 颜色（天空蓝亮色系）
C_WING_HI = (236, 244, 253, 255)   # 近侧翼·亮面
C_WING_MID = (196, 220, 247, 255)  # 近侧翼·暗面
C_WING_LOW = (166, 198, 235, 255)  # 近侧翼·下折面
C_TAIL_HI = (176, 206, 241, 255)
C_TAIL_MID = (124, 166, 219, 255)
C_BODY_L = (140, 179, 226, 255)    # 身体左面
C_BODY_R = (190, 216, 245, 255)    # 身体右面
C_BODY_D = (104, 146, 202, 255)    # 身体底部折面
C_NECK = (110, 152, 208, 255)
C_HEAD = (170, 202, 238, 255)
C_BEAK = (255, 201, 77, 255)
C_BEAK_D = (243, 164, 34, 255)
C_LINE = (255, 255, 255, 150)      # 折痕高光

def poly(d, pts, color):
    d.polygon(pts, fill=color)

def draw_crane(size):
    """在 size×size 上画折纸鹤（内部按 1000 坐标系定义）"""
    S = 1000.0
    k = size / S
    def T(p):
        return (p[0] * k, p[1] * k)
    img = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # ── 远侧尾翼（右上方尖角，在身体后面）──
    tail_tip = (878, 206)
    tail_a = (596, 452)   # 尾翼上缘根（压在身体下面）
    tail_b = (684, 572)   # 尾翼下缘根（压在身体下面）
    tail_mid = (712, 452)
    poly(d, [T(tail_tip), T(tail_a), T(tail_b)], C_TAIL_HI)
    poly(d, [T(tail_tip), T(tail_mid), T(tail_b)], C_TAIL_MID)

    # ── 颈部 + 头 + 喙（左侧），颈头一体多边形 + 明黄折喙 ──
    neck_top = (432, 516)
    head_top = (292, 458)
    beak_base = (238, 506)
    head_bottom = (302, 552)
    neck_bottom = (456, 622)
    poly(d, [T(neck_top), T(head_top), T(beak_base), T(head_bottom), T(neck_bottom)], C_NECK)
    # 头顶小折面（亮）
    poly(d, [T(head_top), T(beak_base), T((256, 520)), T((312, 492))], C_HEAD)
    # 喙（黄，尖端朝左下）
    poly(d, [T(beak_base), T((104, 556)), T((240, 548))], C_BEAK)
    poly(d, [T(beak_base), T((240, 548)), T((190, 530))], C_BEAK_D)

    # ── 身体（中央菱形，两折面）──
    body_top = (612, 430)
    body_right = (742, 566)
    body_bottom = (486, 772)
    body_left = (372, 566)
    poly(d, [T(body_top), T(body_right), T(body_bottom)], C_BODY_R)
    poly(d, [T(body_top), T(body_left), T(body_bottom)], C_BODY_L)
    poly(d, [T(body_left), T((430, 690)), T(body_bottom)], C_BODY_D)

    # ── 近侧大翼（左上方，覆盖在身体前面）──
    wing_tip = (158, 176)
    wing_root_top = (556, 420)
    wing_root_bot = (452, 648)
    wing_low = (258, 470)
    # 上折面（亮）
    poly(d, [T(wing_tip), T(wing_root_top), T(wing_root_bot)], C_WING_HI)
    # 下折面（暗）
    poly(d, [T(wing_tip), T(wing_low), T((300, 560)), T(wing_root_bot)], C_WING_MID)
    # 翼下折面压深
    poly(d, [T(wing_low), T((300, 560)), T(wing_root_bot)], C_WING_LOW)

    # 折痕高光
    d.line([T(wing_tip), T(wing_root_bot)], fill=C_LINE, width=max(1, int(3 * k)))
    d.line([T(body_top), T(body_bottom)], fill=C_LINE, width=max(1, int(3 * k)))
    d.line([T(tail_tip), T(tail_b)], fill=C_LINE, width=max(1, int(2 * k)))
    return img

def background(size):
    """径向渐变：中心暖白 → 边缘天空蓝，左上再叠一团暖光。"""
    center = (255, 254, 248)
    edge = (176, 214, 250)
    g = Image.radial_gradient('L').resize((size, size), Image.LANCZOS)
    # radial_gradient: 中心 0（黑）→ 边缘 255（白）
    bg = Image.new('RGBA', (size, size))
    lu = g.load()
    px = bg.load()
    for y in range(size):
        for x in range(size):
            t = lu[x, y] / 255.0
            t = t ** 0.9
            px[x, y] = (
                int(center[0] + (edge[0] - center[0]) * t),
                int(center[1] + (edge[1] - center[1]) * t),
                int(center[2] + (edge[2] - center[2]) * t),
                255,
            )
    glow = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([0.18*size, 0.10*size, 0.92*size, 0.80*size], fill=(255, 255, 255, 120))
    glow = glow.filter(ImageFilter.GaussianBlur(size // 7))
    return Image.alpha_composite(bg, glow)

def compose(out_size=1024, preview=None):
    SS = out_size * 2 // 1  # 超采样
    crane = draw_crane(SS)
    # 缩放到整体 ~74% 宽，居中
    bbox = crane.split()[3].getbbox()
    crane = crane.crop(bbox)
    tw = int(out_size * 0.76)
    th = round(crane.height * tw / crane.width)
    fg = Image.new('RGBA', (out_size, out_size), (0, 0, 0, 0))
    fg.alpha_composite(crane.resize((tw, th), Image.LANCZOS), ((out_size - tw) // 2, (out_size - th) // 2 - int(out_size*0.01)))
    # 柔和投影
    shm = Image.new('L', (out_size, out_size), 0)
    shm.paste(fg.split()[3], (0, int(out_size * 0.014)))
    shm = shm.filter(ImageFilter.GaussianBlur(out_size // 64)).point(lambda v: int(v * 0.20))
    sh = Image.new('RGBA', (out_size, out_size), (0, 0, 0, 0))
    sh.paste((40, 80, 130, 255), (0, 0), shm)
    fg = Image.alpha_composite(sh, fg)
    bg = background(out_size)
    full = Image.alpha_composite(bg, fg).convert('RGB')
    return bg, fg, full

if __name__ == '__main__':
    bg, fg, full = compose(1024)
    if '--preview' in sys.argv:
        full.save(sys.argv[sys.argv.index('--preview') + 1])
    else:
        base = 'entry/src/main/resources/base/media/'
        fg.save(base + 'hermeshi_fg.png')
        bg.save(base + 'hermeshi_bg.png')
        full.save('AppScope/resources/base/media/app_icon.png')
        full.save('dist/store/icon-1024.png')
        full.resize((216, 216), Image.LANCZOS).save('dist/store/icon-216.png')
        print('icons written')
