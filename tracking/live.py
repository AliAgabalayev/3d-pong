"""Comb tracker. Run with --replay history/<folder> --stage short-fast [--loop]."""

import argparse
import json
import signal
import socket
import time
from collections import deque
from pathlib import Path
from threading import Condition, Event, Thread

import cv2
import numpy as np

from camera import Camera, decode
from tracker import Tracker


def replay(folder, stage, loop, stop):
    rows = np.loadtxt(folder / (stage + ".csv"), delimiter=",", skiprows=1, ndmin=2)
    with (folder / (stage + ".mjpeg")).open("rb") as f:
        while not stop.is_set():
            origin = time.monotonic()
            for i, (stamp, offset, n) in enumerate(rows):
                f.seek(int(offset))
                jpeg = f.read(int(n))
                t = origin + (stamp - rows[0, 0]) / 1000
                if stop.wait(t - time.monotonic()):
                    return
                yield t, jpeg, i == 0
            if not loop or stop.wait(1 / 30):
                return


class Exposure:
    """Short exposure priority. Wait for controls to settle between adjustments."""

    def __init__(self):
        self.value = 30
        self.settle = 9
        self.samples = []
        self.missing = 0
        self.good = False
        self.direction = 1

    def update(self, packet):
        if self.settle:
            self.settle -= 1
            return self.value
        if packet["state"] == "tracked":
            self.good = True
            self.samples.append(packet["light"])
            self.missing = 0
        else:
            self.missing += 1
        # At 30 Hz hold the working value for four seconds. On startup
        # look sooner, then step gradually without jumping from 8 to 1.5 ms.
        if self.missing >= (120 if self.good else 60):
            if self.value >= 80:
                self.direction = -1
            elif self.value <= 15:
                self.direction = 1
            value = min(80, max(15, self.value + 10 * self.direction))
        elif len(self.samples) >= 10:
            lo, hi = np.percentile(self.samples, [35, 80])
            value = self.value
            if hi >= 235 and lo > 80:
                value = max(15, round(value * 0.75))
            elif lo < 72 and hi < 175:
                value = min(80, round(value * 1.35))
            elif lo > 155:
                value = max(15, round(value * 0.85))
        else:
            return self.value
        self.samples.clear()
        self.missing = 0
        if value != self.value:
            self.value = value
            self.settle = 10
        return value


class Latest:
    """A one-slot mailbox. Only the reader thread touches the camera."""

    def __init__(self, args, stop):
        self.args, self.stop = args, stop
        self.ready = Condition()
        self.item = self.error = None
        self.done = False
        self.exposure = 30
        self.dropped = 0
        self.active = None
        self.retry = Event()

    def camera(self):
        while not self.stop.is_set():
            try:
                self.retry.clear()
                cam = Camera(self.args.camera)
                self.active = cam
                try:
                    applied = None
                    previous = -float("inf")
                    read_at = 0.0
                    while not self.stop.is_set() and not self.retry.is_set():
                        if applied != self.exposure:
                            applied = self.exposure
                            cam.manual_exposure(applied, 100)
                        jpeg, stamp = cam.read()
                        now = time.monotonic()
                        if not jpeg:
                            raise RuntimeError("No frame from the camera.")
                        t = stamp / 1000
                        if not 0 <= now - t < 1:
                            t = now
                        # Coarse or stale device stamps can repeat. Preserve
                        # cadence with elapsed monotonic read time on those frames.
                        if t - previous < 0.008:
                            t = min(now, previous + (now - read_at))
                        previous, read_at = t, now
                        yield t, jpeg, False
                finally:
                    self.active = None
                    cam.close()
            except Exception as exc:  # noqa: BLE001 - backend errors are recoverable
                print(f"Camera error: {exc}", flush=True)
            if not self.stop.is_set():
                yield time.monotonic(), None, False
                self.stop.wait(1.0)

    def read(self):
        a = self.args
        source = replay(a.replay, a.stage, a.loop, self.stop) if a.replay else self.camera()
        try:
            for t, jpeg, reset in source:
                with self.ready:
                    if self.item:
                        self.dropped += 1
                        reset |= self.item[2]
                    self.item = t, jpeg, reset
                    self.ready.notify()
        except Exception as exc:  # noqa: BLE001 - re-raised on the processing thread
            self.error = exc
        finally:
            with self.ready:
                self.done = True
                self.ready.notify()

    def __iter__(self):
        received = time.monotonic()
        while not self.stop.is_set():
            with self.ready:
                self.ready.wait_for(lambda: self.item or self.done, timeout=1 / 30)
                if self.item:
                    item, self.item = self.item, None
                    if item[1] is not None:
                        received = time.monotonic()
                    else:
                        received = -float("inf")
                elif self.done:
                    if self.error:
                        raise self.error
                    return
                elif not self.args.replay and time.monotonic() - received >= 0.25:
                    # Independent of cap.read, including a driver stuck in ioctl.
                    item = time.monotonic(), None, False
                else:
                    continue
            yield item


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--camera", type=int, default=0)
    ap.add_argument("--replay", type=Path)
    ap.add_argument("--stage", default="short-fast")
    ap.add_argument("--loop", action="store_true")
    ap.add_argument("--port", type=int, default=47800)
    args = ap.parse_args()
    cv2.setNumThreads(3)
    stop = Event()
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, lambda *_: stop.set())
    frames = Latest(args, stop)
    worker = Thread(target=frames.read, daemon=True)
    tracker = Tracker()
    times = deque(maxlen=10000)
    preview = 0
    exposure = Exposure()
    last = -float("inf")
    camera_error = False
    corrupt = 0
    good_at = -float("inf")
    worker.start()
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            for seq, (t, jpeg, reset) in enumerate(frames):
                start = time.monotonic()
                if t <= last:
                    t = max(start, last + 1e-6)
                last = t
                try:
                    gray = decode(jpeg, gray=True) if jpeg else None
                except cv2.error:
                    gray = None
                if gray is None and not args.replay:
                    # A single corrupt JPEG needn't take the stream offline.
                    corrupt = corrupt + 1 if jpeg else 0
                    if 0 < corrupt < 3:
                        continue
                    if corrupt >= 3:
                        frames.retry.set()
                    camera_error = True
                    p = tracker.motion.packet(t, failed=True)
                    p.update(light=0, hint="camera_error")
                else:
                    corrupt = 0
                    # A short hiccup keeps the track; only a real outage starts over.
                    if reset or (camera_error and t - good_at > 1.0):
                        tracker = Tracker()
                    camera_error = False
                    good_at = t
                    p = tracker.update(gray, t)
                    if not args.replay:
                        frames.exposure = exposure.update(p)
                p.update(v=1, seq=seq, t=t, age_ms=(time.monotonic() - t) * 1000)
                sock.sendto(json.dumps(p, allow_nan=False).encode(), ("127.0.0.1", args.port))
                if gray is not None and t >= preview:
                    thumb = cv2.resize(gray, (320, 180), interpolation=cv2.INTER_AREA)
                    data = cv2.imencode(".jpg", cv2.flip(thumb, 1), [cv2.IMWRITE_JPEG_QUALITY, 75])[1]
                    sock.sendto(data, ("127.0.0.1", args.port + 1))
                    preview = max(t, preview) + 0.095
                times.append((time.monotonic() - start) * 1000)
    finally:
        stop.set()
        worker.join(timeout=0.45)
        # Never release a VideoCapture concurrently with a blocked read.
        # The control descriptor is independent of the streaming descriptor.
        cam = frames.active
        if worker.is_alive() and cam is not None:
            if hasattr(cam, "restore"):
                cam.restore()
            else:
                cam.close()
        if times:
            p50, p95 = np.percentile(times, [50, 95])
            print(f"n={len(times)} p50={p50:.2f} p95={p95:.2f} ms dropped={frames.dropped}")


if __name__ == "__main__":
    main()
