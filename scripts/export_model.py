"""Export the YOLO Open Images V7 detector to Core ML for NaviApp.

Writes build-model/NaviDetector.mlpackage (or .mlmodel). CI compiles it to
Model/NaviDetector.mlmodelc. Change WEIGHTS to try another model; REQUIRED
lists the class names the app relies on (see NaviApp/ObjectKind.swift).
"""

import shutil
import sys
from pathlib import Path

from ultralytics import YOLO

WEIGHTS = "yolov8s-oiv7.pt"
REQUIRED = {"door", "chair", "waste container", "person"}

model = YOLO(WEIGHTS)
names = {n.lower() for n in model.names.values()}
missing = REQUIRED - names
if missing:
    sys.exit(f"Model mist klassen die de app nodig heeft: {sorted(missing)}")

out = Path(model.export(format="coreml", nms=True, imgsz=640))
dest_dir = Path("build-model")
dest_dir.mkdir(exist_ok=True)
dest = dest_dir / f"NaviDetector{out.suffix}"
if dest.exists():
    shutil.rmtree(dest) if dest.is_dir() else dest.unlink()
shutil.move(str(out), dest)
print(f"Model klaar: {dest}")
