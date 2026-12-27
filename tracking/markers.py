"""Marker layout on the comb, plus detection and pose. Units: metres."""
import cv2
import numpy as np

DICT = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_50)
STRIP_W, STRIP_H = 0.110, 0.050


def _layout(size, xs, ids):
    h = size / 2
    return {i: np.array([[x - h, h, 0], [x + h, h, 0], [x + h, -h, 0], [x - h, -h, 0]], np.float32)
            for i, x in zip(ids, xs)}


# x runs along the comb towards the handle, y across it, origin at the strip centre.
FACES = {
    "A-front": _layout(0.038, (-0.030, 0.030), (0, 1)),
    "A-back": _layout(0.038, (-0.030, 0.030), (2, 3)),
    "B-front": _layout(0.032, (-0.0355, 0.0, 0.0355), (10, 11, 12)),
    "B-back": _layout(0.032, (-0.0355, 0.0, 0.0355), (13, 14, 15)),
}
FACE_OF = {i: name for name, face in FACES.items() for i in face}


def make_detector():
    p = cv2.aruco.DetectorParameters()
    p.cornerRefinementMethod = cv2.aruco.CORNER_REFINE_SUBPIX
    p.cornerRefinementWinSize = 3
    # Tuned on the first real recording (2026-12-26): dark, low-contrast markers in backlight.
    p.adaptiveThreshConstant = 3
    p.minOtsuStdDev = 2.0
    p.perspectiveRemovePixelPerCell = 8
    return cv2.aruco.ArucoDetector(DICT, p)


def approx_camera(width, height, hfov_deg=70.0):
    """Uncalibrated guess: distances and speeds derived from it are approximate."""
    f = width / 2 / np.tan(np.radians(hfov_deg / 2))
    return np.array([[f, 0, width / 2], [0, f, height / 2], [0, 0, 1]], np.float64)


PATCH = 48  # side of the straightened square used for soft matching, pixels
SOFT_MIN, SOFT_MARGIN = 0.65, 0.10  # 1 false read in 749 real frames


def _normal(im):
    v = im.astype(np.float32).ravel()
    v -= v.mean()
    return v / (np.linalg.norm(v) + 1e-6)


def _templates():
    """Every marker in every quarter turn, softened like a dim webcam picture."""
    keys, rows = [], []
    for i in FACE_OF:
        t = cv2.GaussianBlur(cv2.aruco.generateImageMarker(DICT, i, PATCH), (0, 0), PATCH / 12)
        for r in range(4):
            keys.append((i, r))
            rows.append(_normal(np.rot90(t, r)))
    return keys, np.array(rows)


TEMPLATE_KEYS, TEMPLATES = _templates()
SQUARE = np.array([[0, 0], [PATCH, 0], [PATCH, PATCH], [0, PATCH]], np.float32) - 0.5


def soft_match(gray, quad):
    """Closest known marker for a square whose bits are too smeared to decode: (id, corners, score)."""
    M = cv2.getPerspectiveTransform(quad.astype(np.float32), SQUARE)
    score = TEMPLATES @ _normal(cv2.warpPerspective(gray, M, (PATCH, PATCH)))
    k = int(np.argmax(score))
    i, r = TEMPLATE_KEYS[k]
    others = max(s for s, (j, _) in zip(score, TEMPLATE_KEYS) if j != i)
    if score[k] < SOFT_MIN or score[k] - others < SOFT_MARGIN:
        return None
    return i, np.roll(quad, r, axis=0), float(score[k])


def detect(detector, gray, soft=True):
    """Return {marker id: 4x2 corners}, only for ids that are on our strips."""
    corners, ids, rejected = detector.detectMarkers(gray)
    found = {}
    if ids is not None:
        found = {int(i): c.reshape(4, 2) for i, c in zip(ids.flatten(), corners) if int(i) in FACE_OF}
    if soft:
        best = {}
        for c in rejected:
            quad = c.reshape(4, 2)
            if cv2.contourArea(quad) < 150:
                continue
            m = soft_match(gray, quad)
            if m and m[0] not in found and m[2] > best.get(m[0], (None, 0))[1]:
                best[m[0]] = (m[1], m[2])
        found |= {i: q for i, (q, _) in best.items()}
    return found


def pose(found, K):
    """Best face pose as (face, rvec, tvec, reprojection error px), or None."""
    groups = {}
    for i, c in found.items():
        groups.setdefault(FACE_OF[i], []).append((i, c))
    if not groups:
        return None
    face, items = max(groups.items(), key=lambda kv: len(kv[1]))
    obj = np.concatenate([FACES[face][i] for i, _ in items]).astype(np.float64)
    img = np.concatenate([c for _, c in items]).astype(np.float64)
    n, rv, tv, err = cv2.solvePnPGeneric(obj, img, K, None, flags=cv2.SOLVEPNP_IPPE)
    if not n:
        return None
    k = int(np.argmin(np.ravel(err)))
    return face, rv[k].ravel(), tv[k].ravel(), float(np.ravel(err)[k])
