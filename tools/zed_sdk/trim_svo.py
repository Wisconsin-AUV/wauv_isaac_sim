#!/usr/bin/env python3
"""Cut a stretch out of a ZED SVO2 recording into a smaller SVO2 the SDK still plays.

    .venv/bin/python tools/zed_sdk/trim_svo.py REC.svo2 OUT.svo2 --frames 49631 50414 --before 40

SVO2 is MCAP: an svo_header message, the camera's channels (side_by_side H.264 frames,
image_metadata, sensors, integrated_sensors) and an svo_footer listing every message's log
time per topic. This keeps the header, every message from the keyframe at or before
FIRST - BEFORE up to frame LAST, and writes a footer for what's kept. Frames count
side_by_side messages from 0, as krill's zedframes does; the SDK counts one lower on these
recordings. Timestamps are untouched, so frames still match the original by time.

Uploading a minute of a 5.8 GB recording to a GPU box is the reason this exists.
"""
import argparse
import json
import struct

from mcap.reader import make_reader
from mcap.writer import CompressionType, Writer

FOOTER = 56
KEYFRAME = 3


def frame_type(data):
    size = struct.unpack_from("<I", data, 4)[0]
    return struct.unpack_from("<I", data, 8 + size + 36)[0]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("svo2")
    ap.add_argument("out")
    ap.add_argument("--frames", type=int, nargs=2, required=True, metavar=("FIRST", "LAST"))
    ap.add_argument("--before", type=int, default=40, help="also keep this many frames before FIRST")
    args = ap.parse_args()
    first, last = args.frames

    with open(args.svo2, "rb") as fh:
        reader = make_reader(fh)
        summary = reader.get_summary()
        sbs = next(c for c in summary.channels.values() if c.topic.endswith("/side_by_side"))
        # Pass 1: side_by_side times and frame types, to find the window.
        frames = [(m.log_time, frame_type(m.data))
                  for _, _, m in reader.iter_messages(topics=[sbs.topic])]
    if last >= len(frames):
        raise SystemExit(f"the recording has {len(frames)} frames")
    start = max(0, first - args.before)
    while start > 0 and frames[start][1] != KEYFRAME:
        start -= 1
    if frames[start][1] != KEYFRAME:
        raise SystemExit("no keyframe before the window")
    t0, t1 = frames[start][0], frames[last][0]

    kept = {}
    with open(args.svo2, "rb") as fh, open(args.out, "wb") as out:
        reader = make_reader(fh)
        header = reader.get_header()
        w = Writer(out, compression=CompressionType.NONE)
        w.start(profile=header.profile, library=header.library)
        schema_ids, channel_ids = {}, {}
        for sid, sc in sorted(summary.schemas.items()):
            schema_ids[sid] = w.register_schema(sc.name, sc.encoding, sc.data)
        for cid, ch in sorted(summary.channels.items()):
            channel_ids[cid] = w.register_channel(ch.topic, ch.message_encoding,
                                                  schema_ids.get(ch.schema_id, 0), ch.metadata)
        footer = None
        for _, ch, m in reader.iter_messages(log_time_order=False):
            if ch.topic == "svo_footer":
                footer = (ch.id, m)
                continue
            if ch.topic != "svo_header" and not (t0 <= m.log_time <= t1):
                continue
            if ch.topic == "svo_header":
                # Keep its distance ahead of the first frame, as in the original, so nothing
                # counts frames from the start of the whole recording.
                lead = max(0, frames[0][0] - m.log_time)
                w.add_message(channel_ids[ch.id], t0 - lead, m.data, t0 - lead, m.sequence)
                continue
            w.add_message(channel_ids[ch.id], m.log_time, m.data, m.publish_time, m.sequence)
            if ch.topic != "svo_header":
                kept.setdefault(ch.topic, []).append(m.log_time)
        if footer is None:
            raise SystemExit("no svo_footer in the recording")
        cid, m = footer
        old = json.loads(m.data)
        new = {topic: sorted(kept.get(topic, [])) for topic in old}
        w.add_message(channel_ids[cid], m.log_time, json.dumps(new, separators=(",", ":")).encode(),
                      m.publish_time, m.sequence)
        w.finish()

    n = len(kept.get(sbs.topic, []))
    print(f"kept frames {start}..{last} ({n} frames, from the keyframe at {start}); "
          f"frame {first} of the recording is frame {first - start} here")


if __name__ == "__main__":
    main()
