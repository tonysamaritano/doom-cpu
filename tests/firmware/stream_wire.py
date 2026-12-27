"""Reassemble the actual MII TX pins, independently of the framebuffer tap."""

import hashlib
import struct
import zlib

from check_nuttx_telnet import BOARD, CLIENT, HOST, PREAMBLE, SERVER, checksum, require


def packet(raw, session=0x12345678):
    require(raw.startswith(PREAMBLE) and 72 <= len(raw) <= 1526, "Bad MII envelope")
    body = raw[8:-4]
    require(zlib.crc32(body) == int.from_bytes(raw[-4:], "little"), "Bad Ethernet CRC")
    # The interface may send control traffic alongside video.
    if body[12:14] == b"\x08\x06":
        return None
    require(body[:14] == HOST + BOARD + b"\x08\x00", "Wrong Ethernet endpoints")
    ip, udp = body[14:34], body[34:]
    require(
        ip[:2] == b"E\x00"
        and ip[12:] == SERVER + CLIENT
        and ip[9] == 17
        and ip[6:8] == b"@\x00"
        and int.from_bytes(ip[2:4], "big") == len(body) - 14
        and checksum(ip) == 0,
        "Bad IPv4 datagram",
    )
    src, dst, length, check = struct.unpack_from("!4H", udp)
    pseudo = SERVER + CLIENT + struct.pack("!HH", 17, length)
    require(
        src == dst == 5027 and length == len(udp) and check and checksum(pseudo + udp) == 0,
        "Bad UDP datagram",
    )
    magic, token, frame, part = struct.unpack_from("!4sIIH", udp, 8)
    require(magic == b"IDX1" and token == session and part <= 50, "Bad stream header")
    require(len(udp) == 22 + (512 if part == 50 else 1280), "Bad part size")
    return frame, part, udp[22:]


def verify(path, palette_file, sha, expected):
    tables = palette_file.read_bytes()
    require(hashlib.sha256(tables).hexdigest() == sha, "Changed native palette stream")
    frame, part = 0, 0
    pixels = bytearray()
    with path.open("rb") as wire:
        for line in wire:
            parsed = packet(bytes.fromhex(line.decode()))
            if parsed is None:
                continue
            f, p, data = parsed
            require(
                (f, p) == (frame, part) and frame < len(expected),
                f"Unexpected frame {f} part {p}, wanted {frame}/{part}",
            )
            if p < 50:
                pixels.extend(data)
                part += 1
                continue
            palette = tables[frame * 512 : (frame + 1) * 512]
            require(
                data[1::2] == palette[::2] and data[::2] == palette[1::2],
                f"Palette mismatch on frame {frame + 1}",
            )
            digest = 2166136261
            for (word,) in struct.iter_unpack("<I", pixels):
                digest = (digest ^ word) * 16777619 & 0xFFFFFFFF
            require(digest == expected[frame], f"Wire image mismatch on frame {frame + 1}")
            frame += 1
            part = 0
            pixels.clear()
    require(frame == len(expected) and not part, f"Incomplete stream at {frame}/{part}")
    print(f"Verified {frame} complete MII frames and palettes, {frame * 51} UDP datagrams")
