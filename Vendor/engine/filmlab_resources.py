#!/usr/bin/env python3
"""Package original and product profiles without modifying either source set."""
import json
import shutil
import sys
from pathlib import Path

engine = Path(__file__).resolve().parent
target = Path(sys.argv[1])
product = engine / "resources_product"
source = engine / "resources"
shaders = engine / "src/shaders"

shutil.copytree(source, target, dirs_exist_ok=True)
shutil.copy2(product / "NOTICE.md", target / "PRODUCT_PROFILES_NOTICE.md")
shutil.copy2(product / "neutral_print_filters_colour.json", target)
shutil.copy2(product / "paper_grades.json", target)
# Do not overwrite neutral_print_filters.json with the product black-and-white
# table. The engine merges only the colour table. Silver prints take wire values.
profiles = {}
for folder in (source, product):
    for path in sorted((folder / "profiles").glob("*.json")):
        if path.stem in profiles:
            raise ValueError(f"Duplicate profile id {path.stem}")
        profiles[path.stem] = (folder, json.loads(path.read_text(encoding="utf-8")))
        if folder == product:
            shutil.copy2(path, target / "profiles")

index = []
for name, (folder, doc) in profiles.items():
    info = doc["info"]
    alias = doc.get("derived_from")
    if alias:
        _, parent = profiles[alias]
        if "derived_from" in parent:
            raise ValueError(f"Nested alias {name}")
        info = {**parent["info"], **info, "stock": name}
    if info["stock"] != name or info["stage"] not in ("filming", "printing"):
        raise ValueError(f"Invalid profile name/stage {name}")
    if info["channel_model"] not in ("color", "bw") or info["type"] not in ("negative", "positive"):
        raise ValueError(f"Invalid profile type {name}")
    paper = info.get("target_print")
    if info["stage"] == "filming" and info["type"] == "negative":
        paper_info = profiles[paper][1]["info"]
        if paper_info["stage"] != "printing" or paper_info["channel_model"] != info["channel_model"]:
            raise ValueError(f"Incompatible paper for {name}")
    index.append(dict(id=name, name=info["name"], positive=info["type"] == "positive",
                      monochrome=info["channel_model"] == "bw", isPrint=info["stage"] == "printing",
                      printStock=paper or "kodak_portra_endura", derivedFrom=alias,
                      profileOrigin="alias" if alias else ("spektrafilm" if folder == source else "datasheet")))
index.sort(key=lambda item: item["name"])
(target / "StockIndex.json").write_text(json.dumps(index, ensure_ascii=False, indent=2), encoding="utf-8")
# The Command Line Tools do not include the offline Metal compiler. The native
# backend compiles this single translation unit with safe/precise flags and
# verifies the upstream math probe on each device.
metal = [(shaders / "spk_common.h").read_text().replace("#pragma once", "")]
for path in sorted(shaders.glob("*.metal")):
    metal.append(path.read_text().replace('#include "spk_common.h"', ""))
(target / "spektralab.metallib.source").write_text("\n".join(metal))
print("FilmLab resources:", len(index), "profiles,", len(metal) - 1, "Metal sources")
