"""Sign faces for the game's roadworks sites (game/scripts/roadworks.gd) -> assets/textures/roadworks/.

    .venv\\Scripts\\python.exe tools\\make_roadworks_signs.py

  rw_triangle.png  the red-bordered warning triangle with the man digging (UK diagram 7001)
  rw_plate.png     its white plate "Road works"
  rw_end.png       the "End of road works" plate
  rw_lights.png    the warning triangle for temporary traffic signals (red / amber / green)
Drawn here with PIL (our own drawings of the standard shapes; Arial for the words)."""
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures", "roadworks")
RED = (196, 20, 28)
BLACK = (15, 15, 15)
WHITE = (255, 255, 255)


def font(size, bold=True):
    for name in (("arialbd.ttf" if bold else "arial.ttf"), "DejaVuSans-Bold.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def triangle(S=512):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    top, bl, br = (S / 2, 18), (16, S - 40), (S - 16, S - 40)
    d.polygon([top, bl, br], fill=RED)
    k = 0.72
    cx, cy = S / 2, (18 + 2 * (S - 40)) / 3
    d.polygon([(cx + (x - cx) * k, cy + (y - cy) * k) for x, y in (top, bl, br)], fill=WHITE)
    return img, d


def main():
    os.makedirs(OUT, exist_ok=True)
    S = 512
    img, d = triangle(S)
    # the man digging: head, bent body, legs, spade into a pile
    d.ellipse((200, 205, 236, 241), fill=BLACK)
    d.line([(222, 245), (250, 305)], fill=BLACK, width=22)            # body leaning
    d.line([(250, 305), (225, 370), (215, 380)], fill=BLACK, width=18)    # back leg
    d.line([(250, 305), (285, 365), (300, 372)], fill=BLACK, width=18)    # front leg
    d.line([(232, 262), (300, 300)], fill=BLACK, width=14)            # arms to the spade
    d.line([(285, 270), (318, 352)], fill=BLACK, width=9)             # spade shaft
    d.polygon([(306, 348), (334, 340), (340, 372), (316, 378)], fill=BLACK)   # blade
    d.polygon([(320, 392), (350, 340), (395, 330), (420, 392)], fill=BLACK)   # the pile
    img.save(os.path.join(OUT, "rw_triangle.png"))

    img, d = triangle(S)
    for k, col in enumerate(((210, 20, 20), (240, 170, 0), (20, 150, 60))):
        d.ellipse((S / 2 - 34, 210 + k * 62, S / 2 + 34, 210 + k * 62 + 56), fill=col)
    d.rounded_rectangle((S / 2 - 46, 200, S / 2 + 46, 396), radius=14, outline=BLACK, width=8)
    img.save(os.path.join(OUT, "rw_lights.png"))

    for name, words in (("rw_plate.png", ["Road works"]), ("rw_end.png", ["End of", "road works"])):
        W, H = 512, 200 if len(words) == 1 else 260
        pl = Image.new("RGB", (W, H), WHITE)
        dp = ImageDraw.Draw(pl)
        dp.rectangle((6, 6, W - 7, H - 7), outline=BLACK, width=8)
        f = font(78 if len(words) == 1 else 74)
        for i, w in enumerate(words):
            y = H / 2 + (i - (len(words) - 1) / 2) * 100
            dp.text((W / 2, y), w, font=f, fill=BLACK, anchor="mm")
        pl.save(os.path.join(OUT, name))
    print("roadworks signs ->", OUT)


if __name__ == "__main__":
    main()
