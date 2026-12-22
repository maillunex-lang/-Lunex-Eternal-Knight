#!/usr/bin/env python3
"""
LUNEX: ETERNAL KNIGHT — procedural music & SFX generator (task P21).

Everything is synthesized from scratch with numpy/scipy (additive band-limited
harmonic synthesis, filtered noise, generated convolution reverb). No external
samples are used, so the output is free of third-party rights.

Outputs (into ../GodotProject/audio/ by default):
  music_title.ogg  epic title theme,   seamless loop, 80.0 s (24 bars @ 72 BPM, D minor)
  music_world.ogg  calm open-world,    seamless loop, 75.0 s (20 bars @ 64 BPM, E minor)
  music_boss.ogg   tense boss theme,   seamless loop, 54.9 s (32 bars @ 140 BPM, D phrygian-ish)
  sfx_*.ogg        12 short effects

Looping technique: music is rendered a few seconds past the loop point and the
tail (note releases + reverb + delay) is wrapped back onto the beginning, so
the end flows into the start with no click and no gap. In Godot, enable
"Loop" in the .ogg import settings (or set stream.loop = true in code).

Usage:
  python3 generate_audio.py [--out DIR] [--only name1,name2] [--keep-wav DIR]

Requires: numpy, scipy, ffmpeg with libvorbis.
Deterministic: fixed seeds, re-running reproduces the same audio.
"""

import argparse
import os
import subprocess
import sys
import tempfile

import numpy as np
from scipy import signal
from scipy.io import wavfile

SR = 44100


# --------------------------------------------------------------------------- #
# Basics
# --------------------------------------------------------------------------- #
def mf(midi: float) -> float:
    """MIDI note number -> frequency in Hz."""
    return 440.0 * 2.0 ** ((midi - 69) / 12.0)


def envelope(n: int, attack: float, release: float, sustain: float = 1.0,
             decay_to: float | None = None) -> np.ndarray:
    """Raised-cosine attack/release envelope (times in seconds)."""
    env = np.full(n, sustain, dtype=np.float64)
    a = min(int(attack * SR), n)
    r = min(int(release * SR), n)
    if a > 0:
        env[:a] *= 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, a))
    if decay_to is not None and n > a:
        t = np.arange(n - a) / SR
        env[a:] *= decay_to + (1.0 - decay_to) * np.exp(-t / max(0.05, (n / SR) / 3.0))
    if r > 0:
        env[-r:] *= 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, r))
    return env


def _filter(x: np.ndarray, kind: str, freq, order: int = 2) -> np.ndarray:
    sos = signal.butter(order, freq, btype=kind, fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def lowpass(x, freq, order=2):
    return _filter(x, "lowpass", min(freq, SR / 2 - 100), order)


def highpass(x, freq, order=2):
    return _filter(x, "highpass", max(freq, 10), order)


def bandpass(x, lo, hi, order=2):
    return _filter(x, "bandpass", [lo, min(hi, SR / 2 - 100)], order)


def sweep_noise(dur: float, f0: float, f1: float, rng, width_oct: float = 1.0,
                mode: str = "band") -> np.ndarray:
    """Noise whose band/low-pass centre sweeps f0 -> f1 (STFT masking)."""
    n = int(dur * SR)
    x = rng.standard_normal(n + 2048)
    f, t, z = signal.stft(x, SR, nperseg=1024, noverlap=768)
    centre = np.exp(np.linspace(np.log(f0), np.log(f1), z.shape[1]))
    freqs = np.maximum(f, 1.0)[:, None]
    if mode == "band":
        mask = np.exp(-0.5 * (np.log2(freqs / centre[None, :]) / (width_oct / 2)) ** 2)
    else:  # lowpass sweep
        mask = 1.0 / (1.0 + (freqs / centre[None, :]) ** 4)
    _, y = signal.istft(z * mask, SR, nperseg=1024, noverlap=768)
    y = y[:n]
    peak = np.max(np.abs(y)) or 1.0
    return (y / peak).astype(np.float64)


# --------------------------------------------------------------------------- #
# Instruments (all return mono float64, roughly peak-normalised)
# --------------------------------------------------------------------------- #
def harmonic_tone(freq, dur, amp_fn, cutoff=6000.0, attack=0.05, release=0.15,
                  vibrato_cents=0.0, vibrato_rate=5.4, vibrato_delay=0.25,
                  detunes=(0.0,), random_phase=False, rng=None, decay_to=None):
    """Band-limited additive tone. amp_fn(k, k*freq) -> harmonic amplitude."""
    n = max(1, int(dur * SR))
    t = np.arange(n) / SR
    # vibrato phase deviation (radians, for the fundamental)
    vib = np.zeros(n)
    if vibrato_cents > 0:
        depth = freq * (np.log(2) * vibrato_cents / 1200.0) / vibrato_rate
        ramp = np.clip((t - vibrato_delay) / 0.35, 0, 1)
        vib = depth * ramp * np.sin(2 * np.pi * vibrato_rate * t)
    out = np.zeros(n)
    norm = 0.0
    for det in detunes:
        f = freq * 2.0 ** (det / 1200.0)
        base_phase = 2 * np.pi * f * t + vib * (f / freq)
        k = 1
        while k * f < cutoff and k <= 40:
            amp = amp_fn(k, k * f)
            if amp > 1e-4:
                phase0 = rng.uniform(0, 2 * np.pi) if (random_phase and rng is not None) else 0.0
                out += amp * np.sin(k * base_phase + phase0)
                if det == detunes[0]:
                    norm += amp
            k += 1
    out /= max(norm, 1e-6) * len(detunes)
    out *= envelope(n, attack, release, decay_to=decay_to)
    return out


def string_pad(midi, dur, rng, bright=1.0):
    """Warm detuned string-section pad."""
    return harmonic_tone(
        mf(midi), dur,
        lambda k, f: 1.0 / k ** (1.22 / bright),
        cutoff=6500 * bright, attack=min(1.1, dur * 0.35), release=min(1.2, dur * 0.4),
        vibrato_cents=9, vibrato_rate=4.6, vibrato_delay=0.6,
        detunes=(-5.0, 0.0, 5.0), random_phase=True, rng=rng) * 1.6


def choir_pad(midi, dur, rng):
    """'Ah' choir pad: formant-weighted harmonics + slow vibrato."""
    formants = [(730, 260, 1.0), (1090, 320, 0.55), (2440, 520, 0.28)]

    def amp(k, f):
        a = 0.22 / k
        for fc, bw, g in formants:
            a += g * np.exp(-0.5 * ((f - fc) / bw) ** 2) / np.sqrt(k)
        return a

    tone = harmonic_tone(
        mf(midi), dur, amp, cutoff=7000,
        attack=min(0.9, dur * 0.35), release=min(1.0, dur * 0.4),
        vibrato_cents=16, vibrato_rate=4.9, vibrato_delay=0.45,
        detunes=(-7.0, 6.0), random_phase=True, rng=rng)
    breath = lowpass(rng.standard_normal(len(tone)), 2600)
    breath *= envelope(len(tone), min(0.9, dur * 0.35), min(1.0, dur * 0.4))
    return tone * 1.5 + breath * 0.012


def pluck(midi, dur=2.2, bright=1.0, tau=1.15):
    """Harp / fingerpicked string: harmonics decay, highs faster."""
    freq = mf(midi)
    n = int(dur * SR)
    t = np.arange(n) / SR
    out = np.zeros(n)
    norm = 0.0
    k = 1
    while k * freq < 12500 * bright and k <= 24:
        amp = 1.0 / k ** (1.35 / bright)
        tau_k = tau / (1.0 + 0.55 * (k - 1))
        out += amp * np.sin(2 * np.pi * k * freq * t) * np.exp(-t / tau_k)
        norm += amp
        k += 1
    out /= norm
    out *= envelope(n, 0.004, 0.08)
    return out * 1.7


def flute(midi, dur, rng):
    freq = mf(midi)
    tone = harmonic_tone(
        freq, dur,
        lambda k, f: {1: 1.0, 2: 0.30, 3: 0.08, 4: 0.025}.get(k, 0.0),
        cutoff=6000, attack=min(0.09, dur * 0.3), release=min(0.16, dur * 0.35),
        vibrato_cents=22, vibrato_rate=5.6, vibrato_delay=0.28)
    breath = bandpass(rng.standard_normal(len(tone)), freq * 1.6, freq * 4.2)
    breath *= envelope(len(tone), min(0.12, dur * 0.3), min(0.16, dur * 0.35))
    return tone * 1.25 + breath * 0.07


def string_lead(midi, dur):
    """Solo violin-ish lead."""
    return harmonic_tone(
        mf(midi), dur, lambda k, f: 1.0 / k ** 1.05,
        cutoff=5200, attack=min(0.1, dur * 0.3), release=min(0.18, dur * 0.35),
        vibrato_cents=26, vibrato_rate=5.5, vibrato_delay=0.22,
        detunes=(-3.0, 3.0)) * 1.55


def horn(midi, dur):
    """Dark french-horn / low-brass voice."""
    return harmonic_tone(
        mf(midi), dur, lambda k, f: 1.0 / k ** 1.5,
        cutoff=2900, attack=min(0.07, dur * 0.35), release=min(0.14, dur * 0.35),
        vibrato_cents=10, vibrato_rate=4.8, vibrato_delay=0.3,
        detunes=(-4.0, 4.0)) * 1.7


def cello_bass(midi, dur):
    return harmonic_tone(
        mf(midi), dur, lambda k, f: 1.0 / k ** 1.45,
        cutoff=950, attack=min(0.16, dur * 0.3), release=min(0.25, dur * 0.35),
        vibrato_cents=7, vibrato_rate=4.4, vibrato_delay=0.5,
        detunes=(-3.0, 3.0)) * 1.7


def spiccato(midi, dur=0.22):
    """Short bowed ostinato note."""
    return harmonic_tone(
        mf(midi), dur, lambda k, f: 1.0 / k ** 1.15,
        cutoff=4800, attack=0.012, release=dur * 0.75,
        detunes=(-4.0, 4.0), decay_to=0.25) * 1.6


def bell(midi, dur=2.4, bright=1.0):
    freq = mf(midi)
    n = int(dur * SR)
    t = np.arange(n) / SR
    partials = [(1.0, 1.0, 1.0), (2.76, 0.55, 0.55), (5.40, 0.30, 0.32),
                (8.93, 0.16, 0.18), (13.3, 0.07, 0.10)]
    out = np.zeros(n)
    for ratio, amp, tau_rel in partials:
        if ratio * freq > 15000 * bright:
            continue
        out += amp * np.sin(2 * np.pi * ratio * freq * t) * np.exp(-t / (0.85 * tau_rel))
    out *= envelope(n, 0.003, 0.06)
    return out * 0.95


# --- percussion ------------------------------------------------------------ #
def drum_membrane(dur, f_start, f_end, rng, noise_amt=0.25, noise_lp=900):
    """Taiko / kick / tom: pitch-dropping sine + skin noise."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    freq = f_end + (f_start - f_end) * np.exp(-t / 0.045)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    body = np.sin(phase) * np.exp(-t / (dur * 0.42))
    skin = lowpass(rng.standard_normal(n), noise_lp) * np.exp(-t / 0.035) * noise_amt
    return (body + skin) * envelope(n, 0.002, 0.03)


def taiko(rng, big=True):
    return drum_membrane(1.15 if big else 0.8, 118 if big else 142, 46 if big else 58,
                         rng, noise_amt=0.32, noise_lp=760)


def kick(rng):
    return drum_membrane(0.55, 132, 43, rng, noise_amt=0.18, noise_lp=1100)


def tom(rng, midi=45):
    f = mf(midi)
    return drum_membrane(0.7, f * 1.35, f, rng, noise_amt=0.22, noise_lp=1300)


def war_snare(rng):
    n = int(0.42 * SR)
    t = np.arange(n) / SR
    noise = bandpass(rng.standard_normal(n), 900, 6500) * np.exp(-t / 0.085)
    body = np.sin(2 * np.pi * 196 * t) * np.exp(-t / 0.07) * 0.55
    return (noise * 0.85 + body) * envelope(n, 0.001, 0.03)


def shaker(rng, dur=0.14):
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = highpass(rng.standard_normal(n), 6200)
    x *= (1 - np.exp(-t / 0.012)) * np.exp(-t / (dur * 0.45))
    peak = np.max(np.abs(x)) or 1.0
    return x / peak * 0.8


def crash(rng, dur=2.6):
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = highpass(rng.standard_normal(n), 5200) * np.exp(-t / 0.85)
    x += highpass(rng.standard_normal(n), 8800) * np.exp(-t / 0.4) * 0.6
    peak = np.max(np.abs(x)) or 1.0
    return x / peak * envelope(n, 0.002, 0.25)


def frame_drum(rng):
    return drum_membrane(0.65, 96, 62, rng, noise_amt=0.12, noise_lp=620)


# --------------------------------------------------------------------------- #
# Mixer + effects
# --------------------------------------------------------------------------- #
class Mixer:
    """Stereo dry bus + reverb send + delay send, rendered past the loop point."""

    def __init__(self, seconds: float):
        self.n = int(seconds * SR)
        self.dry = np.zeros((self.n, 2))
        self.rev = np.zeros((self.n, 2))
        self.dly = np.zeros((self.n, 2))

    def add(self, mono, start: float, gain: float = 1.0, pan: float = 0.0,
            rev: float = 0.3, dly: float = 0.0):
        if mono is None or len(mono) == 0:
            return
        i0 = int(start * SR)
        if i0 >= self.n:
            return
        seg = mono
        if i0 < 0:
            seg = seg[-i0:]
            i0 = 0
        seg = seg[: self.n - i0]
        ang = (pan + 1.0) * np.pi / 4.0
        gl, gr = np.cos(ang) * gain, np.sin(ang) * gain
        self.dry[i0:i0 + len(seg), 0] += seg * gl
        self.dry[i0:i0 + len(seg), 1] += seg * gr
        if rev:
            self.rev[i0:i0 + len(seg), 0] += seg * gl * rev
            self.rev[i0:i0 + len(seg), 1] += seg * gr * rev
        if dly:
            self.dly[i0:i0 + len(seg), 0] += seg * gl * dly
            self.dly[i0:i0 + len(seg), 1] += seg * gr * dly


def make_reverb_ir(rng, seconds=3.4, tau=0.95, lp=4600):
    """Generated stereo hall impulse: early reflections + decaying noise."""
    n = int(seconds * SR)
    t = np.arange(n) / SR
    ir = np.zeros((n, 2))
    for ch in range(2):
        noise = rng.standard_normal(n) * np.exp(-t / tau)
        noise[: int(0.012 * SR)] *= np.linspace(0, 1, int(0.012 * SR))  # pre-delay ramp
        ir[:, ch] = lowpass(noise, lp)
        for delay_ms, g in [(23, 0.5), (41, 0.38), (67, 0.28), (97, 0.2)]:
            i = int((delay_ms + ch * 7) / 1000 * SR)
            ir[i, ch] += g * (1 if ch == 0 else -0.8)
    ir /= np.sqrt(np.sum(ir ** 2) / 2)  # unit energy per channel (avg)
    return ir


def apply_reverb(send, ir, wet):
    out = np.zeros_like(send)
    for ch in range(2):
        wet_ch = signal.fftconvolve(send[:, ch], ir[:, ch])[: len(send)]
        cross = signal.fftconvolve(send[:, 1 - ch], ir[:, ch])[: len(send)]
        out[:, ch] = wet * (wet_ch + 0.35 * cross)
    return out


def apply_delay(send, delay_sec, feedback=0.34, wet=0.5):
    """Stereo cross-feedback delay, computed in delay-sized blocks."""
    d = max(1, int(delay_sec * SR))
    buf = send.copy()
    for i in range(d, len(buf), d):
        seg = slice(i, min(i + d, len(buf)))
        prev = buf[i - d: i - d + (seg.stop - seg.start)]
        buf[seg, 0] += feedback * prev[:, 1]
        buf[seg, 1] += feedback * prev[:, 0]
    return (buf - send) * wet


def soft_limit(x, knee=0.82):
    ax = np.abs(x)
    over = ax > knee
    y = x.copy()
    y[over] = np.sign(x[over]) * (knee + (1 - knee) * np.tanh((ax[over] - knee) / (1 - knee)))
    return y



def shelf_eq(x, low_db=-2.5, high_db=5.0):
    """Gentle zero-phase shelves via FFT. On a looped buffer this is circular
    convolution, so loop continuity is preserved exactly."""
    n = len(x)
    freqs = np.fft.rfftfreq(n, 1 / SR)
    logf = np.log2(np.maximum(freqs, 1.0))
    low = low_db / (1.0 + np.exp((logf - np.log2(130)) / 0.55))
    high = high_db / (1.0 + np.exp(-(logf - np.log2(3800)) / 0.55))
    gain = 10 ** ((low + high) / 20.0)
    out = np.empty_like(x)
    for ch in range(x.shape[1]):
        out[:, ch] = np.fft.irfft(np.fft.rfft(x[:, ch]) * gain, n)
    return out


def finalize_music(mix: Mixer, loop_seconds: float, ir, wet: float,
                   delay_sec: float | None, peak_db: float = -1.0):
    """Add FX, wrap the tail onto the head (seamless loop), limit, normalise."""
    total = mix.dry + apply_reverb(mix.rev, ir, wet)
    if delay_sec:
        total = total + apply_delay(mix.dly, delay_sec)
    loop_n = int(loop_seconds * SR)
    tail = total[loop_n:]
    out = total[:loop_n].copy()
    out[: len(tail)] += tail  # releases/reverb from the end continue into the start
    out = shelf_eq(out, low_db=-2.5, high_db=5.0)  # tame sub, add air/presence
    out = soft_limit(out)
    peak = np.max(np.abs(out)) or 1.0
    out *= (10 ** (peak_db / 20)) / peak
    return out


def finalize_sfx(mix: Mixer, seconds: float, ir=None, wet: float = 0.0,
                 peak_db: float = -1.5):
    total = mix.dry.copy()
    if ir is not None and wet > 0:
        total += apply_reverb(mix.rev, ir, wet)
    out = total[: int(seconds * SR)].copy()
    # micro fades so the file itself never clicks
    fi, fo = int(0.002 * SR), int(0.03 * SR)
    out[:fi] *= np.linspace(0, 1, fi)[:, None]
    out[-fo:] *= np.linspace(1, 0, fo)[:, None]
    out = soft_limit(out)
    peak = np.max(np.abs(out)) or 1.0
    out *= (10 ** (peak_db / 20)) / peak
    return out


# --------------------------------------------------------------------------- #
# Harmony: hand-voiced chords (bass / pad / arpeggio pool), MIDI numbers
# --------------------------------------------------------------------------- #
CHORDS = {
    "Dm": dict(bass=38, pad=[50, 53, 57, 62], arp=[62, 65, 69, 74, 77, 81]),
    "Bb": dict(bass=46, pad=[58, 62, 65, 70], arp=[62, 65, 70, 74, 77, 82]),
    "F":  dict(bass=41, pad=[53, 57, 60, 65], arp=[65, 69, 72, 77, 81, 84]),
    "A":  dict(bass=45, pad=[57, 61, 64, 69], arp=[64, 69, 73, 76, 81, 85]),
    "Gm": dict(bass=43, pad=[55, 58, 62, 67], arp=[62, 67, 70, 74, 79, 82]),
    "Eb": dict(bass=39, pad=[51, 55, 58, 63], arp=[63, 67, 70, 75, 79, 82]),
    "Em": dict(bass=40, pad=[52, 55, 59, 64], arp=[64, 67, 71, 76, 79, 83]),
    "C":  dict(bass=36, pad=[48, 52, 55, 60], arp=[60, 64, 67, 72, 76, 79]),
    "G":  dict(bass=43, pad=[55, 59, 62, 67], arp=[62, 67, 71, 74, 79, 83]),
    "D":  dict(bass=38, pad=[50, 54, 57, 62], arp=[62, 66, 69, 74, 78, 81]),
    "Am": dict(bass=45, pad=[57, 60, 64, 69], arp=[64, 69, 72, 76, 81, 84]),
}

# D natural minor (+ C# leading tone) pitch classes, for harmony lines
D_MINOR_PCS = {2, 4, 5, 7, 9, 10, 0, 1}


def scale_third_below(midi: int, pcs=D_MINOR_PCS) -> int:
    steps, m = 0, midi
    while steps < 2:
        m -= 1
        if m % 12 in pcs:
            steps += 1
    return m


def add_pad_chord(mix, chord, start, dur, rng, gain=0.105, choir=0.0, bright=1.0):
    pans = [-0.45, -0.15, 0.15, 0.45]
    for i, note in enumerate(chord["pad"]):
        mix.add(string_pad(note, dur, rng, bright=bright), start,
                gain=gain, pan=pans[i % 4], rev=0.55)
        if choir > 0:
            mix.add(choir_pad(note + 12, dur, rng), start,
                    gain=gain * choir, pan=pans[i % 4] * 0.7, rev=0.8)


def add_harp_arp(mix, chord, start, bar_sec, rng, gain=0.20, pattern=(0, 1, 2, 3, 4, 3, 2, 1),
                 octave=0, rev=0.45, dly=0.0, bright=1.0):
    step = bar_sec / len(pattern)
    for i, idx in enumerate(pattern):
        note = chord["arp"][idx % len(chord["arp"])] + octave
        accent = 1.0 if i % 2 == 0 else 0.72
        pan = -0.35 + 0.7 * (idx / max(1, len(chord["arp"]) - 1))
        mix.add(pluck(note, dur=2.4, bright=bright), start + i * step,
                gain=gain * accent * rng.uniform(0.92, 1.05), pan=pan, rev=rev, dly=dly)


def add_bass(mix, chord, start, bar_sec, gain=0.30, style="whole"):
    if style == "whole":
        mix.add(cello_bass(chord["bass"], bar_sec + 0.6), start, gain=gain, pan=0, rev=0.18)
        mix.add(cello_bass(chord["bass"] + 12, bar_sec + 0.6), start,
                gain=gain * 0.45, pan=-0.1, rev=0.22)
    elif style == "half":
        for beat in (0, 2):
            mix.add(cello_bass(chord["bass"], bar_sec / 2 + 0.4),
                    start + beat * bar_sec / 4, gain=gain, pan=0, rev=0.15)
    elif style == "pulse":  # boss: driving quarter notes
        for beat in range(4):
            mix.add(cello_bass(chord["bass"], bar_sec / 4 + 0.12),
                    start + beat * bar_sec / 4, gain=gain * (1.0 if beat % 2 == 0 else 0.8),
                    pan=0, rev=0.08)


def add_melody(mix, notes, bar_sec, rng, gain=0.30, voice="violin", harmony=0.0,
               pan=0.0, rev=0.5, dly=0.0):
    """notes: (beat_in_block, midi, dur_beats)."""
    beat = bar_sec / 4
    for b, midi, d in notes:
        dur = d * beat + 0.25
        if voice == "violin":
            tone = string_lead(midi, dur)
        elif voice == "flute":
            tone = flute(midi, dur, rng)
        else:
            tone = horn(midi, dur)
        mix.add(tone, b * beat, gain=gain, pan=pan, rev=rev, dly=dly)
        if harmony > 0:
            low = scale_third_below(midi)
            mix.add(flute(low, dur, rng), b * beat, gain=gain * harmony,
                    pan=pan - 0.25, rev=rev + 0.1, dly=dly)


# --------------------------------------------------------------------------- #
# Music: title theme — D minor, 72 BPM, 24 bars = 80 s
# --------------------------------------------------------------------------- #
TITLE_MELODY = {
    1: [(0, 69, 2), (2, 65, 1), (3, 67, 1),          # Dm
        (4, 70, 2), (6, 69, 1), (7, 67, 1),          # Bb
        (8, 69, 2), (10, 65, 1), (11, 67, 1),        # F
        (12, 69, 3)],                                 # A
    2: [(0, 74, 2), (2, 72, 1), (3, 69, 1),
        (4, 70, 2), (6, 74, 1), (7, 72, 1),
        (8, 70, 2), (10, 69, 1), (11, 67, 1),        # Gm
        (12, 69, 2), (14, 73, 2)],
    3: [(0, 77, 2), (2, 76, 1), (3, 74, 1),
        (4, 74, 2), (6, 70, 1), (7, 72, 1),
        (8, 72, 2), (10, 69, 1), (11, 70, 1),
        (12, 73, 2), (14, 76, 2)],
    4: [(0, 74, 2), (2, 70, 2),                      # Gm (climax)
        (4, 74, 2), (6, 77, 2),                      # Bb
        (8, 76, 1), (9, 74, 1), (10, 72, 1), (11, 69, 1),  # Dm
        (12, 73, 3)],                                 # A
    5: [(0, 69, 2), (2, 65, 2),                      # outro fragment, flute
        (4, 67, 2),
        (8, 69, 2), (10, 67, 2),
        (12, 64, 2)],
}


def build_title():
    rng = np.random.default_rng(20261222)
    bpm, bars = 72, 24
    bar = 60.0 / bpm * 4
    loop = bar * bars
    mix = Mixer(loop + 4.0)
    progression = (["Dm", "Bb", "F", "A"] * 2 + ["Dm", "Bb", "Gm", "A"]
                   + ["Dm", "Bb", "F", "A"] + ["Gm", "Bb", "Dm", "A"]
                   + ["Dm", "Bb", "F", "A"])
    assert len(progression) == bars
    # intensity per 4-bar block: intro, theme, build, theme+, climax, outro
    intensity = [0.35, 0.62, 0.82, 0.95, 1.0, 0.4]

    for i, name in enumerate(progression):
        ch = CHORDS[name]
        start = i * bar
        block = i // 4
        inten = intensity[block]
        choir = 0.55 if block in (2, 3, 4) else (0.25 if block == 1 else 0.0)
        add_pad_chord(mix, ch, start, bar + 1.4, rng,
                      gain=0.115 + 0.04 * inten, choir=choir)
        add_bass(mix, ch, start, bar, gain=0.185 + 0.06 * inten,
                 style="half" if inten > 0.7 else "whole")
        add_harp_arp(mix, ch, start, bar, rng,
                     gain=0.215 + 0.06 * inten, dly=0.35 if block in (0, 5) else 0.15)
        # distant war drums
        beat = bar / 4
        mix.add(taiko(rng, big=True), start, gain=0.28 + 0.33 * inten, pan=-0.08, rev=0.75)
        if inten > 0.5:
            mix.add(taiko(rng, big=False), start + 2 * beat, gain=0.22 + 0.3 * inten,
                    pan=0.1, rev=0.7)
        if inten > 0.75:
            mix.add(taiko(rng, big=False), start + 3.5 * beat, gain=0.3, pan=0.16, rev=0.65)
            for s in range(8):
                mix.add(shaker(rng), start + s * beat / 2,
                        gain=0.075 if s % 2 else 0.045, pan=0.35 if s % 2 else -0.35, rev=0.4)
        if block == 4 and i % 4 == 0:
            mix.add(crash(rng), start, gain=0.16, pan=0.2, rev=0.8)

    for block, notes in TITLE_MELODY.items():
        offset = block * 4 * bar
        sub = Mixer(loop + 4.0)  # render melody at block offset via start shift
        voice = "flute" if block == 5 else "violin"
        gain = 0.22 if block == 5 else 0.34
        harmony = 0.45 if block in (2, 3, 4) else 0.0
        # add_melody writes from t=0; shift by rendering into sub then merging
        add_melody(sub, notes, bar, rng, gain=gain, voice=voice, harmony=harmony,
                   rev=0.55, dly=0.18)
        i0 = int(offset * SR)
        for attr in ("dry", "rev", "dly"):
            dst = getattr(mix, attr)
            src = getattr(sub, attr)
            n = min(len(dst) - i0, len(src))
            dst[i0:i0 + n] += src[:n]

    ir = make_reverb_ir(rng, seconds=3.6, tau=1.05, lp=6500)
    return finalize_music(mix, loop, ir, wet=0.42, delay_sec=bar / 4), loop


# --------------------------------------------------------------------------- #
# Music: open world — E minor, 64 BPM, 20 bars = 75 s
# --------------------------------------------------------------------------- #
WORLD_MELODY = {
    1: [(0, 71, 2), (2, 67, 1), (3, 69, 1),          # Em
        (4, 67, 2), (6, 64, 2),                      # C
        (8, 67, 2), (10, 71, 2),                     # G
        (12, 69, 3)],                                 # D
    2: [(0, 76, 2), (2, 74, 1), (3, 71, 1),
        (4, 72, 2), (6, 71, 1), (7, 67, 1),
        (8, 69, 2), (10, 71, 2),
        (12, 74, 2), (14, 69, 2)],
    3: [(0, 71, 2), (4, 67, 2), (12, 69, 2)],        # breakdown fragments
    4: [(0, 71, 2), (2, 67, 1), (3, 69, 1),
        (4, 72, 2), (6, 67, 2),
        (8, 71, 2), (10, 69, 1), (11, 67, 1),
        (12, 69, 2), (14, 66, 2)],                    # F# over D -> back to Em
}


def build_world():
    rng = np.random.default_rng(777001)
    bpm, bars = 64, 20
    bar = 60.0 / bpm * 4
    loop = bar * bars
    mix = Mixer(loop + 4.0)
    progression = ["Em", "C", "G", "D"] * 5
    intensity = [0.4, 0.65, 0.8, 0.45, 0.7]

    for i, name in enumerate(progression):
        ch = CHORDS[name]
        start = i * bar
        block = i // 4
        inten = intensity[block]
        add_pad_chord(mix, ch, start, bar + 1.6, rng, gain=0.098 + 0.025 * inten,
                      choir=0.18 if block in (2, 4) else 0.0, bright=0.9)
        add_bass(mix, ch, start, bar, gain=0.175, style="whole")
        # gentle fingerpicked pattern, lower octave, dotted-eighth echo
        add_harp_arp(mix, ch, start, bar, rng, gain=0.235,
                     pattern=(0, 2, 1, 3, 2, 4, 3, 2), octave=-12,
                     rev=0.5, dly=0.5, bright=0.9)
        if block in (1, 2, 4):  # soft frame drum + shaker, very low in the mix
            beat = bar / 4
            mix.add(frame_drum(rng), start, gain=0.20, pan=-0.05, rev=0.6)
            mix.add(frame_drum(rng), start + 2 * beat, gain=0.13, pan=0.08, rev=0.6)
            for s in range(8):
                mix.add(shaker(rng, dur=0.18), start + s * beat / 2,
                        gain=0.022 if s % 2 else 0.013,
                        pan=0.4 if s % 2 else -0.4, rev=0.5)
        if i % 4 == 0 and block != 0:  # sparse chime on the tonic of the block
            mix.add(bell(ch["arp"][3] + 12, dur=3.0), start + bar / 2,
                    gain=0.05, pan=0.3, rev=0.9)

    for block, notes in WORLD_MELODY.items():
        sub = Mixer(loop + 4.0)
        add_melody(sub, notes, bar, rng, gain=0.29, voice="flute",
                   rev=0.6, dly=0.4)
        i0 = int(block * 4 * bar * SR)
        for attr in ("dry", "rev", "dly"):
            dst, src = getattr(mix, attr), getattr(sub, attr)
            n = min(len(dst) - i0, len(src))
            dst[i0:i0 + n] += src[:n]

    ir = make_reverb_ir(rng, seconds=3.8, tau=1.15, lp=6000)
    return finalize_music(mix, loop, ir, wet=0.46, delay_sec=bar * 3 / 16), loop


# --------------------------------------------------------------------------- #
# Music: boss — D minor/phrygian, 140 BPM, 32 bars = 54.9 s
# --------------------------------------------------------------------------- #
BOSS_MOTIF = [  # (beat in 8-bar block, midi, dur beats), horn
    (0, 62, 0.5), (0.5, 62, 0.5), (1, 65, 1), (2, 63, 1), (3, 62, 1),      # Dm
    (4, 60, 1), (5, 62, 1), (7, 57, 1),                                    # Dm
    (8, 63, 2), (10, 67, 1), (11, 70, 1),                                  # Eb
    (12, 69, 1), (13, 67, 1), (14, 65, 1), (15, 63, 1),                    # Dm
    (16, 62, 2), (18, 65, 1), (19, 69, 1),                                 # Dm
    (20, 70, 2), (22, 69, 1), (23, 67, 1),                                 # Bb
    (24, 67, 1), (25, 70, 1), (26, 69, 1), (27, 67, 1),                    # Gm
    (28, 61, 1), (29, 64, 1), (30, 69, 2),                                 # A
]


def build_boss():
    rng = np.random.default_rng(140140)
    bpm, bars = 140, 32
    bar = 60.0 / bpm * 4
    beat = bar / 4
    loop = bar * bars
    mix = Mixer(loop + 3.0)
    progression = ["Dm", "Dm", "Eb", "Dm", "Dm", "Bb", "Gm", "A"] * 4
    ostinato = [0, 0, 12, 0, 0, 0, 7, 0, 0, 0, 12, 0, 10, 0, 7, 0]

    for i, name in enumerate(progression):
        ch = CHORDS[name]
        start = i * bar
        block = i // 8               # 0 full, 1 full+, 2 breakdown, 3 final
        breakdown = block == 2
        inten = [0.85, 1.0, 0.45, 1.0][block]

        add_pad_chord(mix, ch, start, bar + 0.5, rng, gain=0.068 + 0.035 * inten,
                      choir=0.7 if block in (1, 3) else 0.3, bright=1.05)
        add_bass(mix, ch, start, bar, gain=0.26, style="pulse" if not breakdown else "half")

        # driving string ostinato (16ths; 8ths in the breakdown)
        root = ch["bass"] + 24
        steps = range(0, 16, 2) if breakdown else range(16)
        for s in steps:
            note = root + ostinato[s]
            accent = 1.0 if s % 4 == 0 else (0.78 if s % 2 == 0 else 0.6)
            pan = -0.3 if s % 2 == 0 else 0.3
            mix.add(spiccato(note, dur=0.24), start + s * beat / 4,
                    gain=0.195 * accent * inten * rng.uniform(0.92, 1.06),
                    pan=pan, rev=0.22)
            if block in (1, 3) and s % 4 == 0:  # octave doubling at climax
                mix.add(spiccato(note + 12, dur=0.24), start + s * beat / 4,
                        gain=0.07 * accent, pan=-pan, rev=0.25)

        # percussion
        if breakdown:
            mix.add(taiko(rng, big=True), start, gain=0.55, pan=0, rev=0.55)
            mix.add(taiko(rng, big=False), start + 2.5 * beat, gain=0.35, pan=0.1, rev=0.5)
        else:
            for b, g in [(0, 0.52), (1.5, 0.34), (2, 0.46), (3.5, 0.38)]:
                mix.add(kick(rng), start + b * beat, gain=g, pan=0, rev=0.18)
            mix.add(taiko(rng, big=True), start, gain=0.42, pan=-0.06, rev=0.5)
            for b in (1, 3):
                mix.add(war_snare(rng), start + b * beat, gain=0.41, pan=0.05, rev=0.35)
            for s in range(16):
                mix.add(shaker(rng, dur=0.09), start + s * beat / 4,
                        gain=0.065 if s % 2 else 0.038,
                        pan=0.38 if s % 2 else -0.38, rev=0.3)
        if i % 8 == 0:
            mix.add(crash(rng), start, gain=0.15 if not breakdown else 0.08,
                    pan=0.22, rev=0.7)
        if i % 8 == 7 and not breakdown:  # tom fill into the next cycle
            for j, tm in enumerate([50, 48, 45, 43]):
                mix.add(tom(rng, tm), start + (2 + j * 0.5) * beat,
                        gain=0.4 + 0.06 * j, pan=-0.25 + 0.16 * j, rev=0.4)
        if block in (1, 3) and i % 2 == 0:  # choir stabs
            for note in ch["pad"]:
                mix.add(choir_pad(note + 12, 0.85, rng), start,
                        gain=0.075, pan=0, rev=0.85)

    for block in range(4):
        sub = Mixer(loop + 3.0)
        gain = 0.23 if block == 2 else 0.35
        notes = [(b, m - (12 if block == 2 else 0), d) for b, m, d in BOSS_MOTIF]
        add_melody(sub, notes, bar, rng, gain=gain, voice="horn", rev=0.45, dly=0.12)
        if block == 3:  # final cycle: horn doubled an octave up, quieter
            add_melody(sub, [(b, m + 12, d) for b, m, d in BOSS_MOTIF], bar, rng,
                       gain=0.13, voice="horn", pan=0.15, rev=0.5)
        i0 = int(block * 8 * bar * SR)
        for attr in ("dry", "rev", "dly"):
            dst, src = getattr(mix, attr), getattr(sub, attr)
            n = min(len(dst) - i0, len(src))
            dst[i0:i0 + n] += src[:n]

    ir = make_reverb_ir(rng, seconds=2.8, tau=0.72, lp=6800)
    return finalize_music(mix, loop, ir, wet=0.34, delay_sec=beat * 0.75), loop


# --------------------------------------------------------------------------- #
# SFX
# --------------------------------------------------------------------------- #
def _sfx(seconds, peak_db=-2.0, ir=None, wet=0.0):
    mix = Mixer(seconds + 1.5)
    return mix, lambda: finalize_sfx(mix, seconds, ir=ir, wet=wet, peak_db=peak_db)


def _env_shape(n, attack_frac=0.25, power=1.4):
    t = np.linspace(0, 1, n)
    env = np.where(t < attack_frac,
                   np.sin(0.5 * np.pi * t / attack_frac),
                   np.cos(0.5 * np.pi * (t - attack_frac) / (1 - attack_frac)))
    return env ** power


def _crackle(rng, dur, density=0.0022, lp=None, hp=None):
    n = int(dur * SR)
    x = (rng.random(n) < density) * rng.standard_normal(n)
    if lp:
        x = lowpass(x, lp)
    if hp:
        x = highpass(x, hp)
    peak = np.max(np.abs(x)) or 1.0
    return x / peak


def _clang(freqs, dur, decay=0.14):
    n = int(dur * SR)
    t = np.arange(n) / SR
    out = np.zeros(n)
    for i, f in enumerate(freqs):
        out += np.sin(2 * np.pi * f * t) * np.exp(-t / (decay / (1 + 0.4 * i))) / (1 + i)
    return out * envelope(n, 0.001, 0.02)


def sfx_swing(rng, ir):
    mix, done = _sfx(0.38, peak_db=-3.0)
    whoosh = sweep_noise(0.38, 2800, 480, rng, width_oct=1.15)
    whoosh *= _env_shape(len(whoosh), attack_frac=0.32)
    n = len(whoosh)
    pan = np.linspace(-0.75, 0.75, n)  # blade sweeps left -> right
    ang = (pan + 1) * np.pi / 4
    mix.dry[:n, 0] += whoosh * np.cos(ang)
    mix.dry[:n, 1] += whoosh * np.sin(ang)
    edge = highpass(rng.standard_normal(n), 7000) * _env_shape(n, 0.4) * 0.05
    mix.dry[:n, 0] += edge
    mix.dry[:n, 1] += edge
    return done()


def sfx_hit(rng, ir):
    mix, done = _sfx(0.45, peak_db=-1.5, ir=ir, wet=0.18)
    mix.add(drum_membrane(0.42, 158, 54, rng, noise_amt=0.4, noise_lp=1500),
            0, gain=0.95, rev=0.3)
    n = int(0.2 * SR)
    burst = bandpass(rng.standard_normal(n), 1100, 5200) * np.exp(-np.arange(n) / SR / 0.045)
    mix.add(burst, 0, gain=0.5, rev=0.25)
    mix.add(_clang([987, 1567, 2349], 0.3), 0, gain=0.22, pan=0.12, rev=0.4)
    return done()


def sfx_crit(rng, ir):
    mix, done = _sfx(0.85, peak_db=-1.0, ir=ir, wet=0.25)
    mix.add(drum_membrane(0.8, 176, 40, rng, noise_amt=0.45, noise_lp=1700),
            0, gain=1.0, rev=0.35)
    n = int(0.3 * SR)
    burst = bandpass(rng.standard_normal(n), 900, 7500) * np.exp(-np.arange(n) / SR / 0.06)
    mix.add(burst, 0, gain=0.6, rev=0.3)
    mix.add(_clang([1318, 2093, 3135, 4186], 0.7, decay=0.3), 0,
            gain=0.34, pan=-0.1, rev=0.55)
    mix.add(bell(88, dur=0.9), 0.02, gain=0.16, pan=0.25, rev=0.7)
    return done()


def sfx_skill_fire(rng, ir):
    mix, done = _sfx(1.0, peak_db=-2.0, ir=ir, wet=0.22)
    roar = sweep_noise(1.0, 4200, 320, rng, mode="low")
    roar *= _env_shape(len(roar), attack_frac=0.14, power=1.1)
    mix.add(roar, 0, gain=0.95, rev=0.35)
    mix.add(drum_membrane(0.7, 118, 44, rng, noise_amt=0.3, noise_lp=800),
            0, gain=0.55, rev=0.3)
    crackle = _crackle(rng, 0.95, density=0.003, lp=2800)
    crackle *= np.exp(-np.arange(len(crackle)) / SR / 0.4)
    mix.add(crackle, 0.03, gain=0.3, pan=0.15, rev=0.3)
    return done()


def sfx_skill_ice(rng, ir):
    mix, done = _sfx(1.0, peak_db=-2.5, ir=ir, wet=0.3)
    for i, note in enumerate([96, 93, 89, 84]):  # crystalline descent
        mix.add(bell(note, dur=0.9, bright=1.2), i * 0.07,
                gain=0.24 - 0.02 * i, pan=-0.3 + 0.2 * i, rev=0.7)
    shimmer = sweep_noise(0.85, 9800, 4600, rng, width_oct=0.8)
    shimmer *= _env_shape(len(shimmer), attack_frac=0.1)
    mix.add(shimmer, 0, gain=0.16, rev=0.5)
    crackle = _crackle(rng, 0.7, density=0.0016, hp=5200)
    crackle *= np.exp(-np.arange(len(crackle)) / SR / 0.3)
    mix.add(crackle, 0.02, gain=0.22, pan=-0.15, rev=0.45)
    mix.add(drum_membrane(0.5, 210, 88, rng, noise_amt=0.15, noise_lp=900),
            0, gain=0.28, rev=0.35)
    return done()


def sfx_skill_light(rng, ir):
    mix, done = _sfx(1.1, peak_db=-2.5, ir=ir, wet=0.35)
    for i, note in enumerate([84, 88, 91, 96]):  # radiant ascent C-E-G-C
        mix.add(bell(note, dur=1.0), i * 0.09, gain=0.22,
                pan=-0.25 + 0.17 * i, rev=0.8)
    swell = sweep_noise(0.9, 1800, 8600, rng, width_oct=0.9)
    swell *= _env_shape(len(swell), attack_frac=0.55)
    mix.add(swell, 0, gain=0.13, rev=0.6)
    for note in [72, 76, 79]:
        mix.add(choir_pad(note, 1.05, rng), 0.18, gain=0.10, rev=0.85)
    return done()


def sfx_ult(rng, ir):
    mix, done = _sfx(1.9, peak_db=-1.0, ir=ir, wet=0.32)
    riser = sweep_noise(0.88, 380, 4600, rng, width_oct=0.85)
    riser *= np.linspace(0.04, 1.0, len(riser)) ** 1.6
    mix.add(riser, 0, gain=0.5, rev=0.45)
    n = int(0.88 * SR)
    t = np.arange(n) / SR
    chirp_freq = 196 * 2 ** (t / 0.88 * 1.6)
    chirp = np.sin(2 * np.pi * np.cumsum(chirp_freq) / SR) * np.linspace(0.02, 0.16, n)
    mix.add(chirp, 0, gain=1.0, rev=0.4)
    hit_at = 0.88
    mix.add(taiko(rng, big=True), hit_at, gain=1.05, rev=0.5)
    mix.add(crash(rng, dur=1.0), hit_at, gain=0.3, pan=0.2, rev=0.75)
    mix.add(_clang([1174, 1760, 2637], 0.9, decay=0.35), hit_at,
            gain=0.26, pan=-0.12, rev=0.6)
    for note in [62, 65, 69, 74]:  # D-minor choir bloom
        mix.add(choir_pad(note, 1.0, rng), hit_at, gain=0.13, rev=0.9)
    mix.add(bell(86, dur=1.0), hit_at, gain=0.14, pan=0.25, rev=0.8)
    return done()


def sfx_loot(rng, ir):
    mix, done = _sfx(0.65, peak_db=-3.0, ir=ir, wet=0.25)
    mix.add(bell(88, dur=0.55), 0, gain=0.34, pan=-0.12, rev=0.55)
    mix.add(bell(95, dur=0.6), 0.09, gain=0.36, pan=0.12, rev=0.6)
    mix.add(pluck(91, dur=0.7, bright=1.25, tau=0.5), 0.18, gain=0.14, pan=0.2, rev=0.6)
    return done()


def sfx_levelup(rng, ir):
    mix, done = _sfx(1.5, peak_db=-2.0, ir=ir, wet=0.35)
    for i, note in enumerate([72, 76, 79, 84, 88]):
        mix.add(pluck(note, dur=1.2, bright=1.15), i * 0.11,
                gain=0.30, pan=-0.3 + 0.15 * i, rev=0.6, dly=0.0)
    for note in [72, 76, 79, 84]:
        mix.add(choir_pad(note, 1.05, rng), 0.42, gain=0.10, rev=0.9)
    mix.add(bell(96, dur=0.95), 0.55, gain=0.15, pan=0.2, rev=0.85)
    return done()


def sfx_click(rng, ir):
    mix, done = _sfx(0.09, peak_db=-9.0)
    n = int(0.07 * SR)
    t = np.arange(n) / SR
    tick = np.sin(2 * np.pi * 1720 * t) * np.exp(-t / 0.016)
    tick += highpass(rng.standard_normal(n), 4200) * np.exp(-t / 0.006) * 0.5
    mix.add(tick, 0, gain=0.9)
    return done()


def sfx_heal(rng, ir):
    mix, done = _sfx(1.1, peak_db=-3.5, ir=ir, wet=0.35)
    for i, note in enumerate([72, 76, 79, 84]):
        mix.add(pluck(note, dur=1.0, bright=0.8, tau=0.85), i * 0.13,
                gain=0.26, pan=-0.22 + 0.15 * i, rev=0.65)
    for note in [60, 64, 67]:
        mix.add(string_pad(note + 12, 1.05, rng, bright=0.85), 0.1,
                gain=0.07, rev=0.8)
    mix.add(bell(91, dur=0.8), 0.4, gain=0.08, pan=0.25, rev=0.9)
    return done()


def sfx_death(rng, ir):
    mix, done = _sfx(1.5, peak_db=-2.0, ir=ir, wet=0.3)
    dur = 1.35
    n = int(dur * SR)
    t = np.arange(n) / SR
    freq = 196 * np.exp(-t / 0.62) + 34  # sinking tone
    phase = 2 * np.pi * np.cumsum(freq) / SR
    tone = np.zeros(n)
    for k in range(1, 9):
        tone += np.sin(k * phase) / k ** 1.4
    tone *= envelope(n, 0.03, 0.45) * np.exp(-t / 0.85)
    mix.add(tone * 0.85, 0, gain=0.95, rev=0.5)
    mix.add(bell(50, dur=1.4), 0, gain=0.30, pan=-0.1, rev=0.7)
    breath = sweep_noise(1.1, 2400, 300, rng, mode="low")
    breath *= _env_shape(len(breath), attack_frac=0.18)
    mix.add(breath, 0.05, gain=0.22, rev=0.45)
    return done()


SFX_BUILDERS = {
    "sfx_swing": sfx_swing, "sfx_hit": sfx_hit, "sfx_crit": sfx_crit,
    "sfx_skill_fire": sfx_skill_fire, "sfx_skill_ice": sfx_skill_ice,
    "sfx_skill_light": sfx_skill_light, "sfx_ult": sfx_ult,
    "sfx_loot": sfx_loot, "sfx_levelup": sfx_levelup, "sfx_click": sfx_click,
    "sfx_heal": sfx_heal, "sfx_death": sfx_death,
}

MUSIC_BUILDERS = {
    "music_title": (build_title, "Lunex: Eternal Knight — Title Theme"),
    "music_world": (build_world, "Lunex: Eternal Knight — Open World"),
    "music_boss": (build_boss, "Lunex: Eternal Knight — Boss Battle"),
}


# --------------------------------------------------------------------------- #
# Encoding / main
# --------------------------------------------------------------------------- #
def encode_ogg(stereo: np.ndarray, out_path: str, quality: int, title: str,
               keep_wav_dir: str | None):
    pcm = np.clip(stereo, -1.0, 1.0)
    pcm16 = (pcm * 32767).astype(np.int16)
    with tempfile.TemporaryDirectory() as tmp:
        wav_path = os.path.join(tmp, "render.wav")
        wavfile.write(wav_path, SR, pcm16)
        if keep_wav_dir:
            os.makedirs(keep_wav_dir, exist_ok=True)
            wavfile.write(os.path.join(
                keep_wav_dir, os.path.splitext(os.path.basename(out_path))[0] + ".wav"),
                SR, pcm16)
        base = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", wav_path]
        meta = ["-metadata", f"title={title}",
                "-metadata", "artist=Lunex: Eternal Knight",
                "-metadata", "comment=Procedurally synthesized, no samples"]
        cmd = base + ["-c:a", "libvorbis", "-q:a", str(quality)] + meta + [out_path]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:  # fallback: native vorbis encoder
            cmd = base + ["-c:a", "vorbis", "-strict", "experimental",
                          "-q:a", str(quality)] + meta + [out_path]
            res = subprocess.run(cmd, capture_output=True, text=True)
            if res.returncode != 0:
                raise RuntimeError(f"ffmpeg failed for {out_path}:\n{res.stderr}")


def report(name, stereo, out_path):
    dur = len(stereo) / SR
    peak = np.max(np.abs(stereo))
    rms = np.sqrt(np.mean(stereo ** 2))
    size_kb = os.path.getsize(out_path) / 1024
    print(f"{name:18s} {dur:6.2f} s  peak {20*np.log10(peak):6.2f} dBFS  "
          f"RMS {20*np.log10(rms):6.2f} dBFS  {size_kb:8.1f} KiB  -> {out_path}")
    return dur


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", default=os.path.normpath(
        os.path.join(here, "..", "GodotProject", "audio")),
        help="output directory (default: ../GodotProject/audio)")
    ap.add_argument("--only", default=None,
                    help="comma-separated subset, e.g. music_title,sfx_hit")
    ap.add_argument("--keep-wav", default=None, help="also write WAV renders here")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    only = set(args.only.split(",")) if args.only else None

    for name, (builder, title) in MUSIC_BUILDERS.items():
        if only and name not in only:
            continue
        stereo, _loop = builder()
        out = os.path.join(args.out, name + ".ogg")
        encode_ogg(stereo, out, quality=5, title=title, keep_wav_dir=args.keep_wav)
        report(name, stereo, out)

    rng = np.random.default_rng(424242)
    sfx_ir = make_reverb_ir(rng, seconds=1.8, tau=0.5, lp=5200)
    for name, builder in SFX_BUILDERS.items():
        if only and name not in only:
            continue
        import zlib
        stereo = builder(np.random.default_rng(zlib.crc32(name.encode())), sfx_ir)
        out = os.path.join(args.out, name + ".ogg")
        encode_ogg(stereo, out, quality=4, title=f"Lunex SFX — {name}",
                   keep_wav_dir=args.keep_wav)
        report(name, stereo, out)


if __name__ == "__main__":
    main()
