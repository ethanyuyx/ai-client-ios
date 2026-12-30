#!/usr/bin/env python3
"""xcodegen 生成工程后，修正 Icon Composer 图标包的文件类型。"""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
PBXPROJ = ROOT / "Pier.xcodeproj" / "project.pbxproj"
ICON_TYPE = "folder.iconcomposer.icon"

lines = PBXPROJ.read_text().splitlines(keepends=True)
changed = 0
for i, line in enumerate(lines):
    if "isa = PBXFileReference;" not in line or not re.search(r'path = "?[^;"]+\.icon"?;', line):
        continue
    fixed = re.sub(r"\s*(lastKnownFileType|explicitFileType) = [^;]+;", "", line)
    fixed = fixed.replace("isa = PBXFileReference;", f"isa = PBXFileReference; lastKnownFileType = {ICON_TYPE};", 1)
    if fixed != line:
        lines[i] = fixed
        changed += 1

PBXPROJ.write_text("".join(lines))
print(f"fix_icon_filetype: {changed} reference(s) set to {ICON_TYPE}")
