# 3D Pong

Table tennis you play with a hair comb. Glue two paper markers on it, stand in front of your webcam, and the comb becomes your racket.

<img src="demo.gif" width="360" alt="Winning the last point of a match with the comb">

## You need

- Linux and a webcam
- [Godot 4.7](https://godotengine.org/download), available as the command `godot4`
- Python 3
- A flat comb, a printer and some glue

I have only tested it on Fedora with an NVIDIA card.

## Install

```bash
git clone https://github.com/AliAgabalayev/3d-pong.git
cd 3d-pong
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

## Make the racket

1. Print [markers.pdf](print/markers.pdf) at 100% scale. The line on the page should be exactly 10 cm long.
2. Cut out the two **A** strips.
3. Glue one on each side of the comb, with the right end towards the handle. FRONT is the red side of the racket, BACK is the black side.

## Play

```bash
./play.sh
```

Stand a bit more than a metre from the camera, with good light on the comb. Hold the comb still for two seconds and the game is ready. In the menus, point the comb at a button and wait a second.

No comb around? Play with the mouse:

```bash
./play.sh --mouse
```

`Esc` pauses, `C` calibrates again, `M` switches between comb and mouse, `F11` leaves full screen. The game is in English; you can switch to Azerbaijani in Settings.

## If something goes wrong

- **The camera won't open:** close other programs that use it.
- **The comb keeps disappearing:** add more light and keep your fingers off the markers.
- **Your hits feel early or late:** change Delay in Settings.

## Credits

The recorded sounds are CC0, from [Freesound](https://freesound.org): el_boss ([1](https://freesound.org/s/628635/), [2](https://freesound.org/s/628636/)), [14FPanskaBubik_Lukas](https://freesound.org/s/418555/), [PelicanPolice](https://freesound.org/s/580967/) and [Kinoton](https://freesound.org/s/376006/). The font is [Inter](https://rsms.me/inter/) (SIL Open Font License).

The code is under the [MIT License](LICENSE).
