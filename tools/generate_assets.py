#!/usr/bin/env python3
"""
Gerador de sprites Pixel Art leves (zero dependencias externas, Python stdlib)
para Floresta Online - estilo RPG 16-bit vibrante inspirado em Sea of Stars.
"""

import math
import os
import struct
import zlib

OUT_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "godot-game",
    "assets",
    "sprites",
)


def write_png(path, width, height, pixels):
    """pixels: list of length width*height, each (r, g, b, a) 0..255."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # filter type 0
        row_start = y * width
        for x in range(width):
            r, g, b, a = pixels[row_start + x]
            raw.extend((r, g, b, a))

    def chunk(tag, data):
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


class Canvas:
    def __init__(self, w, h):
        self.w = w
        self.h = h
        self.px = [(0, 0, 0, 0)] * (w * h)

    def set(self, x, y, color):
        ix, iy = int(x), int(y)
        if 0 <= ix < self.w and 0 <= iy < self.h:
            if color[3] == 255:
                self.px[iy * self.w + ix] = color
            elif color[3] > 0:
                dr, dg, db, da = self.px[iy * self.w + ix]
                sr, sg, sb, sa = color
                fa = sa / 255.0
                ba = da / 255.0
                oa = fa + ba * (1.0 - fa)
                if oa > 0:
                    r = int((sr * fa + dr * ba * (1.0 - fa)) / oa)
                    g = int((sg * fa + dg * ba * (1.0 - fa)) / oa)
                    b = int((sb * fa + db * ba * (1.0 - fa)) / oa)
                    self.px[iy * self.w + ix] = (r, g, b, int(oa * 255))

    def get(self, x, y):
        ix, iy = int(x), int(y)
        if 0 <= ix < self.w and 0 <= iy < self.h:
            return self.px[iy * self.w + ix]
        return (0, 0, 0, 0)

    def rect(self, x, y, w, h, color):
        for yy in range(int(y), int(y + h)):
            for xx in range(int(x), int(x + w)):
                self.set(xx, yy, color)

    def ellipse(self, cx, cy, rx, ry, color):
        for yy in range(int(cy - ry - 1), int(cy + ry + 2)):
            for xx in range(int(cx - rx - 1), int(cx + rx + 2)):
                dx = (xx - cx) / max(rx, 0.1)
                dy = (yy - cy) / max(ry, 0.1)
                if dx * dx + dy * dy <= 1.0:
                    self.set(xx, yy, color)

    def add_outline(self, outline_color=(42, 27, 22, 255)):
        orig = list(self.px)
        for y in range(self.h):
            for x in range(self.w):
                if orig[y * self.w + x][3] > 0:
                    continue
                for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                    if 0 <= nx < self.w and 0 <= ny < self.h:
                        if orig[ny * self.w + nx][3] > 180:
                            self.px[y * self.w + x] = outline_color
                            break

    def blit(self, other, ox, oy):
        for y in range(other.h):
            for x in range(other.w):
                c = other.get(x, y)
                if c[3] > 0:
                    self.set(ox + x, oy + y, c)

    def flip_x(self):
        out = Canvas(self.w, self.h)
        for y in range(self.h):
            for x in range(self.w):
                out.px[y * self.w + (self.w - 1 - x)] = self.px[y * self.w + x]
        return out

    def save(self, filename):
        write_png(os.path.join(OUT_DIR, filename), self.w, self.h, self.px)


# Tons neutros para camadas tintaveis (self_modulate no Godot)
T_HI = (252, 252, 252, 255)
T_MID = (224, 224, 224, 255)
T_SH = (168, 168, 176, 255)
T_DK = (118, 118, 130, 255)
OUTLINE = (44, 28, 24, 255)
OUTLINE_SOFT = (66, 44, 38, 255)

# Detalhes fixos que nao escurecem demais com modulate
TRIM_GOLD = (245, 224, 150, 255)
TRIM_DARK = (108, 92, 84, 255)
TRIM_LIGHT = (242, 242, 246, 255)


def make_char_sheet(draw_frame_fn):
    """Cria spritesheet 4x4 (96x128): 4 direcoes x 4 frames de 24x32."""
    sheet = Canvas(96, 128)
    dirs = ["down", "up", "left", "right"]
    for row, d in enumerate(dirs):
        for col in range(4):
            frame = Canvas(24, 32)
            # Para 'right', desenhamos 'left' e espelhamos para simetria perfeita
            if d == "right":
                draw_frame_fn(frame, "left", col)
                frame = frame.flip_x()
            else:
                draw_frame_fn(frame, d, col)
            sheet.blit(frame, col * 24, row * 32)
    return sheet


def walk_offsets(frame_idx):
    """Retorna (bob_y, left_leg_dy, right_leg_dy, arm_swing)."""
    if frame_idx == 0:
        return (0, 0, 0, 0)
    if frame_idx == 1:
        return (-1, -1, 1, 1)
    if frame_idx == 2:
        return (0, 0, 0, 0)
    return (-1, 1, -1, -1)


def draw_shadow_frame(c, d, f):
    c.ellipse(12, 29, 6.5, 2.5, (20, 24, 18, 95))
    c.ellipse(12, 29, 4.5, 1.5, (15, 20, 14, 120))


def draw_body_frame(c, d, f):
    bob, l_dy, r_dy, swing = walk_offsets(f)
    # Cabeca
    hy = 6 + bob
    c.rect(8, hy, 8, 9, T_MID)
    c.rect(7, hy + 1, 10, 7, T_MID)
    c.rect(8, hy + 1, 7, 3, T_HI)  # luz no topo da testa
    c.rect(8, hy + 7, 8, 2, T_SH)  # sombra do queixo
    # Orelhas
    if d in ("down", "up"):
        c.rect(6, hy + 4, 1, 2, T_SH)
        c.rect(17, hy + 4, 1, 2, T_SH)
    else:
        c.rect(14, hy + 4, 2, 2, T_SH)

    # Pescoco e tronco base
    ty = 15 + bob
    c.rect(10, ty, 4, 2, T_SH)
    c.rect(8, ty + 1, 8, 7, T_MID)

    # Bracos / maos
    if d in ("down", "up"):
        c.rect(6, ty + 2 + swing, 2, 5, T_MID)
        c.set(6, ty + 6 + swing, T_SH)
        c.rect(16, ty + 2 - swing, 2, 5, T_MID)
        c.set(17, ty + 6 - swing, T_SH)
    else:
        # Perfil (olhando para a esquerda)
        c.rect(10 + swing, ty + 2, 3, 5, T_MID)
        c.set(10 + swing, ty + 6, T_SH)

    # Pernas
    ly = 23 + bob
    if d in ("down", "up"):
        c.rect(8, ly + l_dy, 3, 5, T_SH)
        c.rect(13, ly + r_dy, 3, 5, T_SH)
    else:
        c.rect(9 + l_dy, ly, 3, 5, T_SH)
        c.rect(12 + r_dy, ly, 3, 5, T_MID)

    c.add_outline(OUTLINE)


def draw_eyes_frame(c, d, f):
    bob, _, _, _ = walk_offsets(f)
    hy = 6 + bob
    eye_dark = (36, 26, 32, 255)
    eye_hi = (255, 255, 255, 255)
    blush = (232, 130, 120, 110)

    if d == "down":
        # Olhos expressivos estilo RPG 16-bit
        c.rect(9, hy + 4, 2, 3, eye_dark)
        c.set(9, hy + 4, eye_hi)
        c.rect(13, hy + 4, 2, 3, eye_dark)
        c.set(13, hy + 4, eye_hi)
        c.set(8, hy + 6, blush)
        c.set(15, hy + 6, blush)
    elif d == "left":
        c.rect(8, hy + 4, 2, 3, eye_dark)
        c.set(8, hy + 4, eye_hi)
        c.set(10, hy + 6, blush)
    # 'up' nao mostra olhos


def make_outfit_drawer(style):
    def draw(c, d, f):
        bob, l_dy, r_dy, swing = walk_offsets(f)
        ty = 15 + bob
        ly = 23 + bob

        if style == "adventurer":
            # Tunica de aventureiro com cinto e botas
            c.rect(7, ty + 1, 10, 8, T_MID)
            c.rect(8, ty + 1, 8, 2, T_HI)
            c.rect(7, ty + 7, 10, 2, T_SH)
            # Gola clara
            c.rect(10, ty + 1, 4, 2, TRIM_LIGHT)
            # Cinto com fivela dourada
            c.rect(7, ty + 6, 10, 1, TRIM_DARK)
            if d == "down":
                c.rect(11, ty + 6, 2, 1, TRIM_GOLD)
            # Mangas
            if d in ("down", "up"):
                c.rect(6, ty + 2 + swing, 2, 3, T_HI)
                c.rect(16, ty + 2 - swing, 2, 3, T_HI)
            else:
                c.rect(10 + swing, ty + 2, 3, 3, T_HI)
            # Calca e botas
            if d in ("down", "up"):
                c.rect(8, ly + l_dy, 3, 3, T_DK)
                c.rect(13, ly + r_dy, 3, 3, T_DK)
                c.rect(8, ly + 3 + l_dy, 3, 2, TRIM_DARK)
                c.rect(13, ly + 3 + r_dy, 3, 2, TRIM_DARK)
            else:
                c.rect(9 + l_dy, ly, 3, 3, T_DK)
                c.rect(12 + r_dy, ly, 3, 3, T_DK)
                c.rect(9 + l_dy, ly + 3, 3, 2, TRIM_DARK)
                c.rect(12 + r_dy, ly + 3, 3, 2, TRIM_DARK)

        elif style == "knight":
            # Armadura leve com ombreiras e peitoral brilhante
            c.rect(7, ty + 1, 10, 8, T_MID)
            c.rect(8, ty + 2, 8, 4, T_HI)
            # Ombreiras
            if d in ("down", "up"):
                c.rect(5, ty + 1 + swing, 3, 3, T_HI)
                c.rect(16, ty + 1 - swing, 3, 3, T_HI)
            else:
                c.rect(9, ty + 1, 5, 3, T_HI)
            # Detalhe dourado no peitoral
            if d == "down":
                c.rect(11, ty + 3, 2, 3, TRIM_GOLD)
            c.rect(7, ty + 6, 10, 2, TRIM_DARK)
            # Grevas
            if d in ("down", "up"):
                c.rect(8, ly + l_dy, 3, 5, T_SH)
                c.rect(13, ly + r_dy, 3, 5, T_SH)
                c.rect(8, ly + 2 + l_dy, 3, 1, T_HI)
                c.rect(13, ly + 2 + r_dy, 3, 1, T_HI)
            else:
                c.rect(9 + l_dy, ly, 3, 5, T_SH)
                c.rect(12 + r_dy, ly, 3, 5, T_SH)

        elif style == "mage":
            # Manto longo elegante com faixa central dourada
            c.rect(7, ty + 1, 10, 12, T_MID)
            c.rect(6, ty + 8, 12, 5, T_SH)
            c.rect(8, ty + 1, 8, 3, T_HI)
            # Gola / manto superior
            c.rect(7, ty + 1, 10, 2, TRIM_GOLD)
            if d == "down":
                c.rect(11, ty + 2, 2, 10, TRIM_GOLD)
            elif d == "up":
                c.rect(8, ty + 2, 8, 8, T_SH)
            # Mangas largas
            if d in ("down", "up"):
                c.rect(5, ty + 2 + swing, 2, 5, T_MID)
                c.rect(17, ty + 2 - swing, 2, 5, T_MID)
            else:
                c.rect(10 + swing, ty + 2, 4, 5, T_MID)
            # Pontinha dos sapatos
            c.rect(8, ly + 4 + l_dy, 3, 1, TRIM_DARK)
            c.rect(13, ly + 4 + r_dy, 3, 1, TRIM_DARK)

        elif style == "ranger":
            # Colete de explorador da floresta com lenco/capa curta
            c.rect(7, ty + 1, 10, 8, T_MID)
            c.rect(7, ty + 1, 10, 3, T_HI)  # lenco nos ombros
            if d == "up":
                # Capinha curta balancando atras
                c.rect(7, ty + 3, 10, 6, T_SH)
                c.rect(8, ty + 8, 8, 2, T_DK)
            elif d == "down":
                c.rect(9, ty + 3, 6, 4, TRIM_LIGHT)  # camisa interna
                c.rect(7, ty + 3, 2, 5, T_MID)
                c.rect(15, ty + 3, 2, 5, T_MID)
            c.rect(7, ty + 7, 10, 1, TRIM_DARK)
            # Botas de explorador
            if d in ("down", "up"):
                c.rect(8, ly + l_dy, 3, 5, T_SH)
                c.rect(13, ly + r_dy, 3, 5, T_SH)
                c.rect(8, ly + 3 + l_dy, 3, 2, TRIM_DARK)
                c.rect(13, ly + 3 + r_dy, 3, 2, TRIM_DARK)
            else:
                c.rect(9 + l_dy, ly, 3, 5, T_SH)
                c.rect(12 + r_dy, ly, 3, 5, T_SH)

        c.add_outline(OUTLINE)

    return draw


def make_hair_drawer(style):
    def draw(c, d, f):
        bob, _, _, _ = walk_offsets(f)
        hy = 5 + bob

        if style == "spiky":
            # Cabelo espetado estilo heroi RPG (inspirado no loiro da foto)
            c.rect(7, hy, 10, 4, T_MID)
            c.rect(8, hy - 1, 8, 2, T_HI)
            # Pontas espetadas
            c.rect(6, hy - 1, 2, 2, T_HI)
            c.rect(11, hy - 2, 3, 2, T_HI)
            c.rect(16, hy - 1, 2, 2, T_MID)
            if d == "down":
                c.rect(6, hy + 2, 2, 4, T_SH)
                c.rect(16, hy + 2, 2, 4, T_SH)
                c.rect(8, hy + 3, 2, 2, T_MID)
                c.rect(12, hy + 3, 3, 2, T_MID)
            elif d == "up":
                c.rect(7, hy + 2, 10, 7, T_MID)
                c.rect(8, hy + 2, 8, 3, T_HI)
                c.rect(7, hy + 7, 10, 2, T_SH)
            else:  # left
                c.rect(12, hy + 2, 6, 6, T_MID)
                c.rect(15, hy + 1, 3, 3, T_HI)
                c.rect(7, hy + 2, 3, 2, T_HI)

        elif style == "long":
            # Cabelo longo fluido (inspirado na personagem de cabelo azul)
            c.rect(7, hy, 10, 4, T_HI)
            if d == "down":
                c.rect(6, hy + 1, 2, 11, T_MID)
                c.rect(16, hy + 1, 2, 11, T_MID)
                c.rect(6, hy + 9, 2, 4, T_SH)
                c.rect(16, hy + 9, 2, 4, T_SH)
                c.rect(8, hy + 3, 8, 1, T_MID)
                c.rect(7, hy + 2, 2, 3, T_HI)
            elif d == "up":
                c.rect(6, hy + 1, 12, 13, T_MID)
                c.rect(7, hy + 1, 10, 4, T_HI)
                c.rect(6, hy + 10, 12, 4, T_SH)
            else:  # left
                c.rect(11, hy + 1, 7, 13, T_MID)
                c.rect(12, hy + 1, 5, 4, T_HI)
                c.rect(13, hy + 10, 5, 4, T_SH)
                c.rect(7, hy + 2, 3, 3, T_HI)

        elif style == "ponytail":
            # Rabo de cavalo atras (inspirado no personagem alto da foto)
            c.rect(7, hy, 10, 4, T_MID)
            c.rect(8, hy, 8, 2, T_HI)
            if d == "down":
                c.rect(6, hy + 2, 2, 4, T_SH)
                c.rect(16, hy + 2, 2, 4, T_SH)
                c.rect(9, hy + 3, 6, 1, T_MID)
            elif d == "up":
                c.rect(7, hy + 2, 10, 6, T_MID)
                # Rabo de cavalo central
                c.rect(10, hy + 6, 4, 2, TRIM_GOLD)  # elastico
                c.rect(9, hy + 8, 6, 6, T_SH)
                c.rect(10, hy + 8, 4, 4, T_MID)
            else:  # left
                c.rect(12, hy + 1, 5, 6, T_MID)
                c.rect(17, hy + 3, 2, 2, TRIM_GOLD)
                c.rect(18, hy + 4, 3, 6, T_SH)
                c.rect(18, hy + 4, 2, 4, T_MID)

        elif style == "bob":
            # Corte medio com franja lateral charmosa
            c.rect(6, hy, 12, 4, T_HI)
            if d == "down":
                c.rect(6, hy + 2, 2, 7, T_MID)
                c.rect(16, hy + 2, 2, 7, T_MID)
                c.rect(8, hy + 3, 5, 2, T_MID)
                c.rect(13, hy + 3, 3, 1, T_HI)
            elif d == "up":
                c.rect(6, hy + 2, 12, 8, T_MID)
                c.rect(7, hy + 2, 10, 3, T_HI)
                c.rect(6, hy + 8, 12, 2, T_SH)
            else:
                c.rect(11, hy + 2, 7, 8, T_MID)
                c.rect(7, hy + 2, 4, 2, T_HI)

        elif style == "bandana":
            # Cabelo curto com bandana de aventureiro
            c.rect(7, hy, 10, 3, T_HI)
            c.rect(6, hy + 2, 12, 2, TRIM_LIGHT)  # faixa da bandana
            if d == "down":
                c.rect(7, hy + 1, 10, 1, T_MID)
                c.rect(6, hy + 4, 2, 2, T_SH)
                c.rect(16, hy + 4, 2, 2, T_SH)
            elif d == "up":
                c.rect(7, hy + 3, 10, 6, T_MID)
                c.rect(6, hy + 2, 12, 2, TRIM_LIGHT)
                # Pontinhas da bandana atras
                c.rect(14, hy + 4, 2, 4, TRIM_LIGHT)
                c.rect(16, hy + 5, 2, 3, TRIM_LIGHT)
            else:
                c.rect(12, hy + 3, 5, 5, T_MID)
                c.rect(17, hy + 3, 3, 2, TRIM_LIGHT)
                c.rect(18, hy + 5, 2, 2, TRIM_LIGHT)

        c.add_outline(OUTLINE)

    return draw


def generate_characters():
    make_char_sheet(draw_shadow_frame).save("char_shadow.png")
    make_char_sheet(draw_body_frame).save("char_body.png")
    make_char_sheet(draw_eyes_frame).save("char_eyes.png")

    for outfit in ("adventurer", "knight", "mage", "ranger"):
        make_char_sheet(make_outfit_drawer(outfit)).save(f"outfit_{outfit}.png")

    for hair in ("spiky", "long", "ponytail", "bob", "bandana"):
        make_char_sheet(make_hair_drawer(hair)).save(f"hair_{hair}.png")


def hash2d(x, y, seed=0):
    n = (x * 374761393 + y * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return (n ^ (n >> 16)) / 4294967295.0


def generate_environment():
    # 1. Grama vibrante (inspirada no verde quente da imagem)
    g1 = Canvas(32, 32)
    g_base = (118, 166, 62, 255)
    g_hi = (146, 192, 74, 255)
    g_sh = (92, 138, 48, 255)
    g_dk = (70, 110, 38, 255)
    for y in range(32):
        for x in range(32):
            v = hash2d(x, y, 11)
            c = g_base
            if v > 0.84:
                c = g_hi
            elif v < 0.16:
                c = g_sh
            g1.set(x, y, c)
    # Tufinhos de grama
    for tx, ty in ((5, 7), (19, 12), (10, 24), (26, 22)):
        g1.set(tx, ty, g_dk)
        g1.set(tx + 1, ty, g_dk)
        g1.set(tx, ty - 1, g_hi)
        g1.set(tx + 2, ty - 1, g_hi)
    g1.save("tile_grass.png")

    # 2. Grama com florzinhas silvestres
    g2 = Canvas(32, 32)
    g2.blit(g1, 0, 0)
    for fx, fy, fc in (
        (8, 10, (255, 250, 220, 255)),
        (22, 18, (255, 225, 110, 255)),
        (14, 26, (255, 250, 220, 255)),
    ):
        g2.set(fx, fy, fc)
        g2.set(fx + 1, fy, fc)
        g2.set(fx, fy - 1, (255, 255, 255, 255))
        g2.set(fx, fy + 1, g_dk)
    g2.save("tile_grass_flowers.png")

    # 3. Caminho de terra arenosa clara (exatamente como o caminho da imagem!)
    p = Canvas(32, 32)
    p_base = (212, 192, 146, 255)
    p_hi = (228, 212, 170, 255)
    p_sh = (188, 166, 122, 255)
    p_peb = (160, 138, 98, 255)
    for y in range(32):
        for x in range(32):
            v = hash2d(x, y, 27)
            c = p_base
            if v > 0.80:
                c = p_hi
            elif v < 0.20:
                c = p_sh
            p.set(x, y, c)
    for px, py in ((6, 9), (21, 5), (15, 22), (27, 25)):
        p.rect(px, py, 2, 1, p_peb)
        p.set(px, py - 1, p_hi)
    p.save("tile_path.png")

    # 4. Agua cristalina verde-azulada do lago da floresta
    w = Canvas(32, 32)
    w_base = (30, 88, 92, 255)
    w_mid = (42, 114, 116, 255)
    w_hi = (128, 206, 196, 255)
    for y in range(32):
        for x in range(32):
            wave = math.sin((x + y * 0.5) * 0.45)
            w.set(x, y, w_mid if wave > 0.2 else w_base)
    for rx, ry in ((4, 8), (18, 16), (9, 25), (22, 6)):
        w.rect(rx, ry, 5, 1, w_hi)
    w.save("tile_water.png")

    # 5. Arvore frondosa com tronco claro de betula/carvalho (igual a da esquerda na foto!)
    tree = Canvas(64, 80)
    # Sombra no chao
    tree.ellipse(32, 72, 20, 6, (26, 38, 22, 110))
    # Tronco claro estilo betula com manchas escuras
    tree.rect(26, 42, 12, 30, (226, 214, 196, 255))
    tree.rect(26, 42, 3, 30, (186, 170, 152, 255))
    tree.rect(35, 42, 3, 30, (152, 134, 118, 255))
    # Raizes
    tree.rect(23, 68, 4, 4, (196, 180, 162, 255))
    tree.rect(37, 68, 4, 4, (158, 140, 122, 255))
    # Marcas de casca de betula
    for by in (47, 53, 59, 64):
        tree.rect(29, by, 4, 1, (96, 82, 72, 255))
        tree.rect(33, by + 2, 3, 1, (96, 82, 72, 255))
    # Copa em camadas (sombra -> medio -> iluminado -> brilho topo)
    leaf_dk = (34, 68, 34, 255)
    leaf_md = (62, 116, 44, 255)
    leaf_lt = (108, 164, 56, 255)
    leaf_hi = (164, 206, 82, 255)
    clusters = [
        (32, 34, 24, 18),
        (19, 32, 15, 13),
        (45, 32, 15, 13),
        (24, 20, 15, 13),
        (40, 21, 14, 12),
        (32, 15, 16, 12),
    ]
    for cx, cy, rx, ry in clusters:
        tree.ellipse(cx, cy + 3, rx, ry, leaf_dk)
    for cx, cy, rx, ry in clusters:
        tree.ellipse(cx, cy, rx - 1, ry - 1, leaf_md)
    for cx, cy, rx, ry in clusters:
        tree.ellipse(cx - 2, cy - 3, rx - 4, ry - 4, leaf_lt)
    for cx, cy, rx, ry in ((24, 16, 8, 6), (34, 11, 9, 5), (42, 18, 7, 5), (17, 26, 6, 5)):
        tree.ellipse(cx, cy, rx, ry, leaf_hi)
    tree.add_outline((32, 28, 22, 255))
    tree.save("tree_birch_oak.png")

    # 6. Pinheiro / arvore complementar
    pine = Canvas(48, 72)
    pine.ellipse(24, 65, 15, 5, (24, 36, 22, 105))
    pine.rect(20, 48, 8, 18, (118, 78, 52, 255))
    pine.rect(25, 48, 3, 18, (86, 54, 36, 255))
    for i, (w_half, y_top, h_tier) in enumerate(((19, 36, 18), (15, 22, 18), (11, 10, 16))):
        for dy in range(h_tier):
            span = int(w_half * (dy + 3) / (h_tier + 2))
            for dx in range(-span, span + 1):
                c = (44, 92, 46, 255)
                if dy < h_tier * 0.45 and dx < span * 0.35:
                    c = (94, 152, 62, 255)
                elif dy > h_tier * 0.72:
                    c = (28, 60, 34, 255)
                pine.set(24 + dx, y_top + dy, c)
    pine.add_outline((28, 26, 22, 255))
    pine.save("tree_pine.png")

    # 7. Arbusto com frutinhas vermelhas (igual ao arbusto ao lado dos personagens na foto!)
    bush = Canvas(32, 28)
    bush.ellipse(16, 23, 13, 4, (24, 36, 22, 95))
    for cx, cy, rx, ry in ((11, 16, 9, 8), (21, 16, 9, 8), (16, 12, 10, 8)):
        bush.ellipse(cx, cy + 2, rx, ry, (30, 62, 34, 255))
        bush.ellipse(cx, cy, rx - 1, ry - 1, (54, 106, 46, 255))
        bush.ellipse(cx - 2, cy - 2, rx - 4, ry - 4, (98, 154, 58, 255))
    # Frutinhas vermelhas brilhantes
    for bx, by in ((9, 13), (15, 9), (21, 12), (13, 17), (19, 18), (24, 15)):
        bush.rect(bx, by, 2, 2, (206, 46, 48, 255))
        bush.set(bx, by, (255, 136, 118, 255))
    bush.add_outline((30, 26, 22, 255))
    bush.save("bush_berries.png")

    # 8. Pedras quentes com musgo (tons terrosos da foto)
    rock = Canvas(36, 28)
    rock.ellipse(18, 23, 14, 4, (28, 32, 22, 95))
    for cx, cy, rx, ry in ((13, 16, 10, 8), (23, 17, 9, 7), (18, 13, 8, 7)):
        rock.ellipse(cx, cy + 1, rx, ry, (118, 76, 54, 255))
        rock.ellipse(cx, cy, rx - 1, ry - 1, (164, 114, 82, 255))
        rock.ellipse(cx - 2, cy - 2, rx - 4, ry - 4, (206, 158, 116, 255))
    # Musgo no topo
    rock.ellipse(15, 8, 5, 2, (116, 168, 62, 255))
    rock.ellipse(23, 11, 4, 2, (94, 144, 52, 255))
    rock.add_outline((46, 30, 24, 255))
    rock.save("rock_moss.png")

    # 9. Paredao rochoso norte (clima de penhasco acolhedor da foto)
    cliff = Canvas(64, 64)
    for bx in (12, 32, 52):
        cliff.ellipse(bx, 42, 16, 20, (116, 74, 52, 255))
        cliff.ellipse(bx, 34, 15, 18, (158, 106, 74, 255))
        cliff.ellipse(bx - 2, 26, 12, 13, (196, 144, 102, 255))
    cliff.rect(0, 0, 64, 18, (96, 146, 52, 255))
    cliff.rect(0, 0, 64, 11, (124, 174, 66, 255))
    for fx in range(4, 62, 8):
        cliff.ellipse(fx, 18, 6, 4, (84, 132, 46, 255))
        cliff.ellipse(fx, 15, 5, 3, (132, 184, 70, 255))
    cliff.save("cliff_wall.png")

    # 10. Lanterna acolhedora com luz amarela quente
    lan = Canvas(32, 48)
    # Halo de luz suave
    for y in range(48):
        for x in range(32):
            d = math.hypot(x - 16, y - 16)
            if d < 15:
                a = int((1.0 - d / 15.0) * 105)
                lan.set(x, y, (255, 214, 112, a))
    # Poste de madeira
    lan.ellipse(16, 43, 6, 2, (24, 28, 20, 100))
    lan.rect(14, 18, 4, 25, (112, 74, 48, 255))
    lan.rect(14, 18, 1, 25, (148, 102, 68, 255))
    lan.rect(11, 10, 10, 3, (88, 56, 38, 255))
    lan.rect(13, 13, 6, 7, (255, 224, 128, 255))
    lan.rect(14, 14, 4, 5, (255, 248, 208, 255))
    lan.rect(12, 20, 8, 2, (88, 56, 38, 255))
    lan.save("lantern.png")

    # 11. Area de Spawn (circulo de pedras antigas com runas suaves)
    sp = Canvas(112, 76)
    sp.ellipse(56, 38, 50, 32, (164, 148, 118, 155))
    sp.ellipse(56, 38, 43, 27, (194, 178, 142, 195))
    sp.ellipse(56, 38, 31, 19, (218, 204, 164, 210))
    # Anel luminoso suave no centro do spawn
    for deg in range(0, 360, 6):
        rad = math.radians(deg)
        px = 56 + math.cos(rad) * 37
        py = 38 + math.sin(rad) * 23
        sp.rect(px - 2, py - 1, 4, 3, (142, 130, 108, 220))
        sp.set(px - 1, py - 1, (220, 210, 186, 230))
    for deg in range(0, 360, 15):
        rad = math.radians(deg)
        px = 56 + math.cos(rad) * 22
        py = 38 + math.sin(rad) * 13
        sp.rect(px - 1, py - 1, 2, 2, (150, 226, 170, 185))
    # Pedra central
    sp.ellipse(56, 38, 10, 6, (150, 226, 170, 90))
    sp.ellipse(56, 38, 5, 3, (230, 255, 225, 160))
    sp.save("spawn_circle.png")

    # 12. Placa de madeira
    sign = Canvas(24, 32)
    sign.ellipse(12, 28, 6, 2, (24, 32, 20, 90))
    sign.rect(10, 16, 4, 12, (112, 74, 48, 255))
    sign.rect(4, 7, 16, 10, (156, 106, 68, 255))
    sign.rect(5, 8, 14, 2, (188, 134, 88, 255))
    sign.rect(6, 11, 10, 1, (86, 56, 38, 255))
    sign.rect(6, 13, 8, 1, (86, 56, 38, 255))
    sign.add_outline((44, 28, 22, 255))
    sign.save("signpost.png")


def generate_tycoon_and_weapons():
    # 1. Piso de pedra da base (muda o layout da area ao reivindicar!)
    fl = Canvas(32, 32)
    for y in range(32):
        for x in range(32):
            v = hash2d(x, y, 71)
            c = (158, 154, 144, 255)
            if v > 0.8:
                c = (176, 172, 162, 255)
            elif v < 0.2:
                c = (138, 134, 126, 255)
            fl.set(x, y, c)
    # Juntas de lajotas
    for i in range(32):
        fl.set(i, 0, (112, 108, 100, 255))
        fl.set(i, 16, (112, 108, 100, 255))
        fl.set(0 if i < 16 else 16, i, (112, 108, 100, 255))
    fl.save("tycoon_floor_stone.png")

    # 2. Piso de madeira polida para novos comodos (Sala de Armas / Oficina / Quarto)
    wd = Canvas(32, 32)
    for y in range(32):
        plank = (y // 8) % 2
        for x in range(32):
            v = hash2d(x, y, 91)
            base = (152, 104, 66, 255) if plank == 0 else (140, 94, 58, 255)
            if v > 0.82:
                base = (172, 122, 78, 255)
            elif v < 0.16:
                base = (122, 80, 48, 255)
            wd.set(x, y, base)
        if y % 8 == 0:
            for x in range(32):
                wd.set(x, y, (94, 60, 36, 255))
    wd.save("tycoon_floor_room.png")

    # 3. Esteira animada (4 frames horizontais em spritesheet 128x24 -> 32x24 por frame)
    conv = Canvas(128, 24)
    for f in range(4):
        ox = f * 32
        conv.rect(ox, 2, 32, 20, (62, 66, 74, 255))
        conv.rect(ox, 2, 32, 2, (116, 122, 132, 255))
        conv.rect(ox, 20, 32, 2, (42, 46, 52, 255))
        conv.rect(ox, 4, 32, 16, (76, 82, 92, 255))
        # Setas amarelas deslizando na esteira
        shift = f * 4
        for base_x in range(-8, 36, 16):
            cx = base_x + shift
            for dy in range(-5, 6):
                px = cx + (5 - abs(dy))
                if 0 <= px < 32:
                    conv.set(ox + px, 12 + dy, (236, 198, 78, 255))
                if 0 <= px - 1 < 32:
                    conv.set(ox + px - 1, 12 + dy, (192, 154, 52, 255))
    conv.save("tycoon_conveyor.png")

    # 4. Dropper / Maquina de Producao (32x32)
    dr = Canvas(32, 32)
    dr.ellipse(16, 28, 13, 4, (22, 26, 20, 95))
    dr.rect(4, 10, 24, 18, (96, 106, 118, 255))
    dr.rect(5, 11, 22, 6, (132, 144, 158, 255))
    dr.rect(8, 4, 16, 8, (158, 116, 68, 255))
    dr.rect(10, 5, 12, 3, (204, 158, 98, 255))
    # Bocal de saida
    dr.rect(24, 15, 6, 8, (58, 64, 72, 255))
    dr.rect(10, 18, 10, 6, (44, 50, 58, 255))
    dr.rect(12, 20, 6, 2, (98, 232, 128, 255))  # LED verde ligado
    dr.add_outline((34, 28, 26, 255))
    dr.save("tycoon_dropper.png")

    # 5. Upgrader (Arco Dourado de Melhoria sobre a esteira - 28x36)
    up = Canvas(28, 36)
    up.rect(3, 8, 5, 24, (196, 152, 54, 255))
    up.rect(20, 8, 5, 24, (196, 152, 54, 255))
    up.rect(3, 4, 22, 7, (234, 194, 82, 255))
    up.rect(9, 10, 10, 18, (110, 228, 255, 115))  # feixe magico azul
    up.rect(12, 2, 4, 4, (124, 242, 255, 255))
    up.add_outline((42, 30, 20, 255))
    up.save("tycoon_upgrader.png")

    # 6. Coletor de Ouro / Bau (32x32)
    co = Canvas(32, 32)
    co.ellipse(16, 28, 13, 4, (22, 26, 20, 95))
    co.rect(5, 12, 22, 15, (146, 92, 48, 255))
    co.rect(6, 13, 20, 4, (186, 126, 68, 255))
    co.rect(5, 16, 22, 2, (236, 196, 74, 255))
    co.rect(13, 15, 6, 5, (248, 214, 96, 255))
    co.rect(8, 8, 16, 5, (246, 204, 68, 255))  # moedas brilhando no topo
    co.rect(10, 7, 4, 3, (255, 242, 164, 255))
    co.rect(17, 7, 5, 3, (255, 242, 164, 255))
    co.add_outline((42, 28, 22, 255))
    co.save("tycoon_collector.png")

    # 7. Parede da base (32x28)
    wl = Canvas(32, 28)
    wl.rect(0, 6, 32, 20, (122, 116, 108, 255))
    wl.rect(0, 4, 32, 6, (164, 158, 146, 255))
    wl.rect(0, 14, 32, 2, (86, 80, 74, 255))
    wl.rect(14, 6, 2, 10, (86, 80, 74, 255))
    wl.rect(4, 16, 2, 10, (86, 80, 74, 255))
    wl.rect(24, 16, 2, 10, (86, 80, 74, 255))
    wl.add_outline((38, 30, 26, 255))
    wl.save("tycoon_wall.png")

    # 8. Cama / Ponto de Renascimento na Base (32x32)
    bd = Canvas(32, 32)
    bd.rect(5, 7, 22, 20, (132, 84, 52, 255))
    bd.rect(7, 9, 18, 6, (244, 240, 226, 255))  # travesseiro
    bd.rect(7, 15, 18, 10, (194, 58, 58, 255))  # cobertor vermelho aconchegante
    bd.rect(7, 15, 18, 3, (226, 92, 82, 255))
    bd.add_outline((42, 28, 22, 255))
    bd.save("tycoon_bed.png")

    # 9. Itens que deslizam na esteira (12x12)
    it1 = Canvas(12, 12)
    it1.rect(2, 3, 8, 6, (166, 112, 66, 255))
    it1.rect(3, 4, 6, 2, (206, 152, 96, 255))
    it1.add_outline((42, 28, 22, 255))
    it1.save("tycoon_item_wood.png")

    it2 = Canvas(12, 12)
    it2.ellipse(6, 6, 4, 4, (78, 204, 246, 255))
    it2.rect(4, 4, 2, 2, (214, 248, 255, 255))
    it2.add_outline((28, 52, 72, 255))
    it2.save("tycoon_item_crystal.png")

    it3 = Canvas(12, 12)
    it3.rect(2, 3, 8, 6, (244, 198, 58, 255))
    it3.rect(3, 4, 6, 2, (255, 242, 152, 255))
    it3.add_outline((84, 54, 18, 255))
    it3.save("tycoon_item_gold.png")

    # 10. Armas PvP (18x18 pixel art nitido para mao do personagem e icone!)
    # Faca de Caca
    kn = Canvas(18, 18)
    for i in range(6):
        kn.rect(8 + i, 9 - i, 2, 2, (226, 234, 244, 255))
        kn.set(8 + i, 9 - i, (255, 255, 255, 255))
    kn.rect(6, 10, 3, 2, (196, 152, 62, 255))  # guarda
    kn.rect(4, 12, 3, 3, (118, 72, 46, 255))  # cabo
    kn.add_outline((32, 24, 22, 255))
    kn.save("weapon_knife.png")

    # Espada de Ferro
    sw = Canvas(18, 18)
    for i in range(9):
        sw.rect(7 + i, 10 - i, 2, 2, (212, 224, 238, 255))
        sw.set(7 + i, 10 - i, (252, 254, 255, 255))
    sw.rect(4, 9, 6, 2, (232, 188, 68, 255))
    sw.rect(6, 11, 2, 4, (232, 188, 68, 255))
    sw.rect(3, 12, 3, 3, (112, 68, 44, 255))
    sw.add_outline((32, 24, 22, 255))
    sw.save("weapon_sword.png")

    # Machado da Floresta
    ax = Canvas(18, 18)
    for i in range(10):
        ax.rect(4 + i, 13 - i, 2, 2, (132, 84, 52, 255))
    ax.rect(9, 2, 6, 6, (186, 198, 212, 255))
    ax.rect(12, 3, 3, 5, (236, 244, 252, 255))
    ax.add_outline((32, 24, 22, 255))
    ax.save("weapon_axe.png")

    # Cajado Arcano
    st = Canvas(18, 18)
    for i in range(10):
        st.rect(4 + i, 13 - i, 2, 2, (124, 78, 152, 255))
    st.ellipse(13, 4, 3, 3, (96, 218, 255, 255))
    st.rect(12, 3, 2, 2, (235, 252, 255, 255))
    st.add_outline((34, 22, 48, 255))
    st.save("weapon_staff.png")

    # Efeito de corte (slash 24x24)
    sl = Canvas(24, 24)
    for deg in range(-55, 56, 4):
        rad = math.radians(deg)
        for r in (7, 8, 9, 10):
            px = 10 + math.cos(rad) * r
            py = 12 + math.sin(rad) * r
            c = (255, 250, 224, 235) if r >= 9 else (255, 214, 112, 185)
            sl.set(px, py, c)
    sl.save("slash_fx.png")


if __name__ == "__main__":
    os.makedirs(OUT_DIR, exist_ok=True)
    generate_characters()
    generate_environment()
    generate_tycoon_and_weapons()
    files = sorted(os.listdir(OUT_DIR))
    total_kb = sum(os.path.getsize(os.path.join(OUT_DIR, f)) for f in files) / 1024.0
    print(f"Gerados {len(files)} sprites pixel-art em {OUT_DIR} ({total_kb:.1f} KB total!)")
