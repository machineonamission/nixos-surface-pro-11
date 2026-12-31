"""Read-only dump of the display state that matters for HDR (no root needed)."""
import ctypes
import fcntl
import os
import struct

fd = os.open("/dev/dri/card0", os.O_RDWR | os.O_CLOEXEC)
OBJ = {"crtc": 0xCCCCCCCC, "connector": 0xC0C0C0C0, "plane": 0xEEEEEEEE}


def iowr(nr, buf):
    fcntl.ioctl(fd, (3 << 30) | (len(buf) << 16) | (ord("d") << 8) | nr, buf)
    return buf


def cap(c):
    fcntl.ioctl(fd, (1 << 30) | (16 << 16) | (ord("d") << 8) | 0x0D, struct.pack("QQ", c, 1))


def props(oid, kind):
    fmt = "QQIIII"
    b = iowr(0xB9, bytearray(struct.pack(fmt, 0, 0, 0, oid, OBJ[kind], 0)))
    n = struct.unpack(fmt, b)[2]
    ids, vals = (ctypes.c_uint32 * n)(), (ctypes.c_uint64 * n)()
    iowr(0xB9, bytearray(struct.pack(fmt, ctypes.addressof(ids), ctypes.addressof(vals), n, oid, OBJ[kind], 0)))
    out = {}
    for i in range(n):
        p = iowr(0xAA, bytearray(struct.pack("QQII32sII", 0, 0, ids[i], 0, b"", 0, 0)))
        out[struct.unpack("QQII32sII", p)[4].split(b"\0")[0].decode()] = vals[i]
    return out


def blob(bid):
    n = struct.unpack("IIQ", iowr(0xAC, bytearray(struct.pack("IIQ", bid, 0, 0))))[1]
    data = (ctypes.c_uint8 * n)()
    iowr(0xAC, bytearray(struct.pack("IIQ", bid, n, ctypes.addressof(data))))
    return bytes(data)


cap(2)  # universal planes
cap(3)  # atomic

fmt = "QQQQIIIIIIII"
nc, nco, ne = struct.unpack(fmt, iowr(0xA0, bytearray(struct.calcsize(fmt))))[5:8]
crtcs, conns, encs = (ctypes.c_uint32 * nc)(), (ctypes.c_uint32 * nco)(), (ctypes.c_uint32 * ne)()
iowr(0xA0, bytearray(struct.pack(fmt, 0, *map(ctypes.addressof, (crtcs, conns, encs)), 0, nc, nco, ne, 0, 0, 0, 0)))

for c in crtcs:
    p = props(c, "crtc")
    if not p.get("ACTIVE"):
        continue
    print(f"crtc {c}: CTM={p.get('CTM')} GAMMA_LUT={p.get('GAMMA_LUT')}")
    if p.get("CTM"):
        raw = struct.unpack("9Q", blob(p["CTM"]))
        print("  ctm:", [round((-1 if v >> 63 else 1) * (v & ~(1 << 63)) / 2**32, 4) for v in raw])
    if p.get("GAMMA_LUT"):
        lut = list(struct.iter_unpack("HHHH", blob(p["GAMMA_LUT"])))
        for i in (0, 1, 64, 128, 256, 512, 768, 1023):
            print(f"  lut[{i:4}] in={i / 1023:.3f} out=" + " ".join(f"{v / 65535:.4f}" for v in lut[i][:3]))
for c in conns:
    p = props(c, "connector")
    if p.get("CRTC_ID"):
        print(f"connector {c}: Colorspace={p.get('Colorspace')} HDR_OUTPUT_METADATA={p.get('HDR_OUTPUT_METADATA')} link-status={p.get('link-status')}")
        if p.get("HDR_OUTPUT_METADATA"):
            print("  metadata:", blob(p["HDR_OUTPUT_METADATA"]).hex(" "))

n = struct.unpack("QII", iowr(0xB5, bytearray(16)))[1]
ids = (ctypes.c_uint32 * n)()
iowr(0xB5, bytearray(struct.pack("QII", ctypes.addressof(ids), n, 0)))
for pl in ids:
    p = props(pl, "plane")
    if not p.get("FB_ID"):
        continue
    f = "IIIII4I4I4I4x4Q"
    r = struct.unpack(f, iowr(0xCE, bytearray(struct.pack("I", p["FB_ID"]) + bytes(struct.calcsize(f) - 4))))
    print(
        f"plane {pl}: {r[1]}x{r[2]} fourcc={struct.pack('I', r[3]).decode()} modifier={r[17]:#x}"
        f" crtc={p.get('CRTC_W')}x{p.get('CRTC_H')}+{p.get('CRTC_X')}+{p.get('CRTC_Y')} alpha={p.get('alpha')} zpos={p.get('zpos')}"
    )
