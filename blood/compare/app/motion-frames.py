"""Trace every recorded dock and filter line frame from the 402pt phone journeys.

Usage: python3 motion-frames.py /path/swift.mp4 /path/blood.mp4
Requires ffmpeg, ffprobe and numpy. Keep actual timestamps (recordVideo
omits repeated frames). Use MotionMetrics for hitches. Coordinates target
the light, standard-size testOneLineForTabsReadingAndAsk and
testSlideAlongAndNarrowTheInbox recordings. Check the source frames when
interpreting the full-width gray edge, which can also match a keyboard.
"""
import csv
from pathlib import Path
import subprocess
import sys

import numpy as np


def trace(movie):
    stamps = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "packet=pts_time", "-of", "csv=p=0", movie
    ], text=True)
    times = sorted(float(line) for line in stamps.splitlines() if line.strip())
    # Raw RGB has no timestamps. Assign synthetic ones just for the pipe to
    # avoid ffmpeg muxer warnings on sparse recordings. Use the original
    # presentation times above for the trace and verify the decoded count.
    with subprocess.Popen([
        "ffmpeg", "-v", "error", "-threads", "2", "-i", movie,
        "-vf", "scale=402:874,setpts=N", "-fps_mode", "passthrough", "-enc_time_base", "1:60000",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
    ], stdout=subprocess.PIPE) as video, movie.with_suffix(".csv").open("w") as dest:
        writer = csv.writer(dest)
        writer.writerow(["seconds", "dockLeft", "dockRight", "filterLeft", "filterRight", "askTop"])
        for stamp in times:
            frame = np.frombuffer(video.stdout.read(402*874*3), np.uint8).reshape(874, 402, 3)
            def span(y):
                r, g, b = frame[y-6:y+7].astype(np.int16).transpose(2, 0, 1)
                strip = (b > r+60) & (g > r+15)
                xs = np.flatnonzero(strip[strip.sum(axis=1).argmax()])
                return (int(xs[0]), int(xs[-1])+1) if len(xs) >= 4 else ("", "")
            pixels = frame[300:783]
            gray = ((pixels[:, :, 0] < 170) & (pixels[:, :, 1] < 170) & (pixels[:, :, 2] < 170)).sum(axis=1)
            rows = np.flatnonzero(gray > 390)
            writer.writerow([stamp, *span(780), *span(159), int(rows[0])+300 if len(rows) else ""])
        assert not video.stdout.read(1)
        assert video.wait() == 0
    print(movie, len(times), "frames")


for arg in sys.argv[1:]:
    trace(Path(arg))
