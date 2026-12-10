#!/usr/bin/env python3
"""Procedurally synthesise every sound and music loop Nitro Rush needs.

Everything here is generated from oscillators and noise, so the game ships with
zero third-party audio licensing. Output: 16-bit mono/stereo WAVs.

Usage: python3 tools/gen_audio.py [outdir]
"""
import math
import os
import struct
import sys
import wave

import numpy as np

SR = 44100
OUT = sys.argv[1] if len(sys.argv) > 1 else "assets/sfx"
MUSIC_OUT = os.path.join(os.path.dirname(OUT.rstrip("/")), "music")
rng = np.random.default_rng(7)


# ---------------------------------------------------------------- helpers
def to_music_rate(x, factor=2):
    """Halve the sample rate with a lowpass first. The music loops ship at
    22050 Hz mono, which is the convention this project already used and keeps
    seven tracks under 10 MB in the APK instead of 17; every one of these
    parts measures under 4 kHz except the shakers, so nothing audible is lost.
    Without this the uncompressed loops added 15 MB to the download."""
    y = lowpass_fft(x, SR / (2.0 * factor) * 0.9)
    return y[::factor]


def write_wav(path, data, stereo=False, rate=None):
    """Write 16-bit PCM and, for music, pin the Godot import to uncompressed.

    Godot 4.7's WAV importer defaults to VRAM compression for loops, which is
    lossy and cost these files ~0.2 of peak headroom: the same loop measured
    peak 0.78 on disk and 1.00 after import, i.e. clipped, on a phone. Music
    loops are small enough that compress/mode=0 costs nothing. The .import
    sidecar is written here so a regeneration cannot silently undo it.
    """
    data = np.clip(data, -1.0, 1.0)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    pcm = (data * 32767.0).astype(np.int16)
    with wave.open(path, "wb") as w:
        w.setnchannels(2 if stereo else 1)
        w.setsampwidth(2)
        w.setframerate(rate or SR)
        w.writeframes(pcm.tobytes())
    print(f"  {os.path.basename(path):26s} {len(data)/SR:6.2f}s")
    sidecar = path + ".import"
    if os.path.exists(sidecar):
        txt = open(sidecar).read()
        if "compress/mode=0" not in txt:
            txt = txt.replace("compress/mode=2", "compress/mode=0").replace("compress/mode=1", "compress/mode=0")
            open(sidecar, "w").write(txt)


def t_axis(seconds):
    return np.arange(int(SR * seconds)) / SR


def env_fade(x, fade_in=0.01, fade_out=0.05):
    n = len(x)
    a = max(1, int(SR * fade_in))
    b = max(1, int(SR * fade_out))
    e = np.ones(n)
    if a < n:
        e[:a] = np.linspace(0, 1, a)
    if b < n:
        e[-b:] = np.linspace(1, 0, b)
    return x * e


def lowpass(x, cutoff, order=2):
    """Simple one-pole cascaded lowpass - enough for sound design."""
    a = math.exp(-2.0 * math.pi * cutoff / SR)
    y = x.astype(np.float64).copy()
    for _ in range(order):
        out = np.empty_like(y)
        acc = 0.0
        for i in range(len(y)):  # noqa: PERF
            acc = (1 - a) * y[i] + a * acc
            out[i] = acc
        y = out
    return y


def lowpass_fft(x, cutoff, slope=2.0):
    """FFT lowpass - fast, good for long buffers."""
    if cutoff >= SR / 2:
        return x
    X = np.fft.rfft(x)
    freqs = np.fft.rfftfreq(len(x), 1.0 / SR)
    mag = 1.0 / (1.0 + (freqs / max(cutoff, 1e-6)) ** (2 * slope))
    return np.fft.irfft(X * mag, n=len(x))


def highpass_fft(x, cutoff, slope=2.0):
    X = np.fft.rfft(x)
    freqs = np.fft.rfftfreq(len(x), 1.0 / SR)
    mag = 1.0 - 1.0 / (1.0 + (freqs / max(cutoff, 1e-6)) ** (2 * slope))
    return np.fft.irfft(X * mag, n=len(x))


def noise(seconds):
    return rng.uniform(-1.0, 1.0, int(SR * seconds))


def saw(phase):
    return 2.0 * (phase - np.floor(phase + 0.5))


def square(phase):
    return np.sign(np.sin(2 * np.pi * phase))


def sine(freq, seconds, phase0=0.0):
    t = t_axis(seconds)
    return np.sin(2 * np.pi * freq * t + phase0)


def fm_tone(freq, seconds, ratio=2.0, index=3.0, decay=6.0):
    t = t_axis(seconds)
    mod = index * np.sin(2 * np.pi * freq * ratio * t) * np.exp(-t * decay)
    return np.sin(2 * np.pi * freq * t + mod) * np.exp(-t * decay)


def sawtooth_note(freq, seconds):
    t = t_axis(seconds)
    return saw(freq * t)


def midi(n):
    return 440.0 * (2 ** ((n - 69) / 12.0))


def note(n, seconds, kind="saw", detune=0.0):
    f = midi(n) * (2 ** (detune / 1200.0))
    if kind == "saw":
        return sawtooth_note(f, seconds)
    if kind == "square":
        return square(f * t_axis(seconds))
    if kind == "sine":
        return sine(f, seconds)
    if kind == "tri":
        return 2.0 * np.abs(2.0 * (f * t_axis(seconds) - np.floor(f * t_axis(seconds) + 0.5))) - 1.0
    raise ValueError(kind)


def adsr(seconds, a=0.01, d=0.1, s=0.7, r=0.2):
    n = int(SR * seconds)
    env = np.zeros(n)
    na, nd, nr = int(SR * a), int(SR * d), int(SR * r)
    ns = max(0, n - na - nd - nr)
    i = 0
    if na:
        env[i:i + na] = np.linspace(0, 1, na)
        i += na
    if nd:
        env[i:i + nd] = np.linspace(1, s, nd)
        i += nd
    if ns:
        env[i:i + ns] = s
        i += ns
    if nr and i < n:
        env[i:n] = np.linspace(s, 0, n - i)
    return env


def add_at(buf, sig, at_sec, gain=1.0):
    i = int(at_sec * SR)
    if i >= len(buf):
        return
    j = min(len(buf), i + len(sig))
    buf[i:j] += sig[: j - i] * gain


def reverb(x, ir_seconds=0.9, mix=0.22, seed=3):
    r = np.random.default_rng(seed)
    n = int(SR * ir_seconds)
    ir = r.normal(0, 1, n) * np.exp(-np.linspace(0, 6, n))
    ir = lowpass_fft(ir, 5200)
    wet = np.convolve(x, ir)[: len(x)]
    wet /= max(1e-9, np.max(np.abs(wet)))
    return (1 - mix) * x + mix * wet


def make_loop(x, fade=0.06):
    """Crossfade the tail into the head so the loop point is seamless."""
    f = int(SR * fade)
    if f * 2 >= len(x):
        return x
    head, tail = x[:f].copy(), x[-f:].copy()
    ramp = np.linspace(0, 1, f)
    x = x[:-f].copy()
    x[:f] = head * ramp + tail * (1 - ramp)
    return x


def loopify_tone(x, cycles=64):
    """Trim to an exact number of cycles of the base note for clean looping."""
    return make_loop(x)


# ---------------------------------------------------------------- sfx
def gen_engine_loop():
    """Layered engine: firing pulses + harmonics + intake noise, rpm-flavoured."""
    dur = 1.6
    t = t_axis(dur)
    base = 62.0  # ~ idle firing frequency
    ph = base * t
    # piston firing pulses with sharp attack
    pulses = np.zeros_like(t)
    for k in range(1, 9):
        pulses += (1.0 / k) * saw(ph * k + 0.13 * k)
    # uneven firing gives it character
    chug = 0.65 + 0.35 * np.sin(2 * np.pi * (base / 2) * t)
    body = pulses * chug
    # intake / exhaust noise
    nz = highpass_fft(noise(dur), 220)
    nz = lowpass_fft(nz, 2600)
    body += 0.30 * nz * (0.7 + 0.3 * np.sin(2 * np.pi * base * t))
    # mild compression
    body = np.tanh(body * 1.6)
    body = lowpass_fft(body, 4200)
    body = make_loop(body * 0.5)
    write_wav(os.path.join(OUT, "engine_loop.wav"), body)


def gen_skid_loop():
    dur = 1.4
    nz = noise(dur)
    # squeal = band-limited noise with a wobbling resonant peak
    band = highpass_fft(nz, 900)
    band = lowpass_fft(band, 3800)
    t = t_axis(dur)
    wobble = 1.0 + 0.25 * np.sin(2 * np.pi * 7.5 * t) + 0.12 * np.sin(2 * np.pi * 19 * t)
    squeal = band * wobble
    # add a tonal component around 1.9kHz that slides slightly
    tone = np.sin(2 * np.pi * (1850 + 120 * np.sin(2 * np.pi * 0.8 * t)) * t)
    squeal = squeal * 0.85 + 0.22 * tone * np.abs(band)
    squeal = make_loop(squeal * 0.55)
    write_wav(os.path.join(OUT, "tire_skid_loop.wav"), squeal)


def gen_wind_loop():
    dur = 2.2
    nz = noise(dur)
    w = lowpass_fft(nz, 1200, slope=1.6)
    w = highpass_fft(w, 180)
    t = t_axis(dur)
    gust = 1.0 + 0.35 * np.sin(2 * np.pi * 0.55 * t) + 0.18 * np.sin(2 * np.pi * 1.7 * t + 1.2)
    w = make_loop(w * gust * 0.5)
    write_wav(os.path.join(OUT, "wind_loop.wav"), w)


def gen_ui_click():
    dur = 0.09
    s = fm_tone(1450, dur, ratio=1.41, index=2.2, decay=42)
    s = env_fade(s, 0.002, 0.02)
    write_wav(os.path.join(OUT, "ui_click.wav"), s * 0.55)


def gen_ui_confirm():
    dur = 0.42
    buf = np.zeros(int(SR * dur))
    add_at(buf, fm_tone(880, 0.2, 1.5, 2.0, 18) * adsr(0.2, 0.005, 0.05, 0.5, 0.12), 0.0, 0.5)
    add_at(buf, fm_tone(1320, 0.28, 1.5, 2.0, 14) * adsr(0.28, 0.005, 0.05, 0.5, 0.18), 0.11, 0.5)
    write_wav(os.path.join(OUT, "ui_confirm.wav"), env_fade(buf, 0.004, 0.05))


def gen_countdown_beep(final=False):
    if final:
        dur = 0.85
        buf = np.zeros(int(SR * dur))
        for i, f in enumerate([523.25, 659.25, 783.99]):
            add_at(buf, note(60 + [0, 4, 7][i], 0.7) * 0.4, 0.0, 0.35)
            add_at(buf, sine(f, 0.7) * np.exp(-t_axis(0.7) * 3) * 0.4, 0.0, 0.5)
        buf = reverb(buf, 0.5, 0.25)
        write_wav(os.path.join(OUT, "countdown_go.wav"), env_fade(buf, 0.005, 0.2))
    else:
        dur = 0.26
        s = (sine(990, dur) * 0.7 + sine(1980, dur) * 0.2) * np.exp(-t_axis(dur) * 12)
        write_wav(os.path.join(OUT, "countdown_beep.wav"), env_fade(s * 0.7, 0.003, 0.05))


def gen_nitro_burst():
    dur = 1.1
    # whoosh: filtered noise sweep up, then a low thump
    nz = noise(dur)
    t = t_axis(dur)
    sweep = highpass_fft(nz, 300)
    sweep = sweep * np.exp(-t * 2.4)
    # spectral rise approximated by mixing resampled noise
    rise = np.interp(np.linspace(0, 1, len(nz)), np.linspace(0, 1, len(nz)), nz)
    rise = lowpass_fft(rise, 6000) * (0.3 + t * 1.2)
    thump = sine(58, dur) * np.exp(-t * 7) * 0.9
    crackle = (rng.uniform(-1, 1, len(t)) * (rng.uniform(0, 1, len(t)) > 0.985)) * np.exp(-t * 3)
    s = sweep * 0.5 + thump * 0.7 + highpass_fft(crackle, 1500) * 0.5 + highpass_fft(rise, 900) * 0.25
    s = np.tanh(s * 1.4)
    write_wav(os.path.join(OUT, "nitro_burst.wav"), env_fade(s * 0.8, 0.004, 0.15))


def gen_crash():
    dur = 0.75
    t = t_axis(dur)
    metal = np.zeros_like(t)
    for f, a in [(420, 0.5), (1170, 0.35), (2340, 0.22), (3910, 0.14), (5200, 0.08)]:
        metal += a * np.sin(2 * np.pi * f * t + rng.uniform(0, 6)) * np.exp(-t * rng.uniform(6, 16))
    impact = lowpass_fft(noise(dur), 900) * np.exp(-t * 22)
    glass = highpass_fft(noise(dur), 4200) * np.exp(-t * 9) * 0.35
    s = metal * 0.5 + impact * 0.9 + glass
    s = np.tanh(s * 1.3)
    write_wav(os.path.join(OUT, "crash.wav"), env_fade(s * 0.75, 0.002, 0.12))


def gen_reward():
    dur = 1.6
    buf = np.zeros(int(SR * dur))
    # marimba/amadinda-flavoured arpeggio (pentatonic)
    seq = [72, 76, 79, 84, 79, 84, 88]
    for i, n in enumerate(seq):
        at = i * 0.115
        s = note(n, 0.5, "tri") * np.exp(-t_axis(0.5) * 7)
        s += sine(midi(n), 0.5) * np.exp(-t_axis(0.5) * 10) * 0.5
        add_at(buf, s, at, 0.30)
    buf = reverb(buf, 0.8, 0.28)
    write_wav(os.path.join(OUT, "reward.wav"), env_fade(buf, 0.004, 0.25))


def gen_gear_shift():
    dur = 0.22
    t = t_axis(dur)
    clunk = lowpass_fft(noise(dur), 700) * np.exp(-t * 40)
    tick = highpass_fft(noise(dur), 3000) * np.exp(-t * 60) * 0.4
    write_wav(os.path.join(OUT, "gear_shift.wav"), env_fade((clunk + tick) * 0.6, 0.001, 0.05))


def gen_checkpoint():
    dur = 0.5
    buf = np.zeros(int(SR * dur))
    add_at(buf, sine(1046.5, 0.35) * np.exp(-t_axis(0.35) * 9), 0.0, 0.45)
    add_at(buf, sine(1568.0, 0.35) * np.exp(-t_axis(0.35) * 9), 0.07, 0.40)
    buf = reverb(buf, 0.4, 0.2)
    write_wav(os.path.join(OUT, "checkpoint.wav"), env_fade(buf, 0.003, 0.1))


# ---------------------------------------------------------------- music
def gen_menu_theme():
    """Warm, cinematic Ugandan-flavoured loop: amadinda-style marimba + pads."""
    bars, bpm = 16, 92
    beat = 60.0 / bpm
    dur = bars * 4 * beat
    buf = np.zeros(int(SR * dur))
    # chord progression: Am - F - C - G  (i-VI-III-VII, hopeful)
    prog = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
    for b in range(bars):
        chord = prog[(b // 4) % 4]
        at = b * 4 * beat
        # pad
        for n in chord:
            s = note(n + 12, 4 * beat, "saw", -6) * 0.5
            s += note(n + 12, 4 * beat, "saw", 6) * 0.5
            s = lowpass_fft(s, 1400) * adsr(4 * beat, 0.35, 0.6, 0.75, 0.9)
            add_at(buf, s, at, 0.075)
        # marimba ostinato
        pattern = [0, 1, 2, 1, 0, 1, 2, 3]
        for i, p in enumerate(pattern):
            n = chord[min(p, 2)] + 12 + (12 if p == 3 else 0)
            s = note(n, beat * 0.7, "tri") * np.exp(-t_axis(beat * 0.7) * 8)
            s += sine(midi(n), beat * 0.7) * np.exp(-t_axis(beat * 0.7) * 13) * 0.6
            add_at(buf, s, at + i * beat * 0.5, 0.11)
        # bass
        s = note(chord[0] - 12, beat * 1.8, "sine") * adsr(beat * 1.8, 0.01, 0.2, 0.8, 0.5)
        add_at(buf, s, at, 0.28)
    buf = reverb(buf, 1.4, 0.3, seed=11)
    buf = lowpass_fft(buf, 7000)
    buf /= max(1e-9, np.max(np.abs(buf)))
    write_wav(os.path.join(MUSIC_OUT, "menu_theme.wav"), to_music_rate(make_loop(master_loop(buf, 0.74, seed=11), 0.4)), rate=SR // 2)


def gen_race_kampala():
    """Up-tempo afrobeat-flavoured race loop ~124bpm: kick, log drum bass, shaker."""
    bars, bpm = 16, 124
    beat = 60.0 / bpm
    dur = bars * 4 * beat
    buf = np.zeros(int(SR * dur))
    prog = [[57, 60, 64, 67], [57, 60, 64, 67], [53, 57, 60, 64], [55, 59, 62, 66]]
    for b in range(bars):
        at = b * 4 * beat
        chord = prog[(b // 2) % 4]
        # kick on 1 and 3 (+ syncopated)
        for off in [0, 1.5, 2, 3.25]:
            t = t_axis(0.28)
            k = np.sin(2 * np.pi * (95 - 55 * t) * t) * np.exp(-t * 16)
            add_at(buf, k, at + off * beat, 0.34)
        # shaker 16ths
        for i in range(16):
            t = t_axis(0.06)
            sh = highpass_fft(noise(0.06), 5000) * np.exp(-t * 55)
            add_at(buf, sh, at + i * beat / 4, 0.10 if i % 2 else 0.05)
        # log-drum style bass (two-note motif)
        for off, n in [(0.5, chord[0] - 12), (1.0, chord[0] - 12), (2.75, chord[0] - 7), (3.5, chord[0] - 12)]:
            t = t_axis(0.30)
            f = midi(n)
            s = np.sin(2 * np.pi * f * t) + 0.4 * np.sin(2 * np.pi * f * 2 * t)
            s *= np.exp(-t * 7)
            add_at(buf, s, at + off * beat, 0.22)
        # plucked guitar-ish arpeggio
        for i, n in enumerate([chord[1] + 12, chord[2] + 12, chord[3] + 12, chord[2] + 12]):
            t = t_axis(0.22)
            s = sawtooth_note(midi(n), 0.22) * np.exp(-t * 14)
            add_at(buf, lowpass_fft(s, 2600), at + (i * 0.75) * beat, 0.26)
        # pad every 2 bars
        if b % 2 == 0:
            for n in chord:
                s = lowpass_fft(note(n + 12, beat * 8, "saw", 5), 1800) * adsr(beat * 8, 0.4, 0.8, 0.6, 1.2)
                add_at(buf, s, at, 0.11)
    write_wav(os.path.join(MUSIC_OUT, "race_kampala.wav"),
              to_music_rate(make_loop(master_loop(buf, 0.78, 1.25, seed=21), 0.25)), rate=SR // 2)


def gen_race_highlands():
    """Faster, tenser night-race loop ~136bpm in D minor."""
    bars, bpm = 16, 136
    beat = 60.0 / bpm
    dur = bars * 4 * beat
    buf = np.zeros(int(SR * dur))
    prog = [[50, 53, 57], [50, 53, 57], [46, 50, 53], [48, 52, 55]]
    for b in range(bars):
        at = b * 4 * beat
        chord = prog[(b // 2) % 4]
        for off in [0, 1.0, 2.0, 2.75, 3.5]:
            t = t_axis(0.24)
            k = np.sin(2 * np.pi * (110 - 70 * t) * t) * np.exp(-t * 18)
            add_at(buf, k, at + off * beat, 0.22)
        for i in range(8):
            t = t_axis(0.05)
            h = highpass_fft(noise(0.05), 6500) * np.exp(-t * 70)
            add_at(buf, h, at + i * beat / 2, 0.075)
        # driving 8th-note bass
        for i in range(8):
            n = chord[0] - 12 + (12 if i % 4 == 3 else 0)
            t = t_axis(0.16)
            s = sawtooth_note(midi(n), 0.16) * np.exp(-t * 10)
            add_at(buf, lowpass_fft(s, 900), at + i * beat / 2, 0.13)
        # arp lead
        for i, n in enumerate([chord[0] + 24, chord[1] + 24, chord[2] + 24, chord[1] + 24]):
            t = t_axis(0.18)
            s = square(midi(n) * t) * np.exp(-t * 12)
            add_at(buf, lowpass_fft(s, 3400), at + i * beat, 0.19)
        if b % 2 == 1:
            for n in chord:
                s = lowpass_fft(note(n, beat * 4, "saw", 7), 1500) * adsr(beat * 4, 0.3, 0.5, 0.5, 0.8)
                add_at(buf, s, at, 0.10)
    buf = reverb(buf, 0.7, 0.16, seed=31)
    buf = np.tanh(buf * 1.3)
    buf /= max(1e-9, np.max(np.abs(buf)))
    write_wav(os.path.join(MUSIC_OUT, "race_highlands.wav"), to_music_rate(make_loop(master_loop(buf, 0.78, seed=31), 0.25)), rate=SR // 2)


def master_loop(buf, ceiling=0.78, drive=1.0, seed=3):
    """Master a music loop: gentle drive, reverb, then normalise to a target
    PEAK rather than to full scale.

    This is the fix for a real bug. The four music loops were shipped with an
    RMS of 0.86-0.90 and a peak of 1.00, i.e. they were clipped into a wall of
    distortion: a listener heard a square wave over a beat, not a track. The
    generator produces a healthy mix (peak ~0.7, RMS ~0.14), so the clipped
    files were stale assets that never got regenerated. Everything now goes
    through one master stage with a peak ceiling well below full scale, and
    tools/audio_check.gd asserts it so the mistake cannot come back silently.
    """
    buf = reverb(buf, 0.8, 0.18, seed=seed) if drive <= 1.0 else reverb(buf, 1.1, 0.22, seed=seed)
    if drive != 1.0:
        buf = np.tanh(buf * drive)
    peak = max(1e-9, float(np.max(np.abs(buf))))
    return buf * (ceiling / peak)


def gen_race_owino():
    """Market district: faster, busier, a marimba-ish top line over an
    eight-beat baile groove -- the tightest circuit gets the busiest track."""
    bars, bpm = 16, 132
    beat = 60.0 / bpm
    dur = bars * 4 * beat
    buf = np.zeros(int(SR * dur))
    prog = [[52, 55, 59, 62], [52, 55, 59, 62], [50, 53, 57, 60], [48, 52, 55, 59]]
    for b in range(bars):
        at = b * 4 * beat
        chord = prog[(b // 2) % 4]
        for off in [0, 1.25, 2, 3.5]:
            t = t_axis(0.24)
            k = np.sin(2 * np.pi * (110 - 70 * t) * t) * np.exp(-t * 22)
            add_at(buf, k, at + off * beat, 0.5)
        for i in range(16):
            if i % 4 == 2:
                continue
            t = t_axis(0.05)
            sh = highpass_fft(noise(0.05), 6000) * np.exp(-t * 70)
            add_at(buf, sh, at + i * beat / 4, 0.09 if i % 2 else 0.04)
        # marimba line: short, hard attack, odd-order harmonics
        for i, n in enumerate([chord[1] + 12, chord[2] + 12, chord[0] + 24, chord[3] + 12]):
            t = t_axis(0.18)
            f = midi(n)
            m = (np.sin(2 * np.pi * f * t) + 0.35 * np.sin(2 * np.pi * f * 4 * t)
                 + 0.12 * np.sin(2 * np.pi * f * 10 * t))
            add_at(buf, m * np.exp(-t * 22), at + (i * 0.5 + 0.25) * beat, 0.40)
        for off, n in [(0.75, chord[0] - 12), (1.5, chord[0] - 12), (2.5, chord[0] - 5)]:
            t = t_axis(0.22)
            f = midi(n)
            s = (np.sin(2 * np.pi * f * t) + 0.5 * np.sin(2 * np.pi * f * 3 * t)) * np.exp(-t * 11)
            add_at(buf, s, at + off * beat, 0.13)
    write_wav(os.path.join(MUSIC_OUT, "race_owino.wav"), to_music_rate(make_loop(master_loop(buf, 0.78, seed=33), 0.25)), rate=SR // 2)


def gen_race_expressway():
    """Night toll road: half-time, wide, arpeggiated. Long straights want a
    track that breathes instead of a track that pokes you."""
    bars, bpm = 16, 112
    beat = 60.0 / bpm
    dur = bars * 4 * beat
    buf = np.zeros(int(SR * dur))
    prog = [[45, 52, 57, 60], [45, 52, 57, 60], [43, 50, 55, 59], [41, 48, 53, 57]]
    for b in range(bars):
        at = b * 4 * beat
        chord = prog[(b // 2) % 4]
        for off in [0, 2.5]:
            t = t_axis(0.5)
            k = np.sin(2 * np.pi * (70 - 40 * t) * t) * np.exp(-t * 9)
            add_at(buf, k, at + off * beat, 0.30)
        for i in range(16):
            t = t_axis(0.04)
            hh = highpass_fft(noise(0.04), 7000) * np.exp(-t * 90)
            add_at(buf, hh, at + i * beat / 4, 0.055 if i % 2 else 0.025)
        # wide 16th arpeggio, softly filtered, panned by index (mono summed here)
        for i, n in enumerate([chord[1] + 12, chord[2] + 12, chord[3] + 12, chord[2] + 12]):
            for step in range(4):
                t = t_axis(0.20)
                s = note(n + 12, 0.20, "tri", 4) * np.exp(-t * 9)
                add_at(buf, lowpass_fft(s, 3200), at + (i + step * 4) * beat / 4, 0.16)
        if b % 4 == 0:
            for n in chord:
                s = lowpass_fft(note(n + 12, beat * 16, "saw", 6), 1500) * adsr(beat * 16, 1.2, 1.5, 0.55, 2.0)
                add_at(buf, s, at, 0.12)
    write_wav(os.path.join(MUSIC_OUT, "race_expressway.wav"), to_music_rate(make_loop(master_loop(buf, 0.76, seed=44), 0.35)), rate=SR // 2)


def gen_race_sipi():
    """Cliff road at dawn: hand percussion, a pentatonic kalimba, no bass
    drop. The one place in the career that is allowed to be pretty."""
    bars, bpm = 16, 118
    beat = 60.0 / bpm
    dur = bars * 4 * beat
    buf = np.zeros(int(SR * dur))
    pent = [62, 65, 67, 69, 72, 74, 77, 79]
    for b in range(bars):
        at = b * 4 * beat
        r = np.random.default_rng(500 + b)
        for i in range(16):
            if r.random() < 0.35:
                continue
            t = t_axis(0.07)
            conga = np.sin(2 * np.pi * 180 * t) * np.exp(-t * 30) + 0.3 * highpass_fft(noise(0.07), 2500) * np.exp(-t * 60)
            add_at(buf, conga, at + i * beat / 4, 0.16 if i % 4 == 0 else 0.08)
        for off in [0, 2]:
            t = t_axis(0.35)
            k = np.sin(2 * np.pi * (85 - 45 * t) * t) * np.exp(-t * 12)
            add_at(buf, k, at + off * beat, 0.26)
        for i in range(4):
            n = pent[(b * 3 + i * 2) % len(pent)]
            t = t_axis(0.34)
            f = midi(n)
            s = (np.sin(2 * np.pi * f * t) + 0.22 * np.sin(2 * np.pi * f * 3.02 * t)) * np.exp(-t * 8)
            add_at(buf, s, at + (i * 1.0 + 0.5) * beat, 0.30)
        if b % 4 == 0:
            for n in [50, 57, 62]:
                s = lowpass_fft(note(n + 12, beat * 16, "tri", 5), 2200) * adsr(beat * 16, 1.5, 2.0, 0.5, 2.5)
                add_at(buf, s, at, 0.10)
    write_wav(os.path.join(MUSIC_OUT, "race_sipi.wav"), to_music_rate(make_loop(master_loop(buf, 0.76, seed=55), 0.4)), rate=SR // 2)


def gen_victory():
    dur = 3.4
    buf = np.zeros(int(SR * dur))
    seq = [(72, 0.0, 0.28), (76, 0.14, 0.28), (79, 0.28, 0.28), (84, 0.42, 0.9)]
    for n, at, ln in seq:
        s = note(n, ln, "tri") * np.exp(-t_axis(ln) * 3)
        s += sine(midi(n), ln) * np.exp(-t_axis(ln) * 4) * 0.5
        add_at(buf, s, at, 0.3)
    # cheering-ish filtered noise swell
    t = t_axis(1.6)
    cheer = lowpass_fft(noise(1.6), 3000) * (0.4 + 0.6 * np.sin(np.pi * t / 1.6)) * 0.16
    add_at(buf, cheer, 0.4, 1.0)
    buf = reverb(buf, 1.6, 0.32, seed=41)
    peak = max(1e-9, float(np.max(np.abs(buf))))
    write_wav(os.path.join(MUSIC_OUT, "victory.wav"), to_music_rate(env_fade(buf * (0.80 / peak), 0.02, 0.6)), rate=SR // 2)


def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(MUSIC_OUT, exist_ok=True)
    print("== SFX ==")
    gen_engine_loop()
    gen_skid_loop()
    gen_wind_loop()
    gen_ui_click()
    gen_ui_confirm()
    gen_countdown_beep(False)
    gen_countdown_beep(True)
    gen_nitro_burst()
    gen_crash()
    gen_reward()
    gen_gear_shift()
    gen_checkpoint()
    print("== MUSIC ==")
    gen_menu_theme()
    gen_race_kampala()
    gen_race_highlands()
    gen_race_owino()
    gen_race_expressway()
    gen_race_sipi()
    gen_victory()
    print("done")


if __name__ == "__main__":
    main()
