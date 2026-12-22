"""Made-up photographs for the screens: nothing is downloaded and nothing comes from the user's Mac.

    Design/cursor/coast.jpg (the project's own picture) ─► crops, mirrored and regraded
    fractal noise ─► ridges in haze, water, clouds, blurred lights, with camera grain
"""

from pathlib import Path

import numpy as np
from PIL import Image, ImageEnhance, ImageFilter, ImageOps

ROOT = Path(__file__).resolve().parents[3]
SIZE = (1600, 1040)


def noise(rng, height, width, slope):
    """Smooth at slope 3, rough at slope 1; scaled to 0...1."""
    fy = np.fft.fftfreq(height)[:, None]
    fx = np.fft.rfftfreq(width)[None, :]
    radius = np.hypot(fy, fx)
    radius[0, 0] = 1
    spectrum = np.exp(2j * np.pi * rng.random((height, width // 2 + 1))) / radius ** (slope / 2 + 0.5)
    spectrum[0, 0] = 0
    field = np.fft.irfft2(spectrum, s=(height, width))
    low, high = np.percentile(field, [1, 99])
    return np.clip((field - low) / (high - low), 0, 1)


def grade(top, bottom, amount):
    return np.asarray(top)[None, None, :] * (1 - amount[..., None]) + np.asarray(bottom)[None, None, :] * amount[..., None]


def ridges(rng, sky, haze, ground):
    width, height = SIZE
    down = np.linspace(0, 1, height)[:, None].repeat(width, 1)
    picture = grade(*sky, down ** 0.8)
    clouds = np.clip(noise(rng, height, width, 2.6) - 0.52, 0, 1) * 2 * (1 - down) ** 1.5
    picture = picture * (1 - clouds[..., None] * 0.8) + 250 * clouds[..., None] * 0.8
    rows = np.arange(height)[:, None]
    for layer in range(6):
        depth = layer / 5
        line = noise(rng, 8, width, 2.0 - depth * 0.35)[3]
        crest = height * (0.30 + 0.11 * layer) - line * height * (0.24 - 0.02 * layer)
        mask = np.clip((rows - crest[None, :]) / 1.5, 0, 1)
        texture = noise(rng, height, width, 1.5)
        colour = np.asarray(haze) * (1 - depth) + np.asarray(ground) * depth
        shade = colour[None, None, :] * (0.72 + 0.56 * texture[..., None] * (0.25 + depth))
        picture = picture * (1 - mask[..., None]) + shade * mask[..., None]
    return picture


def water(rng, sky, sea):
    width, height = SIZE
    down = np.linspace(0, 1, height)[:, None].repeat(width, 1)
    picture = grade(*sky, np.clip(down * 2, 0, 1))
    horizon = int(height * 0.42)
    waves = noise(rng, (height - horizon) * 5, width, 1.5)[::5]
    glint = np.exp(-((np.linspace(0, 1, width) - 0.62) / 0.13) ** 2)[None, :]
    surface = np.asarray(sea)[None, None, :] * (0.55 + 0.8 * waves[..., None]) + 150 * (glint * waves ** 3)[..., None]
    picture[horizon:] = surface
    return picture


def lights(rng, back, hues):
    width, height = SIZE
    picture = np.ones((height, width, 3)) * np.asarray(back)
    picture *= 0.7 + 0.6 * noise(rng, height, width, 3)[..., None]
    yy, xx = np.mgrid[0:height, 0:width]
    for _ in range(46):
        x, y, radius = rng.integers(0, width), rng.integers(0, height), rng.integers(14, 90)
        disc = np.clip((radius - np.hypot(xx - x, yy - y)) / 3, 0, 1)[..., None]
        picture += disc * np.asarray(hues[rng.integers(len(hues))]) * rng.uniform(0.15, 0.6)
    return picture


def finish(picture, rng):
    picture = picture + rng.normal(0, 4.5, picture.shape[:2])[..., None]  # camera grain
    return Image.fromarray(np.clip(picture, 0, 255).astype("uint8"))


def coast(box, mirror=False, colour=1.0, light=1.0, tint=None):
    photo = Image.open(ROOT / "Design/cursor/coast.jpg").convert("RGB")
    w, h = photo.size
    photo = photo.crop([int(box[0] * w), int(box[1] * h), int(box[2] * w), int(box[3] * h)])
    photo = ImageOps.fit(photo, SIZE, Image.LANCZOS)
    if mirror:
        photo = ImageOps.mirror(photo)
    photo = ImageEnhance.Brightness(ImageEnhance.Color(photo).enhance(colour)).enhance(light)
    if tint:
        photo = Image.blend(photo, Image.new("RGB", SIZE, tint), 0.28)
    return photo.filter(ImageFilter.UnsharpMask(1.4, 60, 2))


def build(folder):
    """Writes every picture once and returns {name: path}."""
    folder.mkdir(parents=True, exist_ok=True)
    recipes = {
        "coast": lambda r: coast((0, 0, 1, 1)),
        "coast-dusk": lambda r: coast((0, 0, 1, 1), True, 0.7, 0.55, (40, 30, 90)),
        "path": lambda r: coast((0.45, 0.35, 1, 1), colour=1.15),
        "path-autumn": lambda r: coast((0.5, 0.3, 1, 0.95), True, 1.3, 0.95, (150, 70, 20)),
        "rocks": lambda r: coast((0, 0.2, 0.6, 0.9)),
        "rocks-grey": lambda r: coast((0.1, 0.25, 0.6, 0.85), True, 0.25),
        "headland": lambda r: coast((0.3, 0, 1, 0.55), colour=0.9),
        "headland-warm": lambda r: coast((0.25, 0, 0.95, 0.5), True, 1.1, 0.95, (190, 110, 60)),
        "ridge": lambda r: finish(ridges(r, ((96, 140, 196), (232, 224, 214)), (170, 184, 204), (34, 52, 44)), r),
        "ridge-dusk": lambda r: finish(ridges(r, ((38, 34, 84), (240, 140, 96)), (150, 96, 120), (20, 18, 34)), r),
        "ridge-snow": lambda r: finish(ridges(r, ((70, 110, 170), (206, 222, 240)), (226, 232, 242), (92, 108, 132)), r),
        "ridge-desert": lambda r: finish(ridges(r, ((116, 168, 206), (246, 226, 190)), (226, 176, 130), (128, 58, 30)), r),
        "lake": lambda r: finish(water(r, ((120, 164, 210), (244, 232, 214)), (56, 100, 128)), r),
        "lake-night": lambda r: finish(water(r, ((10, 14, 40), (70, 60, 110)), (26, 40, 74)), r),
        "city-lights": lambda r: finish(lights(r, (30, 24, 44), [(255, 170, 80), (255, 90, 90), (120, 180, 255), (255, 230, 160)]), r),
        "stage": lambda r: finish(lights(r, (60, 20, 70), [(255, 80, 200), (90, 120, 255), (255, 200, 90)]), r),
    }
    paths = {}
    for index, (name, recipe) in enumerate(recipes.items()):
        path = folder / f"{name}.jpg"
        if not path.exists():
            recipe(np.random.default_rng(900 + index)).save(path, quality=93)
        paths[name] = path
    return paths


if __name__ == "__main__":
    import sys
    build(Path(sys.argv[1]))
