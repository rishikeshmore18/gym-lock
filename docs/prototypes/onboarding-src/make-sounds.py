"""Makes the onboarding's interface sounds. python3 make-sounds.py OUTPUT_DIR

Everything is built from sine partials and filtered noise, so the app owns all of it.
Short, dry and low: a machined dial and a heavy lock, not a game.
"""
import sys, wave, pathlib
import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100
rng = np.random.default_rng(7)
out = pathlib.Path(sys.argv[1])

t = lambda d: np.arange(int(SR * d)) / SR
def env(n, a, d):
    x = np.arange(n) / SR
    return np.minimum(1, x / max(a, 1e-4)) * np.exp(-x / d)
def band(x, lo, hi, order=2):
    return sosfilt(butter(order, [lo, hi], "band", fs=SR, output="sos"), x)
def low(x, f, order=2):
    return sosfilt(butter(order, f, "low", fs=SR, output="sos"), x)
def noise(d): return rng.standard_normal(int(SR * d))
def tone(f, d, a, dec, f1=None):
    x = t(d); f = f if f1 is None else np.linspace(f, f1, len(x))
    return np.sin(2 * np.pi * np.cumsum(np.broadcast_to(f, x.shape)) / SR) * env(len(x), a, dec)
def mix(*parts):
    n = max(len(p) + int(o * SR) for o, p in parts); y = np.zeros(n)
    for o, p in parts: i = int(o * SR); y[i:i + len(p)] += p
    return y
def room(y, wet=.18, d=.35):
    """a small dark room"""
    ir = low(noise(d) * np.exp(-t(d) / (d / 5)), 2600); ir /= np.sqrt((ir ** 2).sum())
    tail = np.convolve(y, ir); y = np.pad(y, (0, len(tail) - len(y))); return y + tail * wet
def save(name, y, peak):
    y = y / np.abs(y).max() * peak
    f = min(len(y), int(.008 * SR)); y[-f:] *= np.linspace(1, 0, f)
    with wave.open(str(out / f"ob_{name}.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((y * 32767).astype("<i2").tobytes())

click = lambda f, d, dec, n=.5: tone(f, d, .0004, dec) + n * band(noise(d), f * .8, min(f * 2.6, 18000)) * env(int(SR * d), .0002, dec * .45)
out.mkdir(parents=True, exist_ok=True)

save("tick", click(2300, .03, .004, .35), .16)
save("notch", mix((0, click(1350, .05, .009, .4)), (0, tone(420, .05, .0005, .012) * .7)), .30)
save("grab", mix((0, tone(190, .09, .001, .022)), (0, click(900, .04, .006, .5) * .4)), .30)
save("release", mix((0, tone(150, .11, .001, .028)), (.004, click(700, .04, .008, .5) * .35)), .28)
save("tap", mix((0, tone(520, .06, .0008, .012, 430)), (0, click(1700, .03, .004, .4) * .3)), .26)
save("select", mix((0, tone(660, .09, .001, .02)), (.0, click(2000, .03, .004, .3) * .25), (.018, tone(990, .09, .001, .018) * .35)), .24)
save("light", mix((0, tone(1318, .16, .002, .04)), (0, tone(2637, .1, .002, .02) * .22)), .12)
n = int(SR * .42); sweep = noise(.42) * np.sin(np.linspace(0, np.pi, n)) ** 2
save("open", low(band(sweep, 180, 1400), 1200), .16)
save("lock", room(mix((0, click(1500, .05, .007, .7) * .5), (.035, tone(118, .2, .001, .05)), (.035, click(620, .08, .014, .8) * .8), (.05, click(2400, .04, .006, .4) * .25))), .55)
save("unlock", room(mix((0, click(1900, .05, .006, .7) * .6), (.05, click(900, .07, .011, .6)), (.055, tone(170, .16, .001, .04) * .8), (.11, tone(784, .5, .004, .16) * .30), (.17, tone(1175, .55, .004, .18) * .26)), .22), .5)
save("drop", mix((0, tone(240, .07, .001, .014, 170)), (0, click(1100, .03, .004, .5) * .3)), .20)
save("rise", room(mix(*[(i * .055, tone(f, .3, .004, .08) * (.5 + i * .1)) for i, f in enumerate([392, 494, 587, 740, 880])]), .2), .26)
save("success", room(mix((0, tone(587, .5, .003, .15)), (.09, tone(880, .6, .003, .2)), (.09, tone(1760, .3, .003, .08) * .12), (0, tone(147, .16, .002, .05) * .5)), .22), .34)

def hit(depth, crack, d=.6):
    n = int(SR * d)
    body = tone(95 - depth * 14, d, .001, .07 + depth * .03, 48)
    stone = band(noise(d), 180, 1700) * env(n, .0006, .045 + depth * .02)
    grit = sum(np.concatenate([np.zeros(int(o * SR)), band(noise(.05), 900, 5200) * env(int(SR * .05), .0004, .006), np.zeros(max(0, n - int(o * SR) - int(SR * .05)))])[:n] for o in np.sort(rng.uniform(.02, .3, crack)))
    return room(body * 1.1 + stone * .9 + grit * .5, .25, .5)
for i, (d, c, p) in enumerate([(0, 4, .5), (.6, 7, .58), (1.2, 11, .66), (2, 18, .8)], 1): save(f"hit{i}", hit(d, c), p)
def rubble(d, count, lo, hi, dec):
    n = int(SR * d); y = low(band(noise(d), 60, 900), 700) * env(n, .03, d / 3.2) * 1.2
    for o in np.sort(rng.beta(1.1, 2.6, count)) * (d - .15):
        f = rng.uniform(lo, hi); k = int(o * SR); L = int(SR * .12)
        y[k:k + L] += (tone(f, .12, .0006, dec) + band(noise(.12), f * .9, f * 4) * env(L, .0004, dec * .7)) * rng.uniform(.2, .9) * (1 - o / d * .6)
    return y
save("collapse", room(rubble(2.3, 60, 110, 520, .025), .3, .8), .7)
save("stone", room(mix((0, tone(140, .12, .001, .026, 105)), (0, band(noise(.1), 260, 2100) * env(int(SR * .1), .0004, .014))), .15), .34)
save("shatter", room(mix((0, tone(78, .5, .001, .12, 42) * 1.3), (0, rubble(1.3, 46, 240, 1500, .014))), .28, .7), .7)
save("dawn", room(mix(*[(o, low(tone(f, 1.1, .12, .42), 2400) * g) for o, f, g in [(0, 294, .7), (.1, 440, .6), (.22, 587, .5), (.34, 880, .25)]]), .3, .8), .26)
print(sorted(p.name for p in out.glob("ob_*.wav")))
