#!/usr/bin/env python3
"""sub.usd (team CAD) -> godot/assets/sub/sub.glb for the Godot renderer. Rerunnable.

    .venv/bin/python assets/convert_sub.py                 # write the glb
    .venv/bin/python assets/convert_sub.py --estimate-com  # also print the CoM estimate

What it does:
- reads every visible mesh in sub.usd (instance proxies included) with its world
  transform and colour (OmniPBR diffuse_color_constant, UsdPreviewSurface diffuseColor,
  or displayColor; GeomSubsets give per-face colours);
- drops fasteners and tiny parts (screws, nuts, inserts, standoffs, SMD parts) and
  hidden duplicates; keeps what shows through the clear acrylic tube;
- welds and decimates each part (fast-simplification), harder for big CAD
  tessellations and for the parts inside the tube;
- moves it into the body frame (origin at COM_IN_CAD from build_sub.py, FLU) and then
  into Godot axes (forward -Z, left -X, up +Y), so the glb's origin is the CoM;
- merges parts by colour (one mesh per colour) and writes the acrylic tube and front
  end cap as material "acrylic" (alpha blend) for sub.gd to replace.

CAD frame (found from the ZED X Mini and the enclosure): Z up, metres, forward = -Y
(the ZED's front plate faces -Y through the flat acrylic end cap), left = +X.
"""
import argparse
import ast
import os
import re
import sys

import fast_simplification
import numpy as np
import trimesh
from pxr import Usd, UsdGeom, UsdShade

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
CAD = os.path.join(HERE, "sub.usd")
OUT = os.path.join(REPO, "godot", "assets", "sub", "sub.glb")

TRI_BUDGET = 150_000          # aim for the whole glb
MIN_DIAG = 0.008              # m; parts whose bbox diagonal is smaller are dropped
SMOOTH_ANGLE = 35.0           # deg; auto-smooth normals below this crease angle
COLOR_STEP = 0.08             # colours this close are merged into one material
WELD_GRID = 0.0005            # m; vertex clustering before decimation (see decimate())

# fasteners and small hardware, by prim name
DROP_NAMES = re.compile(
    r"SCREW|screw|_NUT|_nut|Hex_thin_nut|INSERT|WASHER|washer|CBSTSE|MEIHUA|"
    r"Hex_socket_head|PH_Pan_head|ELEC_WIRING_PCB")
# visible duplicates of the Blue Robotics flange (its twin at the front is hidden in the CAD)
DROP_PATHS = re.compile(r"/Main_Enclosure_Assembly/O_Ring_Flange/")
# clear acrylic: the 6.5" tube and the flat front end cap (the ZED looks through it)
ACRYLIC = re.compile(r"/_300_BR_Main_Enclosure_65_Assy/(Part_1|WTE6_P_END_CAP_R1_Fillet1)/")
# inside the tube: seen only through the acrylic, decimated harder
INTERIOR = re.compile(r"/Main_Enclosure_Assembly/")
# silhouettes worth keeping round
SILHOUETTE = re.compile(r"NOZZLE|PROPELLER|NOSE_CONE|_Tube")


def build_sub_constant(name):
    """A constant from build_sub.py (single source of truth for COM_IN_CAD)."""
    tree = ast.parse(open(os.path.join(HERE, "build_sub.py")).read())
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(getattr(t, "id", None) == name for t in node.targets):
            return ast.literal_eval(node.value)
    raise KeyError(name)


def cad_to_godot(p, com, scale):
    """CAD (Z up, -Y forward, +X left) -> body FLU about the CoM -> Godot sub local.
    body = Rz(+90) (p - com) = (-(y-cy), x-cx, z-cz); godot = (-body_y, body_z, -body_x)."""
    d = (p - com) * scale
    return np.stack([-d[:, 0], d[:, 2], d[:, 1]], axis=1)


def material_color(prim):
    """(rgb, roughness, metallic) of the material bound to prim, or None."""
    mat, _ = UsdShade.MaterialBindingAPI(prim).ComputeBoundMaterial()
    if not mat:
        return None
    for child in mat.GetPrim().GetChildren():
        sh = UsdShade.Shader(child)
        if not sh:
            continue
        inp = {i.GetBaseName(): i.Get() for i in sh.GetInputs()}
        for key in ("diffuse_color_constant", "diffuseColor"):
            if inp.get(key) is not None:
                rough = inp.get("reflection_roughness_constant", inp.get("roughness", 0.5))
                metal = inp.get("metallic_constant", inp.get("metallic", 0.0))
                return tuple(float(c) for c in inp[key]), float(rough or 0.5), float(metal or 0.0)
    return None


def triangulate(counts, indices):
    starts = np.concatenate([[0], np.cumsum(counts)[:-1]])
    tris, face_of = [], []
    for k in np.unique(counts):
        if k < 3:
            continue
        sel = np.nonzero(counts == k)[0]
        s = starts[sel]
        for j in range(1, k - 1):
            tris.append(np.stack([indices[s], indices[s + j], indices[s + j + 1]], 1))
            face_of.append(sel)
    return np.concatenate(tris), np.concatenate(face_of)


def read_parts(stage):
    """Every visible mesh as dicts of world-space triangles split by colour."""
    xc = UsdGeom.XformCache()
    parts = []
    for prim in stage.Traverse(Usd.TraverseInstanceProxies()):
        if prim.GetTypeName() != "Mesh":
            continue
        path = str(prim.GetPath())
        if UsdGeom.Imageable(prim).ComputeVisibility() == UsdGeom.Tokens.invisible:
            parts.append(dict(path=path, drop="hidden", tris=0))
            continue
        mesh = UsdGeom.Mesh(prim)
        counts = np.asarray(mesh.GetFaceVertexCountsAttr().Get())
        indices = np.asarray(mesh.GetFaceVertexIndicesAttr().Get())
        pts = np.asarray(mesh.GetPointsAttr().Get(), dtype=np.float64)
        m = np.asarray(xc.GetLocalToWorldTransform(prim))
        world = pts @ m[:3, :3] + m[3, :3]
        faces, face_of = triangulate(counts, indices)
        if (mesh.GetOrientationAttr().Get() == UsdGeom.Tokens.leftHanded) != (np.linalg.det(m[:3, :3]) < 0):
            faces = faces[:, [0, 2, 1]]

        base = material_color(prim)
        if base is None:
            dc = mesh.GetDisplayColorAttr().Get()
            base = (tuple(dc[0]) if dc else (0.6, 0.6, 0.6), 0.5, 0.0)
        # per-face material from GeomSubsets
        face_mat = [base] * len(counts)
        for subset in UsdGeom.Subset.GetAllGeomSubsets(mesh):
            c = material_color(subset.GetPrim())
            if c is not None:
                for fi in subset.GetIndicesAttr().Get():
                    if fi < len(face_mat):
                        face_mat[fi] = c
        keys = sorted(set(face_mat))
        key_id = np.array([keys.index(c) for c in face_mat])[face_of]
        groups = [(keys[i], faces[key_id == i]) for i in range(len(keys))]
        lo, hi = world.min(0), world.max(0)
        parts.append(dict(path=path, verts=world, groups=groups, tris=len(faces),
                          diag=float(np.linalg.norm(hi - lo)), drop=None))
    return parts


def classify(part):
    name = part["path"].rsplit("/", 1)[-1]
    if part["drop"]:
        return part["drop"]
    if DROP_PATHS.search(part["path"] + "/"):
        return "duplicate"
    if DROP_NAMES.search(name):
        return "fastener"
    if part["diag"] < MIN_DIAG:
        return "tiny"
    return None


def target_tris(part, k):
    """Triangles to keep. CAD tessellation already puts triangles where the curvature
    is, so the target follows the original count, compressed (n^0.6) so that the huge
    tessellations (threads, knurls, fillets) lose the most."""
    n = part["tris"]
    f = 1.0
    if ACRYLIC.search(part["path"] + "/"):
        return n                       # already light (the tube is 384 tris)
    if INTERIOR.search(part["path"]):
        f = 0.5
    elif SILHOUETTE.search(part["path"]):
        f = 1.6
    return int(min(n, max(24, k * f * n ** 0.6)))


def cluster(v, f, grid):
    """Vertex clustering on a grid: moves no point more than grid*sqrt(3)/2."""
    _, inv = np.unique(np.floor(v / grid).astype(np.int64), axis=0, return_inverse=True)
    inv = inv.ravel()
    nv = np.zeros((inv.max() + 1, 3))
    np.add.at(nv, inv, v)
    nv /= np.bincount(inv)[:, None]
    nf = inv[f]
    nf = nf[(nf[:, 0] != nf[:, 1]) & (nf[:, 1] != nf[:, 2]) & (nf[:, 0] != nf[:, 2])]
    _, first = np.unique(np.sort(nf, axis=1), axis=0, return_index=True)
    return nv, nf[np.sort(first)]


def decimate(verts, faces, target):
    """Weld, cluster on a 0.5 mm grid, then quadric decimation down to target.
    The clustering matters: fast-simplification stalls on raw CAD tessellations (long
    fan slivers fail its flip test), e.g. a T200 propeller stops at 9.9k of 17k tris."""
    m = trimesh.Trimesh(verts, faces, process=True)   # welds duplicate CAD vertices
    m.remove_unreferenced_vertices()
    v, f = m.vertices, m.faces
    if len(f) > target:
        v2, f2 = cluster(v, f, WELD_GRID)
        if len(f2) >= 4:
            v, f = v2, f2
    if len(f) > target:
        v2, f2 = fast_simplification.simplify(v, f, target_count=target)
        if len(f2) >= 4:
            v, f = v2, f2
    return v, f


def smooth_normals(v, f, angle_deg):
    """Per-corner normals averaged over adjacent faces within angle_deg (auto smooth),
    then vertices split where the normals differ. Returns v, f, n."""
    fn = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])   # area weighted
    area = np.linalg.norm(fn, axis=1)
    keep = area > 1e-14
    f, fn, area = f[keep], fn[keep], area[keep]
    fu = fn / area[:, None]
    cos_t = np.cos(np.radians(angle_deg))
    cv = f.ravel()                                   # corner -> vertex
    cf = np.repeat(np.arange(len(f)), 3)             # corner -> face
    order = np.argsort(cv, kind="stable")
    cv_s, cf_s = cv[order], cf[order]
    uniq, start, deg = np.unique(cv_s, return_index=True, return_counts=True)
    cn = np.zeros((len(cv), 3))
    for d in np.unique(deg):
        sel = start[deg == d]
        idx = sel[:, None] + np.arange(d)[None, :]   # (nv, d) positions in sorted corners
        faces_ = cf_s[idx]                           # (nv, d)
        nu = fu[faces_]                              # (nv, d, 3)
        dots = np.einsum("aik,ajk->aij", nu, nu)     # (nv, d, d)
        w = (dots >= cos_t)[..., None] * fn[faces_][:, None, :, :]
        acc = w.sum(2)                               # (nv, d, 3)
        cn[order[idx.ravel()]] = acc.reshape(-1, 3)
    cn /= np.maximum(np.linalg.norm(cn, axis=1, keepdims=True), 1e-20)
    key = np.concatenate([cv[:, None].astype(np.float64), np.round(cn * 1000)], axis=1)
    _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    return v[cv[first]], inv.reshape(-1, 3), cn[first]


def quantize(rgb):
    return tuple(round(round(c / COLOR_STEP) * COLOR_STEP, 3) for c in rgb)


def estimate_com(parts):
    """Uniform-density volume centroid of every visible solid (fasteners included,
    the visible duplicate flange excluded). Each part's signed volume is integrated
    about its own bbox centre, so a few non-watertight parts barely move it."""
    vol_sum, mom = 0.0, np.zeros(3)
    open_vol = 0.0
    for p in parts:
        if p["drop"] or DROP_PATHS.search(p["path"] + "/"):
            continue
        faces = np.concatenate([g[1] for g in p["groups"]])
        m = trimesh.Trimesh(p["verts"], faces, process=True)
        c0 = m.bounds.mean(0)
        m.apply_translation(-c0)
        v = abs(m.volume)
        if v < 1e-12:
            continue
        vol_sum += v
        mom += v * (m.center_mass + c0)
        if not m.is_watertight:
            open_vol += v
    com = mom / vol_sum
    print(f"[com] uniform-density volume centroid (CAD frame): ({com[0]:.4f}, {com[1]:.4f}, {com[2]:.4f}) m;"
          f" solid volume {vol_sum * 1e3:.2f} L, {open_vol / vol_sum:.0%} of it in non-watertight parts")
    return com


def zed_in_body(stage, com, scale):
    """Front-plate centre of the ZED X Mini in the CAD, in body FLU about the CoM."""
    xc = UsdGeom.XformCache()
    pts = []
    for prim in stage.Traverse(Usd.TraverseInstanceProxies()):
        if prim.GetTypeName() == "Mesh" and "ZEDX_Mini" in str(prim.GetPath()):
            m = np.asarray(xc.GetLocalToWorldTransform(prim))
            pts.append(np.asarray(UsdGeom.Mesh(prim).GetPointsAttr().Get()) @ m[:3, :3] + m[3, :3])
    if not pts:
        return None
    pts = np.concatenate(pts)
    lo, hi = pts.min(0), pts.max(0)
    front = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])   # forward is -Y
    d = (front - com) * scale
    return np.array([-d[1], d[0], d[2]])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--estimate-com", action="store_true", help="print the uniform-density CoM estimate")
    ap.add_argument("--budget", type=int, default=TRI_BUDGET)
    ap.add_argument("--out", default=OUT)
    args = ap.parse_args()

    com = np.array(build_sub_constant("COM_IN_CAD"), dtype=np.float64)
    scale = float(build_sub_constant("CAD_SCALE"))
    stage = Usd.Stage.Open(CAD)
    parts = read_parts(stage)
    if args.estimate_com:
        estimate_com(parts)

    reasons = {}
    for p in parts:
        p["drop"] = classify(p)
        reasons[p["drop"]] = reasons.get(p["drop"], 0) + 1
    kept = [p for p in parts if not p["drop"]]
    tris_in = sum(p["tris"] for p in parts)
    tris_kept_in = sum(p["tris"] for p in kept)

    # scale k so the targets add up to the budget
    lo, hi = 0.01, 1000.0
    for _ in range(50):
        k = (lo * hi) ** 0.5
        if sum(target_tris(p, k) for p in kept) > args.budget:
            hi = k
        else:
            lo = k
    k = lo

    by_mat = {}
    for p in kept:
        target = target_tris(p, k)
        acrylic = bool(ACRYLIC.search(p["path"] + "/"))
        for (rgb, rough, metal), faces in p["groups"]:
            share = max(4, int(target * len(faces) / p["tris"]))
            v, f = decimate(p["verts"], faces, share)
            key = "acrylic" if acrylic else (quantize(rgb), round(rough, 2), round(metal, 2))
            by_mat.setdefault(key, []).append((cad_to_godot(v, com, scale), f))

    scene = trimesh.Scene()
    tris_out = 0
    lo_g, hi_g = np.full(3, np.inf), np.full(3, -np.inf)
    for key, chunks in sorted(by_mat.items(), key=lambda kv: str(kv[0])):
        offs = np.cumsum([0] + [len(c[0]) for c in chunks[:-1]])
        v = np.concatenate([c[0] for c in chunks])
        f = np.concatenate([c[1] + o for c, o in zip(chunks, offs)])
        v, f, n = smooth_normals(v, f, SMOOTH_ANGLE)
        lo_g, hi_g = np.minimum(lo_g, v.min(0)), np.maximum(hi_g, v.max(0))
        if key == "acrylic":
            name = "acrylic"
            mat = trimesh.visual.material.PBRMaterial(
                name=name, baseColorFactor=[0.85, 0.93, 1.0, 0.15], metallicFactor=0.0,
                roughnessFactor=0.05, alphaMode="BLEND", doubleSided=True)
        else:
            rgb, rough, metal = key
            name = "c_%02x%02x%02x" % tuple(int(round(c * 255)) for c in rgb)
            mat = trimesh.visual.material.PBRMaterial(
                name=name, baseColorFactor=[*rgb, 1.0], metallicFactor=metal, roughnessFactor=rough)
        mesh = trimesh.Trimesh(v, f, vertex_normals=n, process=False)
        mesh.visual = trimesh.visual.TextureVisuals(material=mat)
        scene.add_geometry(mesh, node_name=name, geom_name=name)
        tris_out += len(f)

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "wb") as fh:
        fh.write(trimesh.exchange.gltf.export_glb(scene, include_normals=True))

    print(f"[convert] parts: {len(parts)} meshes, kept {len(kept)}; dropped "
          + ", ".join(f"{n} {r}" for r, n in sorted(reasons.items(), key=lambda x: str(x)) if r))
    print(f"[convert] triangles: {tris_in:,} in the CAD, {tris_kept_in:,} in kept parts, {tris_out:,} written"
          f" (k={k:.2f}); {len(by_mat)} materials")
    size = hi_g - lo_g
    print(f"[convert] model size (Godot x,y,z = lateral, up, fore-aft): {size.round(3)} m;"
          f" bounds min {lo_g.round(3)} max {hi_g.round(3)}")
    zed = zed_in_body(stage, com, scale)
    if zed is not None:
        print(f"[convert] CAD ZED X Mini front plate in body FLU about COM_IN_CAD: {zed.round(3)} m")
    print(f"[convert] wrote {os.path.relpath(args.out, REPO)} ({os.path.getsize(args.out) / 1e6:.1f} MB)")


if __name__ == "__main__":
    sys.exit(main())
