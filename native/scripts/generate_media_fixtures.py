#!/usr/bin/env python3
"""Generate deterministic, non-user media for native decoder checks."""
import hashlib
import json
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1] / "contract-fixtures" / "media"
root.mkdir(parents=True, exist_ok=True)

def generate(name, source, *options):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi",
                    "-i", source, *options, str(root / name)], check=True)

for name in ["sample.png", "sample.jpg"]:
    generate(name, "testsrc2=size=320x240:rate=1", "-frames:v", "1")
subprocess.run(["cwebp", "-quiet", str(root / "sample.png"), "-o", str(root / "sample.webp")], check=True)
generate("large.jpg", "testsrc2=size=4096x4096:rate=1", "-frames:v", "1", "-q:v", "4")
generate("sample.gif", "testsrc2=size=160x120:rate=5", "-t", "2", "-loop", "0")
generate("sample.mp4", "testsrc2=size=320x240:rate=24", "-t", "2", "-an", "-c:v", "libx264",
         "-profile:v", "baseline", "-pix_fmt", "yuv420p", "-movflags", "+faststart")
generate("sample.webm", "testsrc2=size=320x240:rate=24", "-t", "2", "-an", "-c:v", "libvpx-vp9",
         "-pix_fmt", "yuv420p", "-b:v", "150k")
manifest = {p.name: {"bytes": p.stat().st_size, "sha256": hashlib.sha256(p.read_bytes()).hexdigest()}
            for p in sorted(root.iterdir()) if p.suffix != ".json"}
(root / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(json.dumps(manifest, indent=2))
