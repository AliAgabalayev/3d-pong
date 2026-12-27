"""Causal comb pose filter. Positions are metres in the player's frame."""

import cv2
import numpy as np

from markers import FACE_OF, FACES, approx_camera, detect, make_detector
from strip import align, bright_pair, compatible, glare_centre, read_squares, select
from tilt_fit import fit

PLAYER = np.diag([-1.0, -1.0, 1.0])
BRIDGE = 0.112  # about three frames. Never extrapolate across a camera stall.


def rotation(v):
    return cv2.Rodrigues(v)[0]


def delta(a, b):
    return cv2.Rodrigues(a @ b.T)[0].ravel()


def limit(v, size):
    return v * min(1.0, size / (np.linalg.norm(v) + 1e-9))


def solutions(found, K):
    name = FACE_OF[next(iter(found))]
    face = name.split("-")[1]
    obj = np.concatenate([FACES[name][i] for i in found]).astype("d")
    img = np.concatenate(list(found.values())).astype("d")
    n, rv, tv, err = cv2.solvePnPGeneric(obj, img, K, None, flags=cv2.SOLVEPNP_IPPE)
    for j in range(n):
        xyz = PLAYER @ tv[j].ravel()
        R = PLAYER @ rotation(rv[j])
        if not 0.42 < xyz[2] < 2.35 or not err[j, 0] < 2.6 or R[:, 2] @ xyz > 0:
            continue
        if face == "back":
            R[:, 1:] *= -1
        if np.isfinite(R).all():
            yield face, xyz, R, float(err[j, 0])


class Motion:
    def __init__(self):
        self.last = -np.inf
        self.pos = np.array([0.0, 0.0, 1.1])
        self.vel = np.zeros(3)
        self.R = np.array([[0.0, -1.0, 0.0], [-1.0, 0.0, 0.0], [0.0, 0.0, -1.0]])
        self.spin = np.zeros(3)
        self.face = "front"
        self.conf = 0.0
        self.normal_conf = 0.0
        self.evidence = 0.0
        self.reentry = False
        self.instant = self.vel
        self.held = self.pos, self.R

    def forecast(self, dt):
        # Coast briefly, then brake. An indefinitely linear swing overshoots the turn.
        travel = min(dt, 0.045) + 0.055 * (1 - np.exp(-max(0.0, dt - 0.045) / 0.055))
        pos = self.pos + self.vel * travel
        pos[2] = np.clip(self.pos[2] + self.vel[2] * min(travel, 0.052), 0.42, 2.35)
        return pos, rotation(self.spin * travel) @ self.R

    def resolve(self, poses, scores, basis, dt):
        # Order by continuity. Image evidence is signed relative to the
        # current branch, even if IPPE swaps the order from frame to frame.
        if (
            basis is not None
            and len(poses) == 2
            and np.linalg.norm(delta(poses[1][2], basis)) < np.linalg.norm(delta(poses[0][2], basis))
        ):
            poses.reverse()
            if scores is not None:
                scores = scores[::-1]
        if dt > BRIDGE:
            self.evidence = 0.0
        if len(poses) < 2:
            self.normal_conf = 0.35
            return poses[0], False
        separation = np.linalg.norm(delta(poses[0][2], poses[1][2]))
        if separation < 0.30:
            self.evidence = 0.0
            self.normal_conf = 0.45
            return poses[0], False
        margin = 0.0
        if scores is not None:
            margin = (scores[0] - scores[1]) * np.clip((max(scores) - 0.51) / 0.18, 0, 1)
        residual = np.clip(poses[1][3] - poses[0][3], -0.5, 0.5)
        vote = margin + 0.014 * residual
        # A full strip with strong perspective can decide immediately.
        # Otherwise require sustained preference, especially near rest.
        self.evidence = 0.65 * self.evidence + np.clip(vote, -0.04, 0.04)
        moving = np.linalg.norm(self.vel) > 0.4 or np.linalg.norm(self.spin) > 2
        switch = (
            basis is None
            and vote < 0
            or margin < -0.028
            or self.evidence < (-0.027 if moving else -0.032)
        )
        if switch:
            self.evidence = -self.evidence
        self.normal_conf = float(
            np.clip(0.12 + max(self.evidence / 0.074, abs(margin) / 0.06), 0.12, 0.97)
        )
        return poses[int(switch)], switch and basis is not None

    def accept(self, readings, t, glare=False, image=None):
        dt = t - self.last
        if dt <= 0:
            return False
        recent = dt < 0.21
        if recent:
            pred, basis = self.forecast(dt)
        candidates = []
        possible = []
        for face, xyz, R, err in readings:
            cost = err
            if recent:
                angle = np.linalg.norm(delta(R, basis))

                if np.linalg.norm(xyz[:2] - pred[:2] * xyz[2] / pred[2]) > 0.055 + 4.8 * dt:
                    continue
                if abs(xyz[2] - pred[2]) > 0.18 + 4 * dt:
                    continue
                cost += 1.65 * angle + (face != self.face) * 0.45
            possible.append((face, xyz, R, err))
            if recent and (angle > 0.56 + 19 * dt or (face != self.face and angle > 0.4 + 14 * dt)):
                continue
            candidates.append((cost, face, xyz, R, err))
        if not candidates:
            return False
        _, face, xyz, R, err = min(candidates, key=lambda p: p[0])
        correction = False
        if image is not None:
            # A disconnected detection or a grazing view must explain the
            # surrounding paper too. Saturation alone can also be a lamp.
            edge = abs(R[:, 2] @ xyz) < 0.31 * np.linalg.norm(xyz)
            scores = fit(*image, (possible * 2)[:2])
            quality = max(scores) if scores is not None else 0.0
            if (glare or edge) and quality < 0.55:
                return False
            if dt > BRIDGE and quality < 0.40:
                return False
            if not glare:
                (face, xyz, R, err), correction = self.resolve(
                    possible, scores, basis if recent else None, dt
                )
            else:
                self.normal_conf = 0.15
        else:
            self.normal_conf = 0.15
        self.measurement = xyz, R  # raw observation for offline holdout evaluation
        if recent and dt <= BRIDGE + 0.04:
            # Filter inverse projection separately: noisy scale should not move
            # the head sideways, and a quick sideways swing needs little smoothing.
            dz = xyz[2] - pred[2]
            activity = min(1.0, abs(dz) / 0.105 + abs(self.vel[2]) * 0.35)
            az = (0.12 + 0.47 * activity) * (0.55 if glare else 1)
            z = np.clip(pred[2] + az * np.clip(dz, -0.15, 0.15), 0.42, 2.35)
            xy = xyz[:2] * (z / xyz[2])
            a = min(
                0.97, 0.32 + 30 * np.linalg.norm(xy - pred[:2]) + 0.65 * np.linalg.norm(self.vel[:2])
            )
            pos = np.r_[pred[:2] + a * (xy - pred[:2]), z]
            rate = (pos - self.pos) / dt
            v = self.vel + (0.35 + 0.39 * a) * (rate - self.vel)
            v[2] = np.clip(self.vel[2] + 0.40 * (rate[2] - self.vel[2]), -3.5, 3.5)
            trend = limit(v, 7.0)
            # At speed the last segment is already half a sample old. Lead
            # it by a bounded fraction of the acceleration along the swing.
            speed = np.linalg.norm(rate[:2])
            if self.reentry:
                v[:2] = rate[:2] if speed > 0.25 else v[:2]
            elif dt < 0.055 and speed > 0.38:
                weight = min(1.0, (speed - 0.38) / 1.45)
                acc = rate[:2] - self.vel[:2]
                lead = np.clip(acc @ rate[:2] / speed**2, -0.18, 0.35)
                v[:2] += weight * (rate[:2] * (1 + 0.40 * lead) - v[:2])
            # Use the quieter slope for extrapolation; do not feed the lead back.
            self.vel = trend
            self.instant = limit(v, 7.0)
            if correction:
                # A change of hypothesis is not physical motion.
                self.spin = np.zeros(3)
            else:
                turn = delta(R, basis) * min(1.0, 1.1 / max(err, 0.01))
                alpha = min(0.85, 0.14 + 0.85 * np.linalg.norm(turn) + 0.06 * np.linalg.norm(self.spin))
                R = rotation(limit(turn, 0.39) * alpha * (0.5 if glare else 1.0)) @ basis
                self.spin = limit(0.56 * self.spin + 0.44 * delta(R, self.R) / dt, 16.0)
            self.pos = pos
        else:
            # A bridge across a loss measures average speed, not the
            # instantaneous direction. Replace it on the next observation.
            self.instant = limit((xyz - self.pos) / dt, 2.5) if np.isfinite(dt) else np.zeros(3)
            self.vel = np.zeros(3)
            self.pos = xyz
            self.spin = np.zeros(3)
        self.reentry = dt > BRIDGE
        self.face, self.R, self.last = face, R, t
        self.conf = (0.56 if glare else 0.96) / (1 + 0.23 * err)
        if self.reentry and np.isfinite(dt):
            self.conf *= 0.70
        return True

    def packet(self, t, failed=False):
        dt = np.inf if failed else t - self.last
        if dt > BRIDGE:
            state, conf, decay = "lost", 0.0, 0.0
            pos, R = self.held
        else:
            state = "tracked" if dt == 0 else "predicted"
            conf = self.conf * np.exp(-dt / 0.067)
            decay = np.exp(-max(0.0, dt - 0.045) / 0.055)
            pos, R = self.held = self.forecast(dt)
        return {
            "face": self.face,
            "normal_conf": float(self.normal_conf * decay) if conf else 0.0,
            "state": state,
            "conf": float(conf),
            "pos": pos.tolist(),
            "vel": (self.instant * decay).tolist(),
            "normal": R[:, 2].tolist(),
            "handle": R[:, 0].tolist(),
            "ang_vel": (self.spin * decay).tolist(),
        }


def roi(gray, xy, radius):
    h, w = gray.shape
    x, y = np.clip(np.round(xy).astype(int), [0, 0], [w, h])
    left, top = max(0, x - radius), max(0, y - radius)
    return gray[top : y + radius, left : x + radius], np.array([left, top], "f")


class Tracker:
    def __init__(self):
        self.motion = Motion()
        self.detector = make_detector()
        self.light = 0
        self.correction = np.zeros(2)

    def update(self, gray, t):
        m = self.motion
        tracked = False
        self.glare = False
        if gray is not None:
            h, w = gray.shape
            K = approx_camera(w, h)
            dt = t - m.last
            local = dt < 0.19
            if local:
                xyz, R = m.forecast(dt)
                centre = K @ PLAYER @ xyz
                im, offset = roi(gray, centre[:2] / centre[2], min(375, int(130 + 1390 * dt)))
            else:
                im, offset = gray, np.zeros(2, "f")
            old = int(m.face == "back") if local else None
            contrast = (3 if self.light < 65 else 7) if local else 5
            decoys = []
            # Estimate local grain from three-pixel differences on a sparse grid.
            noisy = im.size > 500000 and cv2.mean(cv2.absdiff(im[::8, :-3:8], im[::8, 3::8]))[0] > 3.4
            hits = read_squares(im, contrast, decoys, noisy)
            found = select(hits, old)
            if local and not found:
                found = bright_pair(im, -R[:2, 0], old) if self.variant == "A" else {}
                self.glare = bool(found)
                if not found:
                    found = select(read_squares(im, 2 if contrast == 3 else 4, decoys), old)

            def accept(found):
                if not found:
                    return False
                if max(found) < 4 and any(
                    np.linalg.norm(q.mean(0) - d) < 18 for d in decoys for q in found.values()
                ):
                    return False
                points = {i: q + offset for i, q in found.items()}
                if self.glare and not compatible(im, found):
                    return False
                image = (gray, K) if max(points) < 4 else None
                if m.accept(solutions(points, K), t, self.glare, image):
                    return True
                # If the pair disagrees, try the stronger square on its own.
                if len(points) > 1 and not self.glare:
                    i = next(iter(points))
                    return m.accept(solutions({i: points[i]}, K), t, image=image)
                return False

            tracked = accept(found)
            if not tracked:
                self.glare = False
                # Bound the cost of a cold full-frame scan on a grainy background.
                if noisy:
                    small = cv2.resize(im, None, fx=0.5, fy=0.5, interpolation=cv2.INTER_AREA)
                    strict = {
                        i: (q + 0.5) / 0.5 - 0.5
                        for i, q in detect(self.detector, small, soft=False).items()
                    }
                else:
                    strict = detect(self.detector, im, soft=False)
                if strict:
                    name = FACE_OF[next(iter(strict))]
                    found = {i: q for i, q in strict.items() if FACE_OF[i] == name}
                    tracked = accept(found)
            if not tracked and local and dt < 0.075 and xyz[2] > 0.70:
                # Dark edges and motion blur sometimes break a single side at
                # both thresholds. A shallow threshold can recover the contour.
                dim, shift = roi(im, centre[:2] / centre[2] - offset, 132)
                weak = select(read_squares(dim, 1), old)
                if weak:
                    found = {i: q + shift for i, q in weak.items()}
                    tracked = accept(found)
            if not tracked and local and dt < 0.13 and self.variant == "A":
                sign = 1 if old else -1
                tangents = (PLAYER @ R[:, :2]).T * np.array([[1], [sign]])
                ray = (PLAYER @ xyz)[:2] / xyz[2]
                axes = (tangents[:, :2] - tangents[:, 2:] * ray) * (0.038 * K[0, 0] / xyz[2])
                found = align(im, axes.astype("f"), old)
                if found and not compatible(im, found):
                    found = {}
                tracked = accept(found)
                if not tracked and dt < 0.08 and xyz[2] > 0.70:
                    # Fast changes in depth shrink or enlarge both squares.
                    # Try a second scale in the smaller central search area.
                    region, shift = roi(im, centre[:2] / centre[2] - offset, 150)
                    scale = 1.15 if m.vel[2] < 0 else 0.86
                    alt = align(region, (axes * scale).astype("f"), old)
                    if alt and compatible(region, alt):
                        found = {i: q + shift for i, q in alt.items()}
                        tracked = accept(found)
                if tracked:
                    m.conf *= 0.69
            if tracked:
                self.correction[:] = 0
                self.variant = FACE_OF[next(iter(found))][0]
                found = {i: q + offset for i, q in found.items()}
                x, y, b, c = cv2.boundingRect(np.concatenate(list(found.values())))
                patch = gray[max(y - 3, 0) : y + c + 3, max(x - 3, 0) : x + b + 3]
                self.light = int(np.percentile(patch, 95))
                self.pixel = x + b / 2, y + c / 2
            else:
                self.light = int(np.percentile(im[::6, ::6], 98))
        p = m.packet(t)
        # A fast swing can travel hundreds of pixels during the blank interval.
        # A flash of white gives a bearing only. Keep the prediction clock,
        # confidence, depth and orientation independent of that partial cue.
        if gray is not None and p["state"] == "predicted" and np.linalg.norm(m.vel) > 1.45:
            uv = centre[:2] / centre[2]
            focus = uv - self.correction * K[0, 0] / xyz[2]
            window, origin = roi(gray, focus, 400)
            err = glare_centre(window, focus - origin, 0.05 * K[0, 0] / xyz[2], min(330, dt * 5000))
            if err is not None:
                self.correction -= 0.86 * err * xyz[2] / K[0, 0]
                self.light = int(window.max())
            if self.correction.any():
                xyz[:2] += self.correction
                xyz = m.pos + limit(xyz - m.pos, 7.0 * dt)
                m.held = xyz, R
                p["pos"] = xyz.tolist()
                p["vel"] = limit((xyz - m.pos) / dt, 7.0).tolist()
        hint = "ok"
        if self.light < 50:
            hint = "dark"
        elif not tracked:
            hint = "no_marker"
        elif min(*self.pixel, w - self.pixel[0], h - self.pixel[1]) < 70:
            hint = "edge"
        elif m.pos[2] < 0.75:
            hint = "too_close"
        elif m.pos[2] > 1.55:
            hint = "too_far"
        return p | {"light": self.light, "hint": hint}
