# catalogue.py <out.png> : every baked pixel prop's three-quarter look picture (out/<name>/pk_4.png), labelled, on one sheet
import sys, os
from PIL import Image, ImageDraw, ImageFont
HERE = os.path.dirname(os.path.abspath(__file__))
NAMES = [
    ("postbox", "Pillar post box"), ("phonebox", "Red phone box"), ("litterbin", "Litter bin"), ("bench", "Bench"),
    ("busshelter", "Bus shelter"), ("trafficlight", "Traffic lights"), ("belisha", "Belisha beacon"),
    ("giveway", "Give way sign"), ("cabinet", "Street cabinet"), ("gritbin", "Grit bin"), ("skip", "Skip"),
    ("speedcam", "Speed camera"), ("bollard", "Bollard"), ("dogbin", "Dog bin"), ("planter", "Flower planter"),
    ("wheeliebin", "Wheelie bin"), ("picnic", "Pub picnic table"), ("pubsign", "Pub sign"), ("memorial", "War memorial"),
    ("cone", "Cone"), ("barrier", "Roadworks barrier"), ("porttl", "Temporary lights"), ("rwsign", "Road works sign"),
    ("chevron", "Chevron board"), ("drain", "Gully drain"), ("milestone", "Milestone"), ("lampbox", "Lamp-box post box"),
    ("fieldgate", "Five-bar gate"), ("stile", "Stile"), ("railfence", "Rail fence"), ("eggstall", "Egg stall"),
    ("logpile", "Log pile"), ("strawbale", "Straw bale"), ("silage", "Silage bale"), ("tractor", "Tractor"),
    ("boulder", "Boulder"), ("boulder2", "Boulder 2"), ("cow", "Friesian cow"), ("hereford", "Hereford"),
    ("angus", "Angus"), ("sheep", "Mule sheep"), ("suffolk", "Suffolk sheep"), ("horse", "Horse"), ("pheasant", "Pheasant"),
]
cell, cols = 200, 8
items = [(n, t) for n, t in NAMES if os.path.exists(os.path.join(HERE, "out", n, "pk_4.png"))]
rows = (len(items) + cols - 1) // cols
sheet = Image.new("RGB", (cols * cell, rows * (cell + 26) + 50), (26, 30, 40))
d = ImageDraw.Draw(sheet)
try:
    f = ImageFont.truetype("arialbd.ttf", 17); ft = ImageFont.truetype("arialbd.ttf", 26)
except OSError:
    f = ft = ImageFont.load_default()
d.text((14, 10), "Veloscape HD-2D: pixel-art roadside props (5 Dec 2026)", fill=(255, 200, 120), font=ft)
for i, (n, t) in enumerate(items):
    im = Image.open(os.path.join(HERE, "out", n, "pk_4.png")).convert("RGBA")
    bb = im.getbbox()
    if bb:
        im = im.crop(bb)
    k = min((cell - 16) / im.width, (cell - 16) / im.height)
    im = im.resize((max(1, int(im.width * k)), max(1, int(im.height * k))), Image.NEAREST)
    x, y = (i % cols) * cell, 50 + (i // cols) * (cell + 26)
    sheet.paste(im, (x + (cell - im.width) // 2, y + (cell - im.height) // 2), im)
    w = d.textlength(t, font=f)
    d.text((x + (cell - w) / 2, y + cell + 2), t, fill=(235, 235, 235), font=f)
sheet.save(sys.argv[1])
print(len(items), "props")
