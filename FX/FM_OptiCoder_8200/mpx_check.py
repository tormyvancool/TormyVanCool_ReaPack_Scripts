#!/usr/bin/env python3
"""
mpx_check.py - measure and decode an MPX recording made with the Orban 8200 / MPX / RDS project.

Usage:   python mpx_check.py <filename>.wav [--channel 3] [--skip 1.0]
         or also: py mpx_check <filename>.wav [--channel 3] [--skip 1.0]
Needs:   pip install numpy scipy        (soundfile is used if installed, for 24-bit files)

Render the MASTER at 176.4 or 192 kHz (File > Render, sample rate 192000, 4 channels or a
mono file of the MPX channel) - the audio interface does not matter for this.
Reports: levels (1.0 = 100 % modulation = 75 kHz), pilot, stereo sub-carrier, RDS level,
57 kHz phase vs the pilot's 3rd harmonic, out-of-band energy, and decodes the RDS groups
(PI, PS, TP, TA, PTY, AF list, radio text, clock time).
"""
import sys, argparse, datetime
import numpy as np
import scipy.signal as ss


def load(path, channel):
    try:
        import soundfile as sf
        x, fs = sf.read(path, always_2d=True, dtype='float64')
    except ImportError:
        from scipy.io import wavfile
        fs, x = wavfile.read(path)
        if x.ndim == 1:
            x = x[:, None]
        if x.dtype.kind == 'i':
            x = x.astype(np.float64) / np.iinfo(x.dtype).max
        elif x.dtype.kind == 'u':
            x = (x.astype(np.float64) - 128) / 128
        else:
            x = x.astype(np.float64)
    ch = min(channel, x.shape[1]) - 1
    return x[:, ch], fs, x.shape[1], ch + 1


def crc_syn(w26):
    reg = 0
    for i in range(25, -1, -1):
        fb = ((reg >> 9) & 1) ^ ((w26 >> i) & 1)
        reg = (reg << 1) & 0x3FF
        if fb:
            reg ^= 0x1B9
    return reg


SYN = {'A': 383, 'B': 14, 'C': 303, 'D': 663, "C'": 748}


def pulse(t):
    def h(u):
        u = np.asarray(u, float)
        den = 1 - (8 * u) ** 2
        ok = np.abs(den) > 1e-6
        return np.where(ok, np.cos(4 * np.pi * u) / np.where(ok, den, 1), np.pi / 4)
    return h(t + 0.25) - h(t - 0.25)


def band_db(f, P, lo, hi):
    m = (f >= lo) & (f < hi)
    return 10 * np.log10(P[m].sum() * (f[1] - f[0]) + 1e-30)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('wav')
    ap.add_argument('--channel', type=int, default=3, help='1-based channel holding the MPX (default 3)')
    ap.add_argument('--skip', type=float, default=1.0, help='seconds to ignore at start/end')
    a = ap.parse_args()
    x, fs, nch, ch = load(a.wav, a.channel)
    print(f"File: {a.wav}\n  {nch} channel(s), analysing channel {ch}, {fs} Hz, {len(x)/fs:.1f} s")
    if fs < 170000:
        print("ERROR: the MPX needs a sample rate of 176.4 kHz or higher (192 kHz recommended). "
              "Render at 192000 Hz.")
        return 1
    n = len(x)
    sk = int(a.skip * fs)
    if n < 6 * fs:
        print("WARNING: files shorter than ~6 s may not contain a full set of RDS groups.")

    # ---------------------------------------------------------------- levels
    print("\n== Levels (1.0 = 100 % modulation = 75 kHz deviation)")
    pk = np.abs(x[sk:n - sk]).max()
    print(f"  composite peak: {pk:.3f}  ({pk*75:.1f} kHz)" + ("   <-- OVER 100 %" if pk > 1.0 else ""))
    f, P = ss.welch(x[sk:n - sk], fs, nperseg=2 ** 16)
    sosp = ss.butter(4, [18500, 19500], btype='band', fs=fs, output='sos')
    p = ss.sosfiltfilt(sosp, x)
    an = ss.hilbert(p)
    pil = np.abs(an[sk:n - sk])
    th = np.unwrap(np.angle(an)) + np.pi / 2           # pilot = A sin(th)
    freq = np.diff(th[sk:n - sk]).mean() * fs / (2 * np.pi)
    print(f"  pilot: {pil.mean()*100:.2f} % of full scale ({pil.mean()*75:.2f} kHz), frequency {freq:.2f} Hz "
          f"(limit 19000 +-2 Hz)")
    if pil.mean() < 0.02:
        print("  No pilot found - check the channel number.")
        return 1
    print(f"  power in bands (dB, relative units):  audio 0-15k {band_db(f,P,20,15000):6.1f} | pilot {band_db(f,P,18500,19500):6.1f}"
          f" | L-R 23-53k {band_db(f,P,23000,53000):6.1f} | RDS 54.6-59.4k {band_db(f,P,54600,59400):6.1f}"
          f" | above 60k {band_db(f,P,60000,fs/2-1):6.1f}")
    sosr = ss.butter(6, [54000, 60000], btype='band', fs=fs, output='sos')
    r = ss.sosfiltfilt(sosr, x)
    print(f"  RDS peak in 54-60 kHz: {np.abs(r[sk:n-sk]).max()*75:.2f} kHz deviation (nominal 2 kHz; receivers work from 1 to 7.5 kHz)")

    # ---------------------------------------------------------------- RDS demod
    c, s = np.cos(3 * th), np.sin(3 * th)
    lp = ss.butter(6, 2800, fs=fs, output='sos')
    I = ss.sosfiltfilt(lp, r * c) * 2
    Q = ss.sosfiltfilt(lp, r * s) * 2
    z = (I - 1j * Q)[sk:n - sk]
    if np.sqrt(np.mean(np.abs(z) ** 2)) < 0.002:
        print("\n== RDS: no RDS signal found.")
        return 0
    psi = 0.5 * np.angle(np.mean(z ** 2))
    deg = np.degrees(psi)
    w = np.abs(z) > 0.5 * np.sqrt(np.mean(np.abs(z) ** 2))
    jit = np.degrees(np.sqrt(np.mean((0.5 * np.angle(z[w] ** 2 * np.exp(-2j * psi))) ** 2)))
    # carrier = cos(3*th + psi): psi 0 => quadrature, psi -90 => in phase with sin(3*th)
    d90 = (deg + 90 + 90) % 180 - 90
    q_err = (deg + 90) % 180 - 90
    print("\n== 57 kHz subcarrier vs 3 x pilot")
    print(f"  carrier = cos(3*pilot {deg:+.1f} deg).  Deviation from QUADRATURE: {((deg+90)%180-90):+.2f} deg, "
          f"from IN-PHASE: {((deg+180)%180-90):+.2f} deg   (EN 50067: one of them within +-10 deg)")
    print(f"  (measurement scatter {jit:.1f} deg rms, includes data-transition noise)")

    d = np.real((I - 1j * Q) * np.exp(-1j * psi))
    dec = 16
    bb = d[::dec]
    fb = fs / dec
    T = fb / 1187.5
    nb = len(bb)
    best = None
    for off in np.linspace(0, T, 40, endpoint=False):
        centres = np.arange(off + 4 * T, nb - 4 * T - 1, T)[:1500]
        sv = []
        for cc in centres:
            ci = int(round(cc))
            fr = (np.arange(ci - int(3 * T), ci + int(3 * T) + 1) - cc) / T
            sv.append(np.dot(bb[ci - int(3 * T):ci + int(3 * T) + 1], pulse(fr)))
        sc = np.sum(np.square(sv))
        if best is None or sc > best[0]:
            best = (sc, off)
    off = best[1]
    centres = np.arange(off + 4 * T, nb - 4 * T - 1, T)
    sv = np.empty(len(centres))
    for k, cc in enumerate(centres):
        ci = int(round(cc))
        fr = (np.arange(ci - int(3 * T), ci + int(3 * T) + 1) - cc) / T
        sv[k] = np.dot(bb[ci - int(3 * T):ci + int(3 * T) + 1], pulse(fr))
    ob = (sv > 0).astype(int)
    bits = ob[1:] ^ ob[:-1]

    bestsync = (0, 0)
    for o in range(26):
        nblk = (len(bits) - o) // 26
        wv = bits[o:o + nblk * 26].reshape(nblk, 26)
        val = (wv * (1 << np.arange(25, -1, -1))).sum(1)
        ok = sum(1 for v in val[:300] if crc_syn(int(v)) in SYN.values())
        if ok > bestsync[0]:
            bestsync = (ok, o)
    o = bestsync[1]
    nblk = (len(bits) - o) // 26
    wv = bits[o:o + nblk * 26].reshape(nblk, 26)
    val = [int(sum(int(b) << (25 - i) for i, b in enumerate(row))) for row in wv]
    names = {v: k for k, v in SYN.items()}
    blocks = [(names.get(crc_syn(v)), v >> 10) for v in val]
    good = sum(1 for b in blocks if b[0])
    print("\n== RDS decoding")
    print(f"  blocks with valid CRC: {good} of {len(blocks)}  ({100*good/max(1,len(blocks)):.1f} %)")
    if good < 20:
        print("  Too few valid blocks to decode.")
        return 0

    groups = []
    i = 0
    while i + 3 < len(blocks):
        if blocks[i][0] == 'A' and blocks[i + 1][0] == 'B' and blocks[i + 2][0] in ('C', "C'") and blocks[i + 3][0] == 'D':
            groups.append((blocks[i][1], blocks[i + 1][1], blocks[i + 2][1], blocks[i + 3][1], blocks[i + 2][0]))
            i += 4
        else:
            i += 1
    from collections import Counter
    gt = Counter(((g[1] >> 12) & 15, 'B' if (g[1] >> 11) & 1 else 'A') for g in groups)
    print(f"  groups: {len(groups)}\n  types: " + ", ".join(f"{k[0]}{k[1]}: {v}" for k, v in sorted(gt.items())))
    pis = Counter(g[0] for g in groups)
    print("  PI : " + ", ".join(f"0x{k:04X} ({v}x)" for k, v in pis.most_common(3)))
    tp = Counter((g[1] >> 10) & 1 for g in groups)
    pty = Counter((g[1] >> 5) & 31 for g in groups)
    print(f"  TP : {dict(tp)}\n  PTY: {dict(pty)}")
    ps = [Counter() for _ in range(8)]
    ta, ms, di = Counter(), Counter(), {}
    afp = []
    for b1, b2, b3, b4, c3 in groups:
        if (b2 >> 12) == 0:
            seg = b2 & 3
            ta[(b2 >> 4) & 1] += 1
            ms[(b2 >> 3) & 1] += 1
            di[seg] = (b2 >> 2) & 1
            ps[2 * seg][chr(b4 >> 8)] += 1
            ps[2 * seg + 1][chr(b4 & 255)] += 1
            if not (b2 >> 11) & 1:
                afp.append((b3 >> 8, b3 & 255))
    print("  PS : '" + "".join((c.most_common(1)[0][0] if c else '?') for c in ps) + "'")
    print(f"  TA : {dict(ta)}\n  M/S: {dict(ms)} (1 = music)\n  DI stereo flag: {di.get(3)}")
    freqs = []
    for j, (a1, b1_) in enumerate(afp):
        if 225 <= a1 <= 249:
            nn = a1 - 224
            flat = [b1_]
            for pr in afp[j + 1:]:
                flat += list(pr)
            freqs = [round(87.5 + 0.1 * cc, 1) for cc in flat[:nn] if 1 <= cc <= 204]
            break
    print(f"  AF : {freqs if freqs else 'none sent'} MHz")
    msgs, cur = [], None
    for b1, b2, b3, b4, c3 in groups:
        if (b2 >> 12) == 2 and not (b2 >> 11) & 1:
            ab, seg = (b2 >> 4) & 1, b2 & 15
            if cur is None or cur['ab'] != ab:
                cur = {'ab': ab, 'chars': {}}
                msgs.append(cur)
            for k, chv in enumerate((b3 >> 8, b3 & 255, b4 >> 8, b4 & 255)):
                cur['chars'].setdefault(4 * seg + k, Counter())[chv] += 1
    if msgs:
        m = msgs[-1]
        text = ''
        for p_ in range(64):
            cc = m['chars'].get(p_)
            if not cc:
                text += '?'
                continue
            chv = cc.most_common(1)[0][0]
            if chv == 13:
                break
            text += chr(chv)
        print(f"  RT : '{text}'  (A/B flag {m['ab']}, {len(msgs)} message(s) seen)")
    else:
        print("  RT : none sent")
    cts = [g for g in groups if (g[1] >> 12) == 4]
    for g in cts[:3]:
        mjd = ((g[1] & 3) << 15) | (g[2] >> 1)
        hh = ((g[2] & 1) << 4) | (g[3] >> 12)
        mm = (g[3] >> 6) & 63
        mag = g[3] & 31
        lto = -mag if (g[3] >> 5) & 1 else mag
        day = datetime.date(1858, 11, 17) + datetime.timedelta(days=mjd)
        print(f"  CT : {day} {hh:02d}:{mm:02d} UTC, local offset {lto/2:+.1f} h")
    if not cts:
        print("  CT : none in this recording (one group per minute - record at least 70 s)")
    return 0


if __name__ == '__main__':
    sys.exit(main())
