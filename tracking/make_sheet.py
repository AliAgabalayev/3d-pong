"""Write print/markers.pdf: A4, print at 100% scale."""
import subprocess
from pathlib import Path

import cv2
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas

from markers import DICT, FACES, STRIP_H, STRIP_W

OUT = Path(__file__).resolve().parent.parent / "print" / "markers.pdf"
LABEL = {"A-front": "A – FRONT", "A-back": "A – BACK", "B-front": "B – FRONT", "B-back": "B – BACK"}


def font_path():
    return subprocess.check_output(["fc-match", "-f", "%{file}", "DejaVu Sans:lang=az"], text=True)


def main():
    OUT.parent.mkdir(exist_ok=True)
    pdfmetrics.registerFont(TTFont("F", font_path()))
    c = canvas.Canvas(str(OUT), pagesize=A4)
    c.setTitle("3d-pong marker sheet")
    W, H = A4
    c.setFont("F", 14)
    c.drawString(20 * mm, H - 18 * mm, "3D Pong marker sheet")
    c.setFont("F", 9)
    for k, line in enumerate((
            "Print at 100% scale (\"fit to page\" off). The line below must be exactly 10 cm long.",
            "Cut along the grey lines. The right side goes towards the handle. Glue flat, no shiny tape over the markers.",
            "You only need the two A strips (2 large markers). The B strips (3 small markers) are an alternative.")):
        c.drawString(20 * mm, H - (25 + 5 * k) * mm, line)
    y = H - 46 * mm
    c.setLineWidth(0.8)
    c.line(20 * mm, y, 120 * mm, y)
    for x in range(0, 101, 10):
        c.line((20 + x) * mm, y, (20 + x) * mm, y + (4 if x % 50 == 0 else 2) * mm)
    c.drawString(124 * mm, y - 1 * mm, "10 cm")

    top = H - 54 * mm
    for name, face in FACES.items():
        x0, y0 = 20 * mm, top - STRIP_H * 1000 * mm
        c.setStrokeGray(0.7)
        c.setLineWidth(0.3)
        c.rect(x0, y0, STRIP_W * 1000 * mm, STRIP_H * 1000 * mm)
        c.setFillGray(0)
        for i, corners in face.items():
            bits = cv2.aruco.generateImageMarker(DICT, i, 6, borderBits=1)
            left = x0 + (STRIP_W / 2 + float(corners[0][0])) * 1000 * mm
            up = y0 + (STRIP_H / 2 + float(corners[0][1])) * 1000 * mm
            m = float(corners[1][0] - corners[0][0]) * 1000 * mm / 6
            # Black square with white cells on top: no hairline gaps between black cells.
            c.rect(left, up - 6 * m, 6 * m, 6 * m, stroke=0, fill=1)
            c.setFillGray(1)
            for r in range(6):
                for q in range(6):
                    if bits[r, q]:
                        c.rect(left + q * m, up - (r + 1) * m, m, m, stroke=0, fill=1)
            c.setFillGray(0)
        c.setFont("F", 11)
        c.drawString(x0 + 114 * mm, y0 + 27 * mm, LABEL[name])
        c.setFont("F", 9)
        c.drawString(x0 + 114 * mm, y0 + 21 * mm, "← handle on this side")
        top = y0 - 6 * mm
    c.save()
    print(OUT)


if __name__ == "__main__":
    main()
