"""Find A strips by their edges and grey-level patterns, even with one ID hidden."""

import cv2
import numpy as np
from markers import DICT, _normal

# Sample inside the black boundary to keep the paper out of the correlation.
AXIS = np.arange(-22.5, 24, 3, dtype="f") / 60
GRID = np.stack(np.meshgrid(AXIS, AXIS), axis=-1).reshape(-1, 2)
BITS = np.array(
    [
        _normal(
            np.rot90(
                cv2.GaussianBlur(cv2.aruco.generateImageMarker(DICT, i, 60), (0, 0), 4.5)[
                    7:53:3, 7:53:3
                ],
                r,
            )
        )
        for i in range(50)
        for r in range(4)
    ]
)
CORNERS = np.array([[-1, -1], [1, -1], [1, 1], [-1, 1]], "f") * 0.5
ALONG = np.linspace(-0.37, 0.37, 11, dtype="f")
OFF = np.arange(-5, 6, dtype="f")


TONE = np.interp(np.arange(256), [0, 60, 255], [0, 60, 119]).astype("uint8")


def squares(im, contrast, noisy):
    # Compress the bright background when searching the full frame. Leave
    # dark ink untouched and always score against the original grey levels.
    if noisy:
        im = cv2.LUT(im, TONE)
    mask = cv2.adaptiveThreshold(
        cv2.GaussianBlur(im, (5, 5), 1.1),
        255,
        cv2.ADAPTIVE_THRESH_MEAN_C,
        cv2.THRESH_BINARY_INV,
        31,
        contrast,
    )
    # Sensor noise in backlit scenes creates thousands of tiny contours.
    if noisy:
        mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((3, 3), "uint8"))
    quads = []
    for c in cv2.findContours(mask, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)[0]:
        _, _, w, h = cv2.boundingRect(c)
        if min(w, h) < 14 or max(w, h) > 105 or min(w, h) < 0.32 * max(w, h):
            continue
        area = -cv2.contourArea(c, oriented=True)
        if not 190 < area < 5500:
            continue
        q = cv2.approxPolyDP(cv2.convexHull(c), 0.045 * cv2.arcLength(c, True), True)
        if len(q) == 4 and 0.7 * area < cv2.contourArea(q) < 1.4 * area:
            quads.append(q[:, 0])
    return np.array(quads, "f")


def sample(im, xy):
    return cv2.remap(im, xy, None, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE).astype("f")


def refine(im, q):
    """Fit all four edges to the dark-to-light transitions and intersect adjacent lines."""
    end = np.roll(q, -1, 1)
    mid = (end + q) / 2
    tang = end - q
    normal = np.stack([tang[:, :, 1], -tang[:, :, 0]], axis=-1)
    normal /= np.maximum(np.linalg.norm(normal, axis=2, keepdims=True), 1)
    line = mid[:, :, None, :] + tang[:, :, None, :] * ALONG[:, None]
    xy = line[:, :, :, None, :] + normal[:, :, None, None, :] * OFF[:, None]
    v = sample(im, xy.reshape(-1, 11, 2)).reshape(*xy.shape[:4])
    grad = np.maximum(v[:, :, :, 2:] - v[:, :, :, :-2], 0)
    weight = grad**2 * (1 - (OFF[1:-1] / 5) ** 2)
    dist = (weight @ OFF[1:-1]) / (weight.sum(3) + 1)
    # Large local variations (finger, neighbouring marker) must not tilt a whole side.
    med = np.median(dist, axis=2, keepdims=True)
    slope = (np.clip(dist - med, -1.4, 1.4) @ ALONG) / (ALONG @ ALONG)
    mid += normal * (0.5 * med + 0.5 * dist.mean(2, keepdims=True))
    tang += normal * slope[:, :, None]
    line_n = np.stack([tang[:, :, 1], -tang[:, :, 0]], axis=-1)
    b = (line_n * mid).sum(2)
    a, c = line_n[:, :, 0], line_n[:, :, 1]
    u, v, w = [np.roll(x, 1, 1) for x in (a, c, b)]
    det = a * v - c * u
    fit = np.stack([b * v - c * w, a * w - b * u], axis=-1) / np.maximum(det[:, :, None] * -1, 1) * -1
    return fit, np.median(grad.max(3), axis=2)


def read_squares(im, contrast=8, decoys=None, noisy=False):
    q = squares(im, contrast, noisy)
    if not len(q):
        return []
    q, edge = refine(im, q)
    ok = (np.min(edge, 1) >= 3) & (np.mean(edge, 1) > 6)
    q = q[ok]
    if not len(q):
        return []
    ctr = q.mean(1, keepdims=True)
    axes = CORNERS.T @ q
    patch = sample(im, ctr + GRID @ axes)
    patch -= patch.mean(1, keepdims=True)
    score = cv2.gemm(
        patch / (np.linalg.norm(patch, axis=1, keepdims=True) + 0.01),
        BITS,
        1,
        None,
        0,
        flags=cv2.GEMM_2_T,
    )
    out = []
    for quad, s in zip(q, score):
        if decoys is not None and s[16:].max() > max(0.73, s[:16].max() + 0.02):
            decoys.append(quad.mean(0))
        k = s[:16].argmax()
        val = float(s[k])
        if val < 0.58:
            continue
        s[k] = -1
        margin = val - float(s.max())
        if margin < -0.08:
            continue
        out.append((k // 4, np.roll(quad, k % 4, axis=0), val, margin))
    return out


def select(hits, previous=None):
    """One positive ID or two spatially consistent weaker ones."""
    choices = []
    for i, q, v, margin in hits:
        centre = q.mean(0)
        x, y = CORNERS.T @ q
        expected = centre + (1 - 2 * (i % 2)) * (60 / 38) * x
        near = previous is not None and previous == i // 2
        found = {int(i): q}
        for j, other, s, m in hits:
            if (i ^ 1) != j or np.linalg.norm(other.mean(0) - expected) > 0.37 * np.linalg.norm(x):
                continue
            if np.linalg.norm(CORNERS.T @ other - [x, y]) < 0.45 * np.linalg.norm(x):
                found[int(j)] = other
        pair = len(found) == 2
        if (
            v >= 0.77
            and margin >= 0.025
            or near
            and v >= 0.70
            and margin >= -0.01
            or pair
            and v >= 0.68
            and margin >= -0.015
        ):
            choices.append((v + 0.2 * pair + 0.06 * near + 0.2 * margin, found))
    return max(choices, key=lambda p: p[0])[1] if choices else {}


# On a blown-out strip the outline survives, but the black squares shrink.
# Fit an affine pair to a bright component. Include a small range of shears
# and paper margins for perspective, the backing tape and a hidden end.
MODELS = (
    np.array(
        np.meshgrid(
            [-0.04, 0.02, 0.08],
            [0, 0.06, 0.11],
            [0.86, 0.99, 1.1],
            [0.77, 0.88, 0.98],
            [-0.15, -0.07, 0, 0.07, 0.15],
        )
    )
    .reshape(5, -1)
    .T.astype("f")
)
UV = np.stack(
    np.meshgrid(np.linspace(-0.415, 0.415, 6), np.linspace(-0.415, 0.415, 6)), axis=-1
).reshape(-1, 2)
PAIR = np.concatenate([UV + [dx, 0] for dx in (-30 / 38, 30 / 38)]).astype("f")
PATTERNS = np.array(
    [
        _normal(np.hstack([cv2.aruco.generateImageMarker(DICT, j, 6).ravel() for j in (i, i + 1)]))
        for i in (0, 2)
    ]
)


def bright_pair(im, direction, face):
    candidates = []
    mask = cv2.threshold(im, 180, 255, cv2.THRESH_BINARY)[1]
    for c in cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)[0]:
        if not 1100 < cv2.contourArea(c) < 18000:
            continue
        box = cv2.boxPoints(cv2.minAreaRect(c))
        sides = np.roll(box, -1, 0) - box
        idx = np.argmax(sides @ direction)
        x, y = sides[idx], sides[(idx + 1) % 4]
        if not (48 < np.linalg.norm(x) < 205 and 24 < np.linalg.norm(y) < 110):
            continue
        dx, dy, sx, sy, shear = MODELS.T[:, :, None]
        centre = box.mean(0) + dx * x + dy * y
        axes = np.stack([sx * x * (38 / 110), (sy * y + shear * x) * (38 / 50)], axis=1)
        values = sample(im, centre[:, None, :] + PAIR @ axes)
        values -= values.mean(1, keepdims=True)
        score = (values @ PATTERNS[face]) / (np.linalg.norm(values, axis=1) + 1)
        k = score.argmax()
        if score[k] < 0.36 or values[k].std() < 24:
            continue
        pair = {
            face * 2 + j: centre[k] + (CORNERS + np.array([dx, 0], "f")) @ axes[k]
            for j, dx in enumerate((-30 / 38, 30 / 38))
        }
        candidates.append((score[k], pair))
    return max(candidates, key=lambda p: p[0])[1] if candidates else {}


# Coordinates in square widths; include a ring of white paper on every edge.
FULL = np.stack(np.meshgrid(np.arange(-3.5, 4) / 6, np.arange(-3.5, 4) / 6), axis=-1)
FULL_PAIR = np.concatenate([FULL + [dx, 0] for dx in (-30 / 38, 30 / 38)]).reshape(-1, 2).astype("f")
PRINT = np.array(
    [np.pad(cv2.aruco.generateImageMarker(DICT, i, 6), 1, constant_values=255) for i in range(4)], "f"
)
PATCHES = np.array([_normal(x) for x in PRINT])
OFFSETS = np.array(np.meshgrid([-1, 0, 1], [-1, 0, 1])).reshape(2, -1).T.astype("f")


def align(im, axes, face):
    """Direct local registration to the two printed squares. Independent
    normalization keeps a lamp on one end from overwhelming the other."""

    def evaluate(models):
        pixels = sample(im, models[:, None, 0, :] + FULL_PAIR @ models[:, 1:])
        pixels = pixels.reshape(-1, 2, 64)
        pixels -= pixels.mean(2, keepdims=True)
        norm = np.linalg.norm(pixels, axis=2)
        score = (pixels * PATCHES[2 * face : 2 * face + 2]).sum(2) / (norm + 1)
        return score.mean(1), score.min(1), norm.min(1)

    # Search at half scale around the forecast. Outside the strip use the
    # local mean so the background contributes little to the template.
    src = np.hstack(PRINT[2 * face : 2 * face + 2]).astype("uint8")
    src = np.hstack([src[:, :8], np.full((8, 2), 255, "uint8"), src[:, 8:]])
    small = cv2.resize(im, None, fx=0.5, fy=0.5, interpolation=cv2.INTER_AREA)
    proposals = []
    for angle in (0, 0.23, -0.23):
        c, s = np.cos(angle), np.sin(angle)
        basis = axes @ np.array([[c, s], [-s, c]], "f")
        size = np.ceil(np.abs(basis).T @ [0.74, 0.335]).astype(int)
        if min(size) < 6 or max(size) > 70 or np.any(2 * size >= small.shape[::-1]):
            continue
        A = basis.T / 12
        tmpl = cv2.warpAffine(
            src, np.column_stack([A, size - A @ [8.5, 3.5]]), tuple(2 * size), borderValue=125
        )
        corr = cv2.matchTemplate(small, tmpl, cv2.TM_CCOEFF_NORMED)
        _, peak, _, loc = cv2.minMaxLoc(corr)
        if peak > 0.32:
            proposals.append(np.vstack([(loc + size) * 2 + 0.5, basis]))
    if not proposals:
        return {}
    models = np.array(proposals, "f")
    for step in (3.0, 1.5, 0.75):
        for axis in (0, 1, 2):
            trials = np.repeat(models, len(OFFSETS), axis=0)
            trials[:, axis] += np.tile(OFFSETS, (len(models), 1)) * step
            score = evaluate(trials)[0].reshape(len(models), -1)
            models = trials[np.arange(len(models)) * len(OFFSETS) + score.argmax(1)]
    score, weak, norm = evaluate(models)
    k = score.argmax()
    if score[k] < 0.55 or weak[k] < 0.38 or norm[k] < 32:
        return {}
    xy, basis = models[k, 0], models[k, 1:]
    return {
        face * 2 + j: xy + (CORNERS + np.array([dx, 0], "f")) @ basis
        for j, dx in enumerate((-30 / 38, 30 / 38))
    }


def compatible(im, found):
    """A matching outline alone also fits a different ArUco strip. Check
    the interiors independently, against all rotations and all 50 IDs."""
    q = np.array(list(found.values()), "f")
    patch = sample(im, q.mean(1, keepdims=True) + GRID @ (CORNERS.T @ q))
    patch -= patch.mean(1, keepdims=True)
    scores = cv2.gemm(
        patch / (np.linalg.norm(patch, axis=1, keepdims=True) + 0.01),
        BITS,
        1,
        None,
        0,
        flags=cv2.GEMM_2_T,
    )
    target = scores[np.arange(len(found)), np.array(list(found)) * 4]
    other = scores.max(1)
    return not np.any((other > 0.81) & (other - target > 0.09)) and target.max() >= 0.31


def glare_centre(im, expected, height, tolerance):
    """Position-only evidence for a moving, saturated strip. No ID or angle."""
    viable = []
    mask = cv2.threshold(im, 160, 255, cv2.THRESH_BINARY)[1]
    for c in cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)[0]:
        area = cv2.contourArea(c)
        if not 1400 < area < 11500:
            continue
        centre, size, _ = cv2.minAreaRect(c)
        a, b = sorted(size)
        if not (
            0.42 * height < a < 2.2 * height
            and 0.72 * height < b < 3.1 * height
            and 0.24 < area / (a * b) < 0.91
        ):
            continue
        x, y, w, h = cv2.boundingRect(c)
        patch = im[y : y + h, x : x + w]
        if np.count_nonzero(patch > 210) < 240:
            continue
        error = np.array(centre) - expected
        if np.linalg.norm(error) < tolerance:
            viable.append(error)
    return viable[0] if len(viable) == 1 else None
