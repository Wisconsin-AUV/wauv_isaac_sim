#!/usr/bin/env python3
"""Write a ZED .conf for the camera underwater, fitted to krill's camera profile.

krill corrects a ZED frame with the factory lens plus Snell refraction at a flat port square
to the lens axis (api/internal/camera, Settings{Snell: {N: 1.333}}). The ZED SDK can't model a
port, but a pinhole with distortion fitted to the same rays comes close, and that's what this
writes: the factory .conf with each eye's focal length and distortion refitted so the SDK
maps water rays to raw pixels the way krill does. The principal point and the stereo
extrinsics stay the factory ones (krill's port doesn't move either).

    .venv/bin/python tools/zed_sdk/water_conf.py SN59343135_factory.conf -o SN59343135_water.conf
    .venv/bin/python tools/zed_sdk/water_conf.py SN59343135_factory.conf --check OTHER_water.conf

Both [<EYE>_CAM_<RES>] (k1 k2 p1 p2 k3) and, when the factory file has them, [<EYE>_DISTO]
(the rational k1..k6 p1 p2 model) are fitted, so whichever the SDK reads is right. They share
the CAM focal length, which comes from the rational fit: about 0.04 px from krill against
about 0.7 px for the 5-term model. --no-disto drops DISTO and fits the 5 terms alone. It
prints how far each model lands from krill's in raw pixels, and the depth error that leaves
after triangulating synthetic points in water through the pair.
"""
import argparse
import configparser
import io

import numpy as np

N_WATER = 1.333
RES = {"FHD": (1920, 1080), "FHD1200": (1920, 1200), "SVGA": (960, 600), "HD": (1280, 720), "2K": (2208, 1242)}


def read(path):
    cp = configparser.ConfigParser()
    cp.optionxform = str
    cp.read(path)
    return cp


def project(K, D, x, y):
    "OpenCV pinhole projection of normalized rays; D is 5 (k1 k2 p1 p2 k3) or 8 (+ k4 k5 k6)."
    fx, fy, cx, cy = K
    k1, k2, p1, p2, k3, k4, k5, k6 = list(D) + [0.0] * (8 - len(D))
    r2 = x * x + y * y
    rad = (1 + r2 * (k1 + r2 * (k2 + r2 * k3))) / (1 + r2 * (k4 + r2 * (k5 + r2 * k6)))
    xd = x * rad + 2 * p1 * x * y + p2 * (r2 + 2 * x * x)
    yd = y * rad + p1 * (r2 + 2 * y * y) + 2 * p2 * x * y
    return fx * xd + cx, fy * yd + cy


def water_to_air(x, y, n=N_WATER):
    "A ray in water (normalized) to the ray in air behind a flat port square to the axis."
    rw = np.hypot(x, y)
    s = n * np.sin(np.arctan(rw))
    ok = s < 1
    k = np.where(rw > 0, np.tan(np.arcsin(np.clip(s, 0, 0.999999))) / np.maximum(rw, 1e-12), 1.0)
    return x * k, y * k, ok


def krill_project(K, D, x, y, n):
    ax, ay, ok = water_to_air(x, y, n)
    u, v = project(K, D, ax, ay)
    return u, v, ok


def unproject(K, D, u, v, iters=30):
    "Invert project() per pixel by Newton's method, starting from the undistorted guess."
    fx, fy, cx, cy = K
    x, y = (u - cx) / fx, (v - cy) / fy
    h = 1e-7
    for _ in range(iters):
        pu, pv = project(K, D, x, y)
        ru, rv = pu - u, pv - v
        ux, vx = project(K, D, x + h, y)
        uy, vy = project(K, D, x, y + h)
        a, b, c, d = (ux - pu) / h, (uy - pu) / h, (vx - pv) / h, (vy - pv) / h
        det = a * d - b * c
        x = x - (d * ru - b * rv) / det
        y = y - (a * rv - c * ru) / det
        if max(np.abs(ru).max(), np.abs(rv).max()) < 1e-6:
            break
    return x, y


def lens(cp, eye, res):
    s = cp[f"{eye}_CAM_{res}"]
    K = tuple(float(s[k]) for k in ("fx", "fy", "cx", "cy"))
    D = [float(s[k]) for k in ("k1", "k2", "p1", "p2", "k3")]
    return K, D


def disto(cp, eye):
    if f"{eye}_DISTO" not in cp:
        return None
    s = cp[f"{eye}_DISTO"]
    return [float(s[k]) for k in ("k1", "k2", "p1", "p2", "k3", "k4", "k5", "k6")]


def samples(K, D, w, h, n, step=8.0):
    """Water rays whose raw pixel, through krill's model, lands in a w x h frame, on a grid fine
    enough to cover it about every `step` raw pixels."""
    span = 3.0
    m = int(2 * span * K[0] / step)
    x, y = np.meshgrid(np.linspace(-span, span, m), np.linspace(-span, span, m))
    x, y = x.ravel(), y.ravel()
    u, v, ok = krill_project(K, D, x, y, n)
    keep = ok & (u >= 0) & (u <= w - 1) & (v >= 0) & (v <= h - 1)
    return x[keep], y[keep], u[keep], v[keep]


def levenberg_marquardt(resid, p0, iters=200):
    p = np.asarray(p0, float)
    r = resid(p)
    lam = 1e-3
    for _ in range(iters):
        J = np.empty((r.size, p.size))
        for i in range(p.size):
            h = 1e-7 * max(1.0, abs(p[i]))
            q = p.copy()
            q[i] += h
            J[:, i] = (resid(q) - r) / h
        A, g = J.T @ J, J.T @ r
        while True:
            step = np.linalg.solve(A + lam * np.diag(np.diag(A)), -g)
            r_new = resid(p + step)
            if r_new @ r_new < r @ r:
                p, r, lam = p + step, r_new, lam * 0.3
                break
            lam *= 10
            if lam > 1e12:
                return p
        if np.abs(step).max() < 1e-12 * (1 + np.abs(p).max()):
            break
    return p


def fit_eye(K, D, w, h, n, rational):
    """-> (K', D5', D8' or None) fitted to krill's water model over a w x h raw frame, cx, cy
    kept. The ZED .conf's DISTO model shares the CAM section's focal length, so with
    `rational` the focal length comes from the rational fit, which fits far better, and the
    5-term model is fitted on that focal length. The rational model's terms are lightly held
    toward 0, or they run off to huge values whose ratio is all that matters."""
    x, y, u, v = samples(K, D, w, h, n)
    cx, cy = K[2], K[3]
    hold = np.sqrt(x.size) / 100

    # Past the frame the SDK may still push rays through the model (rectification maps), so
    # keep the radial curve rising, with its denominator above 0, out to where the real one
    # ends: a ray this far off axis in water leaves the port at 90 degrees in air.
    t = np.linspace(0, 0.97 / np.sqrt(n * n - 1), 200)

    def r_rational(p):
        pu, pv = project((p[0], p[1], cx, cy), p[2:], x, y)
        k1, k2, _, _, k3, k4, k5, k6 = p[2:]
        t2 = t * t
        den = 1 + t2 * (k4 + t2 * (k5 + t2 * k6))
        rd = t * (1 + t2 * (k1 + t2 * (k2 + t2 * k3))) / den
        guard = np.r_[np.maximum(0, 0.05 - den), np.maximum(0, -np.diff(rd) / np.diff(t))] * 1e3
        return np.concatenate([pu - u, pv - v, hold * np.r_[p[2:4], p[6:]], guard])

    def r_five(f):
        def r(p):
            pu, pv = project((f[0], f[1], cx, cy), p, x, y)
            return np.concatenate([pu - u, pv - v])
        return r

    if rational:
        p = levenberg_marquardt(r_rational, [K[0] * n, K[1] * n, 0.5, -0.5, 0, 0, 0.5, 0, 0, 0], 400)
        f, d8 = (p[0], p[1]), list(p[2:])
        d5 = levenberg_marquardt(r_five(f), [0.5, -0.5, 0.0, 0.0, 0.5])
        return (f[0], f[1], cx, cy), list(d5), d8

    def r_five_free(p):
        return r_five(p[:2])(p[2:])

    p = levenberg_marquardt(r_five_free, [K[0] * n, K[1] * n, 0.5, -0.5, 0.0, 0.0, 0.5])
    return (p[0], p[1], cx, cy), list(p[2:]), None


def pixel_error(K, D, kK, kD, w, h, n):
    x, y, u, v = samples(kK, kD, w, h, n, step=4.0)
    pu, pv = project(K, D, x, y)
    e = np.hypot(pu - u, pv - v)
    return np.median(e), np.percentile(e, 95), e.max()


def rodrigues(r):
    r = np.asarray(r, float)
    t = np.linalg.norm(r)
    if t < 1e-15:
        return np.eye(3)
    k = r / t
    Kx = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    return np.eye(3) + np.sin(t) * Kx + (1 - np.cos(t)) * Kx @ Kx


def depth_error(cp_true, model, res, n):
    """Triangulate points in water seen through krill's model with `model` (eye -> (K, D)) and
    return {depth band: (median, p95) of |z error| / z}. Same R, T both ways, so the
    extrinsics' convention doesn't matter."""
    st = cp_true["STEREO"]
    R = rodrigues([float(st[f"RX_{res}"]), float(st[f"CV_{res}"]), float(st[f"RZ_{res}"])])
    T = np.array([-float(st["Baseline"]), float(st["TY"]), float(st["TZ"])]) / 1000.0
    w, h = RES[res]
    (KL, DL), (KR, DR) = lens(cp_true, "LEFT", res), lens(cp_true, "RIGHT", res)
    rng = np.random.default_rng(0)
    out = {}
    for lo, hi in [(0.5, 1), (1, 2), (2, 4), (4, 8)]:
        m = 40000
        z = rng.uniform(lo, hi, m)
        xn, yn = rng.uniform(-1, 1, m) * 0.7, rng.uniform(-1, 1, m) * 0.45
        P = np.stack([xn * z, yn * z, z], 1)
        Q = P @ R.T + T
        ul, vl, okl = krill_project(KL, DL, P[:, 0] / P[:, 2], P[:, 1] / P[:, 2], n)
        ur, vr, okr = krill_project(KR, DR, Q[:, 0] / Q[:, 2], Q[:, 1] / Q[:, 2], n)
        inside = okl & okr & (ul >= 0) & (ul < w) & (vl >= 0) & (vl < h) & (ur >= 0) & (ur < w) & (vr >= 0) & (vr < h)
        (mKL, mDL), (mKR, mDR) = model["LEFT"], model["RIGHT"]
        xl, yl = unproject(mKL, mDL, ul[inside], vl[inside])
        xr, yr = unproject(mKR, mDR, ur[inside], vr[inside])
        # midpoint triangulation: left ray a*dl, right ray from C = -R^T T along R^T dr
        dl = np.stack([xl, yl, np.ones_like(xl)], 1)
        dr = np.stack([xr, yr, np.ones_like(xr)], 1) @ R
        C = -R.T @ T
        a11, a12, a22 = (dl * dl).sum(1), -(dl * dr).sum(1), (dr * dr).sum(1)
        b1, b2 = dl @ C, -(dr @ C)
        det = a11 * a22 - a12 * a12
        a = (b1 * a22 - a12 * b2) / det
        b = (a11 * b2 - a12 * b1) / det
        zt = 0.5 * (a * dl[:, 2] + (C[2] + b * dr[:, 2]))
        err = np.abs(zt - z[inside]) / z[inside]
        out[f"{lo:g}-{hi:g} m"] = (np.median(err), np.percentile(err, 95))
    return out


def report(name, cp_true, model_of, res, n):
    w, h = RES[res]
    print(f"{name} at {res} {w}x{h}:")
    for eye in ("LEFT", "RIGHT"):
        kK, kD = lens(cp_true, eye, res)
        K, D = model_of(eye)
        med, p95, mx = pixel_error(K, D, kK, kD, w, h, n)
        print(f"  {eye.lower():5s} vs krill: median {med:.3f} px  p95 {p95:.3f}  max {mx:.2f}")
    errs = depth_error(cp_true, {e: model_of(e) for e in ("LEFT", "RIGHT")}, res, n)
    print("  depth error " + "  ".join(f"{k} {m * 100:.2f}% (p95 {p * 100:.2f}%)" for k, (m, p) in errs.items()))


def main():
    np.seterr(over="ignore", invalid="ignore")  # LM trial steps can blow up; they're rejected
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("factory", help="the factory SN<serial>.conf (air)")
    ap.add_argument("-o", "--out", help="write the fitted water .conf here")
    ap.add_argument("--n", type=float, default=N_WATER, help="water's refractive index (krill: 1.333)")
    ap.add_argument("--no-disto", action="store_true",
                    help="leave out the DISTO sections and fit the 5-term model with its own focal length")
    ap.add_argument("--check", action="append", default=[], help="score another water .conf against krill's model")
    args = ap.parse_args()

    fac = read(args.factory)
    sections = [s.split("_CAM_")[1] for s in fac.sections() if s.startswith("LEFT_CAM_")]
    # One fit in normalized coordinates over the tallest frame; every resolution is that
    # sensor binned or cropped, which the factory K of each section already encodes.
    base = "FHD1200" if "FHD1200" in sections else sections[0]
    rational = not args.no_disto and disto(fac, "LEFT") is not None
    fits = {eye: fit_eye(*lens(fac, eye, base), *RES[base], args.n, rational) for eye in ("LEFT", "RIGHT")}

    out = configparser.ConfigParser()
    out.optionxform = str
    for sec in fac.sections():
        out[sec] = dict(fac[sec])
    for res in sections:
        for eye in ("LEFT", "RIGHT"):
            K, D, _ = fits[eye]
            (fx0, fy0, _, _), _ = lens(fac, eye, base)
            (fxr, fyr, _, _), _ = lens(fac, eye, res)
            s = out[f"{eye}_CAM_{res}"]
            s["fx"], s["fy"] = f"{K[0] * fxr / fx0:.6g}", f"{K[1] * fyr / fy0:.6g}"
            for k, v in zip(("k1", "k2", "p1", "p2", "k3"), D):
                s[k] = f"{v:.6g}"
        for eye in ("LEFT", "RIGHT"):
            if not rational:
                out.remove_section(f"{eye}_DISTO")
            elif f"{eye}_DISTO" in out:
                for k, v in zip(("k1", "k2", "p1", "p2", "k3", "k4", "k5", "k6"), fits[eye][2]):
                    out[f"{eye}_DISTO"][k] = f"{v:.6g}"

    def model(cp, res, rational):
        def of(eye):
            K, D = lens(cp, eye, res)
            r = disto(cp, eye) if rational else None
            return K, (r if r else D)
        return of

    for res in [r for r in ("FHD", "FHD1200", "SVGA") if r in sections]:
        report("fitted, CAM sections", fac, model(out, res, False), res, args.n)
        if disto(out, "LEFT"):
            report("fitted, DISTO sections", fac, model(out, res, True), res, args.n)
        for path in args.check:
            other = read(path)
            report(f"{path}, CAM sections", fac, model(other, res, False), res, args.n)
            if disto(other, "LEFT"):
                report(f"{path}, DISTO sections", fac, model(other, res, True), res, args.n)
        print("air factory conf, for scale:")
        report("  factory (air)", fac, model(fac, res, False), res, args.n)
        break  # only the first: the recordings are FHD, and the other sizes share the fit

    if args.out:
        buf = io.StringIO()
        out.write(buf, space_around_delimiters=False)
        with open(args.out, "w") as fh:
            fh.write(buf.getvalue())
        print("wrote", args.out)


if __name__ == "__main__":
    main()
