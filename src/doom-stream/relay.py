"""Fan out complete pictures and merge control counters for one native game session."""

import asyncio
from struct import Struct

CONTROL = Struct("!III")


class Viewer:
    def __init__(self):
        self.frames = asyncio.Queue(maxsize=1)
        self.toggles = self.yaw = 0

    def offer(self, frame):
        # A slow Wi-Fi viewer can miss a picture but cannot block the decoder.
        if self.frames.full():
            self.frames.get_nowait()
        self.frames.put_nowait(frame)


class Relay:
    def __init__(self, writer):
        self.writer = writer
        self.viewers = {}
        self.toggles = self.yaw = 0
        self.player = None

    def select(self):
        player = self.viewers.get("phone") or self.viewers.get("desktop")
        if player is not self.player:
            if self.player and not self.writer.is_closing():
                self.writer.write(CONTROL.pack(0, self.toggles, self.yaw))
            self.player = player

    def join(self, name):
        viewer = self.viewers[name] = Viewer()
        self.select()
        return viewer

    def leave(self, name):
        del self.viewers[name]
        self.select()

    def control(self, viewer, data):
        held, toggles, yaw = CONTROL.unpack(data)
        if (held | toggles) >> 24:
            raise ValueError("Unknown key")
        # Each browser has its own cumulative counters. Only changes from
        # the active player count. A handoff must never replay a tap or turn.
        if viewer is self.player:
            self.toggles ^= toggles ^ viewer.toggles
            self.yaw = (self.yaw + yaw - viewer.yaw) & 0xFFFFFFFF
            self.writer.write(CONTROL.pack(held, self.toggles, self.yaw))
        viewer.toggles, viewer.yaw = toggles, yaw
