"""Static world: the pool and, optionally, the props of a scenario v0 file (docs/handoff/PROTOCOLS.md)."""
import json
import math
import os
from dataclasses import dataclass, field

import numpy as np

# pool from assets/world.usda: 50 x 25 m centred on the origin, surface z=0, flat floor
POOL_X = 25.0
POOL_Y = 12.5
POOL_FLOOR_Z = -2.134
POOL_DECK_Z = 0.305


@dataclass
class Box:
    "Static collision box, world frame. yaw is about world +z, radians."
    center: np.ndarray
    size: np.ndarray
    yaw: float = 0.0
    name: str = ""


@dataclass
class Scenario:
    spawn_pos: np.ndarray | None = None
    spawn_yaw: float = 0.0
    boxes: list[Box] = field(default_factory=list)


# The catalog key is "collision"; the other two spellings are still accepted
_COLLISION_KEYS = ("collision", "collision_boxes", "boxes")


def _rot_z(yaw):
    c, s = math.cos(yaw), math.sin(yaw)
    return np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]])


def load_scenario(path, catalog_path=None):
    """Read scenarios/<name>.json and turn every prop's local collision boxes into world boxes.
    A bare name is looked up in the repo's scenarios/ folder. The catalog defaults to the
    props.json next to the scenario."""
    if not os.path.exists(path) and not path.endswith(".json"):
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        path = os.path.join(here, "scenarios", path + ".json")
    with open(path) as f:
        scen = json.load(f)
    if scen.get("version", 0) != 0:
        raise ValueError(f"{path}: scenario version {scen.get('version')} not supported (want 0)")

    if catalog_path is None:
        # Next to the scenario, else the repo's catalog (for scenarios in subfolders like dev/).
        catalog_path = os.path.join(os.path.dirname(path), "props.json")
        if not os.path.exists(catalog_path):
            catalog_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                                        "scenarios", "props.json")
    catalog = {}
    if scen.get("props"):
        with open(catalog_path) as f:
            catalog = json.load(f)
        catalog = catalog.get("props", catalog)    # tolerate {"version": 0, "props": {...}}

    out = Scenario()
    spawn = scen.get("spawn")
    if spawn:
        out.spawn_pos = np.array(spawn.get("pos", [0.0, 0.0, -0.5]), float)
        out.spawn_yaw = math.radians(spawn.get("yaw_deg", 0.0))

    for i, prop in enumerate(scen.get("props", [])):
        entry = catalog.get(prop["type"])
        if entry is None:
            print(f"[WAUV] scenario: prop type {prop['type']!r} not in {catalog_path}, no collision")
            continue
        local = next((entry[k] for k in _COLLISION_KEYS if k in entry), [])
        yaw = math.radians(prop.get("yaw_deg", 0.0))
        R, origin = _rot_z(yaw), np.array(prop["pos"], float)
        for j, b in enumerate(local):
            out.boxes.append(Box(origin + R @ np.array(b["center"], float), np.array(b["size"], float),
                                 yaw, f"{prop['type']}_{i}_{j}"))
    return out
