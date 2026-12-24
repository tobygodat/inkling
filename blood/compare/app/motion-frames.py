"""Trace every recorded dock and filter line frame from the 402pt phone journeys.

Usage: python3 motion-frames.py /path/swift.mp4 /path/blood.mp4
Requires ffmpeg, ffprobe and numpy. Keep actual timestamps (recordVideo
omits repeated frames). FrameProbe, not the recording, measures hitches.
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
    with subprocess.Popen([
        "ffmpeg", "-v", "error", "-threads", "2", "-i", movie,
        "-vf", "scale=402:874", "-fps_mode", "passthrough", "-enc_time_base", "1:60000",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
    ], stdout=subprocess.PIPE) as video, movie.with_suffix(".csv").open("w") as dest:
        writer = csv.writer(dest)
        writer.writerow(["seconds", "dockLeft", "dockRight", "filterLeft", "filterRight", "askTop"])
        for stamp in times:
            frame = np.frombuffer(video.stdout.read(402*874*3), np.uint8).reshape(874, 402, 3)
            r, g, b = frame.astype(np.int16).transpose(2, 0, 1)
            blue = (b > r+60) & (g > r+15)
            def span(y):
                strip = blue[y-6:y+7]
                xs = np.flatnonzero(strip[strip.sum(axis=1).argmax()])
                return (int(xs[0]), int(xs[-1])+1) if len(xs) >= 4 else ("", "")
            gray = (frame[300:783].max(axis=2) < 170).sum(axis=1)
            rows = np.flatnonzero(gray > 390)
            writer.writerow([stamp, *span(780), *span(159), int(rows[0])+300 if len(rows) else ""])
        assert not video.stdout.read(1)
        assert video.wait() == 0
    print(movie, len(times), "frames")


for arg in sys.argv[1:]:
    trace(Path(arg))
