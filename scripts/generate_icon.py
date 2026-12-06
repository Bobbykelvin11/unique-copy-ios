"""Draws the Unique Copy app icon (two overlapping clips on dark gradient) -> AppIcon-1024.png."""
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "UniqueCopy", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
S = 2048
top, bot = (28, 30, 44), (8, 9, 14)
grad = Image.linear_gradient("L").resize((S, S))
img = Image.composite(Image.new("RGB", (S, S), bot), Image.new("RGB", (S, S), top), grad).convert("RGBA")
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([S * .1, S * .05, S * .9, S * .7], fill=(37, 244, 238, 45))
img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(220)))
d = ImageDraw.Draw(img)
r = int(S * .06)
back = [S * .30, S * .20, S * .72, S * .74]
front = [S * .28, S * .28, S * .70, S * .82]
d.rounded_rectangle([back[0] + S * .04, back[1] - S * .03, back[2] + S * .04, back[3] - S * .03], r, fill=(254, 44, 85, 255))
d.rounded_rectangle([back[0], back[1], back[2], back[3]], r, fill=(37, 244, 238, 255))
d.rounded_rectangle(front, r, fill=(245, 246, 250, 255))
cx, cy = (front[0] + front[2]) / 2, (front[1] + front[3]) / 2
t = S * .09
d.polygon([(cx - t * .8, cy - t * 1.1), (cx - t * .8, cy + t * 1.1), (cx + t * 1.1, cy)], fill=(14, 15, 19, 255))
img = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.save(OUT, "PNG")
print("wrote", OUT)
