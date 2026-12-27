"""Webcam access: raw MJPEG frames and V4L2 controls (Linux)."""

import fcntl
import os
import struct

import cv2
import numpy as np

EXPOSURE_AUTO, EXPOSURE_ABS, DYNAMIC_FPS, GAIN = 0x009A0901, 0x009A0902, 0x009A0903, 0x00980913
MANUAL, AUTO = 1, 3


class Camera:
    def __init__(self, index=0):
        self.fd = os.open(f"/dev/video{index}", os.O_RDWR)
        self.cap = None
        try:
            self.saved = {c: self.get(c) for c in (EXPOSURE_AUTO, EXPOSURE_ABS, DYNAMIC_FPS, GAIN)}
            # A previous process may have died with the short shutter active.
            # Prefer the UVC auto mode when the old manual setting has no provenance.
            if self.saved[EXPOSURE_AUTO] == MANUAL:
                # This webcam's normal values, read on 2026-12-26 before any change.
                self.saved |= {EXPOSURE_AUTO: AUTO, EXPOSURE_ABS: 156, GAIN: 0, DYNAMIC_FPS: 1}
            self.cap = cv2.VideoCapture(index, cv2.CAP_V4L2)
            if not self.cap.isOpened():
                raise RuntimeError("The camera did not open. Is another program using it?")
            self.cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
            self.cap.set(cv2.CAP_PROP_FRAME_WIDTH, 1280)
            self.cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 720)
            self.cap.set(cv2.CAP_PROP_FPS, 30)
            self.cap.set(cv2.CAP_PROP_CONVERT_RGB, 0)
            self.set(DYNAMIC_FPS, 0)
        except Exception:
            self.release()
            raise

    def get(self, ctrl):
        b = bytearray(struct.pack("<Ii", ctrl, 0))
        fcntl.ioctl(self.fd, 0xC008561B, b)
        return struct.unpack("<Ii", b)[1]

    def set(self, ctrl, value):
        fcntl.ioctl(self.fd, 0xC008561C, bytearray(struct.pack("<Ii", ctrl, value)))

    def auto_exposure(self):
        self.set(GAIN, self.saved[GAIN])
        self.set(EXPOSURE_AUTO, AUTO)

    def manual_exposure(self, tenth_ms, gain):
        self.set(EXPOSURE_AUTO, MANUAL)
        self.set(EXPOSURE_ABS, tenth_ms)
        self.set(GAIN, gain)

    def read(self):
        """Return (jpeg bytes, capture time in ms), or (None, 0) on failure."""
        ok, buf = self.cap.read()
        if not ok:
            return None, 0.0
        t = self.cap.get(cv2.CAP_PROP_POS_MSEC)
        raw = np.asarray(buf).tobytes()
        end = raw.rfind(b"\xff\xd9")
        return (raw[: end + 2] if end > 0 else raw), t

    def restore(self):
        # A failed gain or dynamic-FPS write must not prevent the auto-mode write.
        for ctrl, value in [
            (EXPOSURE_AUTO, MANUAL),
            *((c, self.saved[c]) for c in (EXPOSURE_ABS, GAIN, DYNAMIC_FPS, EXPOSURE_AUTO)),
        ]:
            try:
                self.set(ctrl, value)
            except OSError as exc:
                print(f"Could not restore a camera setting: {exc}", flush=True)

    def release(self):
        try:
            if self.cap is not None:
                self.cap.release()
        finally:
            os.close(self.fd)

    def close(self):
        try:
            self.restore()
        finally:
            self.release()


def decode(jpeg, gray=False):
    return cv2.imdecode(
        np.frombuffer(jpeg, np.uint8), cv2.IMREAD_GRAYSCALE if gray else cv2.IMREAD_COLOR
    )
