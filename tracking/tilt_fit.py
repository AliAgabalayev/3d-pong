"""Resolve planar ambiguity with perspective registration of both printed squares."""

import cv2
import numpy as np

from markers import DICT

# Include the entire white margin up to the paper boundary.
N = 16
u = ((np.arange(N) + 0.5) / N - 0.5) * 0.050
xy = np.stack(np.meshgrid(u, -u), -1).reshape(-1, 2)
board = np.concatenate([xy + [x, 0] for x in (-0.030, 0.030)]).astype("f")


def template(i):
    patch = np.pad(cv2.aruco.generateImageMarker(DICT, i, 60), 10, constant_values=255)
    blurred = cv2.GaussianBlur(patch, (0, 0), 4.6)
    v = cv2.resize(blurred, (N, N), interpolation=cv2.INTER_AREA).astype("f").ravel()
    return (v - v.mean()) / v.std()


patterns = np.array([template(i) for i in range(4)]).reshape(2, 2, -1)
camera = np.array([-1, -1, 1], "f")


def fit(gray, K, poses):
    """Joint photometric Gauss-Newton fit, with separate gain/bias per square.
    Two independent SE(3) optimizations preserve the competing minima."""
    back = poses[0][0] == "back"
    T = patterns[int(back)]
    p = np.array([s[1] for s in poses], "f") * camera
    R = np.array([s[2] for s in poses], "f") * camera[:, None]
    if back:
        R[:, :, 1:] *= -1
    f = K[0, 0]
    x, y = np.rint(p[0, :2] * f / p[0, 2] + K[:2, 2]).astype(int)
    r = int(0.085 * f / p[0, 2]) + 10
    l, t = max(0, x - r), max(0, y - r)
    crop = gray[t : y + r, l : x + r]
    if not crop.size:
        return None
    g = cv2.GaussianBlur(crop, (3, 3), 0)
    field = cv2.merge(
        [
            g.astype("f"),
            cv2.Sobel(g, cv2.CV_32F, 1, 0, ksize=3, scale=0.125),
            cv2.Sobel(g, cv2.CV_32F, 0, 1, ksize=3, scale=0.125),
        ]
    )
    offset = (K[:2, 2] - [l, t]).astype("f")
    best = np.full(2, -1.0)
    for step in range(6):
        d = board @ R[:, :, :2].transpose(0, 2, 1)
        q = d + p[:, None]
        scale = np.float32(f) / q[:, :, 2]
        uv = q[:, :, :2] * scale[:, :, None] + offset
        values = cv2.remap(field, uv, None, cv2.INTER_LINEAR)
        patch = values[:, :, 0].reshape(2, 2, -1)
        sd = patch.std(2, keepdims=True) + 0.05
        v = (patch - patch.mean(2, keepdims=True)) / sd
        score = (v * T).mean((1, 2))
        best = np.maximum(best, score)
        if step == 5:
            break
        # Jacobian for translation (scaled by .03 m) and camera-axis rotation.
        gx, gy = (values[:, :, 1:] * scale[:, :, None]).transpose(2, 0, 1)
        gz = -(gx * q[:, :, 0] + gy * q[:, :, 1]) / q[:, :, 2]
        dx, dy, dz = d.transpose(2, 0, 1)
        J = np.stack(
            [gx * 0.03, gy * 0.03, gz * 0.03, dy * gz - dz * gy, dz * gx - dx * gz, dx * gy - dy * gx],
            axis=1,
        )
        J /= np.repeat(sd[:, :, 0], N * N, axis=1)[:, None, :]
        H = J @ J.transpose(0, 2, 1)
        H += np.eye(6, dtype="f") * 40
        b = J @ (T - v).reshape(2, -1, 1)
        try:
            change = np.linalg.solve(H, b)[:, :, 0]
        except np.linalg.LinAlgError:
            break
        p += change[:, :3] * 0.03
        for i in range(2):
            R[i] = cv2.Rodrigues(change[i, 3:])[0] @ R[i]
    return best
