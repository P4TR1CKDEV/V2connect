"""Generates crisp anti-aliased purple V2connect icons (.ico + .png) with zero external deps."""
import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def encode_png(w: int, h: int, rgba: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(rgba[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )


def dist_seg(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    c1 = vx * wx + vy * wy
    if c1 <= 0:
        return math.hypot(px - ax, py - ay)
    c2 = vx * vx + vy * vy
    if c2 <= c1:
        return math.hypot(px - bx, py - by)
    t = c1 / c2
    return math.hypot(px - (ax + t * vx), py - (ay + t * vy))


def blend(dst, src, a):
    if a <= 0:
        return dst
    if a >= 1:
        return src
    return (
        dst[0] * (1 - a) + src[0] * a,
        dst[1] * (1 - a) + src[1] * a,
        dst[2] * (1 - a) + src[2] * a,
        min(255.0, dst[3] + src[3] * a * (1 - dst[3] / 255.0) + a * 255.0),
    )


def render_icon(size: int) -> bytes:
    buf = bytearray(size * size * 4)
    # Supersample 2x2 for razor-sharp edges
    for y in range(size):
        for x in range(size):
            r_acc = g_acc = b_acc = a_acc = 0.0
            for sy in (0.25, 0.75):
                for sx in (0.25, 0.75):
                    u = (x + sx) / size * 2.0 - 1.0  # -1..1
                    v = (y + sy) / size * 2.0 - 1.0

                    # Rounded squircle shield mask: |u|^4 + |v|^4 <= 0.88^4
                    r4 = (abs(u) ** 4 + abs(v) ** 4) ** 0.25
                    if r4 > 0.94:
                        continue

                    # Gradient background from royal purple (#6D28D9) to vivid violet (#8B5CF6)
                    t = max(0.0, min(1.0, (u + v + 1.4) / 2.8))
                    bg_r = 109 * (1 - t) + 147 * t
                    bg_g = 40 * (1 - t) + 51 * t
                    bg_b = 217 * (1 - t) + 234 * t
                    cr, cg, cb, ca = bg_r, bg_g, bg_b, 255.0

                    # Inner dark obsidian core (#0D1117)
                    if r4 < 0.80:
                        cr, cg, cb = 13.0, 17.0, 23.0
                        # Subtle purple radial glow behind the V emblem
                        rad = math.hypot(u, v)
                        glow = max(0.0, 1.0 - rad / 0.75) ** 2 * 0.32
                        cr = cr * (1 - glow) + 139 * glow
                        cg = cg * (1 - glow) + 92 * glow
                        cb = cb * (1 - glow) + 246 * glow

                    # Crisp white stylized "V" tunnel chevron
                    d_left = dist_seg(u, v, -0.44, -0.32, 0.0, 0.44)
                    d_right = dist_seg(u, v, 0.0, 0.44, 0.44, -0.32)
                    d_v = min(d_left, d_right)
                    if d_v < 0.115:
                        cr, cg, cb = 255.0, 255.0, 255.0

                    # Emerald fast-connect dot accent inside the top of the V (#00E5A0)
                    d_dot = math.hypot(u, v + 0.24)
                    if d_dot < 0.14:
                        cr, cg, cb = 0.0, 229.0, 160.0

                    r_acc += cr
                    g_acc += cg
                    b_acc += cb
                    a_acc += ca

            idx = (y * size + x) * 4
            if a_acc > 0:
                buf[idx] = int(max(0, min(255, r_acc / 4.0)))
                buf[idx + 1] = int(max(0, min(255, g_acc / 4.0)))
                buf[idx + 2] = int(max(0, min(255, b_acc / 4.0)))
                buf[idx + 3] = int(max(0, min(255, a_acc / 4.0)))
    return bytes(buf)


def write_ico(path: str, sizes=(16, 32, 48, 64, 128, 256)):
    pngs = [(s, encode_png(s, s, render_icon(s))) for s in sizes]
    header = struct.pack("<HHH", 0, 1, len(pngs))
    offset = 6 + 16 * len(pngs)
    entries = bytearray()
    payload = bytearray()
    for s, data in pngs:
        dim = 0 if s >= 256 else s
        entries.extend(struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(data), offset))
        payload.extend(data)
        offset += len(data)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(header + entries + payload)


def main():
    win_ico = os.path.join(ROOT, "app", "windows", "runner", "resources", "app_icon.ico")
    write_ico(win_ico)
    print(f"Wrote {win_ico}")

    # Copy for single-file packager too
    pkg_ico = os.path.join(ROOT, "scripts", "packager", "app_icon.ico")
    write_ico(pkg_ico)
    print(f"Wrote {pkg_ico}")

    # Linux 256px PNG
    linux_png = os.path.join(ROOT, "app", "linux", "v2connect.png")
    os.makedirs(os.path.dirname(linux_png), exist_ok=True)
    with open(linux_png, "wb") as f:
        f.write(encode_png(256, 256, render_icon(256)))
    print(f"Wrote {linux_png}")

    # Android mipmap icons
    android_sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, sz in android_sizes.items():
        out = os.path.join(ROOT, "app", "android", "app", "src", "main", "res", folder, "ic_launcher.png")
        os.makedirs(os.path.dirname(out), exist_ok=True)
        with open(out, "wb") as f:
            f.write(encode_png(sz, sz, render_icon(sz)))
        print(f"Wrote {out}")


if __name__ == "__main__":
    main()
