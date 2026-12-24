#!/usr/bin/env python3
"""Rebuild catalogue.json from every module directory's manifest.json.

Intended for GitHub Actions on merge to `main` (never called by init_module.py locally).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path, PurePosixPath

VALID_CATEGORIES = {"mouse", "keyboard", "speaker", "gamepad", "headset", "mic", "monitor", "other"}
VALID_STATUSES = {"tested", "untested", "unverified"}
RAW_REPO_BASE = "https://raw.githubusercontent.com/brightestautumn/Perry-Modules/main"
MAX_ASSET_BYTES = 2 * 1024 * 1024


def is_safe_rel(rel: str) -> bool:
    if not rel or "\\" in rel or "\x00" in rel:
        return False
    p = PurePosixPath(rel)
    if p.is_absolute():
        return False
    return all(part not in ("", ".", "..") for part in p.parts)


def collect_modules(repo_root: Path) -> list[dict]:
    modules: list[dict] = []
    for entry in sorted(repo_root.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_dir() or entry.name.startswith(".") or entry.name == "docs":
            continue
        mf = entry / "manifest.json"
        if not mf.is_file():
            continue
        m = json.loads(mf.read_text(encoding="utf-8"))
        mid = str(m.get("id", "")).strip()
        name = str(m.get("name", "")).strip()
        slug = str(m.get("slug") or entry.name).strip()
        if not mid or not name:
            raise ValueError(f"{mf}: missing required 'id' or 'name'")
        if slug != entry.name:
            raise ValueError(f"{mf}: slug '{slug}' must match folder name '{entry.name}'")
        cat = str(m.get("category", "other")).strip().lower()
        if cat not in VALID_CATEGORIES:
            raise ValueError(f"{mf}: invalid category {cat!r}")
        status = str(m.get("status", "untested")).strip().lower()
        if status not in VALID_STATUSES:
            raise ValueError(f"{mf}: invalid status {status!r}")
        if str(m.get("runtime", "luau")).strip().lower() != "luau":
            raise ValueError(f"{mf}: runtime must be 'luau'")
        if bool(m.get("requires_internet", False)):
            raise ValueError(f"{mf}: requires_internet must be false (modules run offline)")

        entry_script = str(m.get("entry_script", "module.luau")).strip()
        if not is_safe_rel(entry_script):
            raise ValueError(f"{mf}: unsafe entry_script {entry_script!r}")
        script = entry / entry_script
        if not script.is_file():
            raise ValueError(f"{mf}: entry_script not found: {entry_script}")
        if script.stat().st_size > 512 * 1024:
            raise ValueError(f"{mf}: {entry_script} exceeds 512 KiB limit")

        files = ["manifest.json", entry_script]
        illustration = str(m.get("illustration", "")).strip()
        if illustration:
            if not is_safe_rel(illustration):
                raise ValueError(f"{mf}: unsafe illustration path {illustration!r}")
            img_path = entry / illustration
            if not img_path.is_file():
                raise ValueError(f"{mf}: illustration not found: {illustration}")
            if img_path.stat().st_size > MAX_ASSET_BYTES:
                raise ValueError(f"{mf}: illustration {illustration} exceeds 2 MiB limit")
            files.append(illustration)

        base_url = f"{RAW_REPO_BASE}/{slug}"
        modules.append(
            {
                "id": mid,
                "slug": slug,
                "name": name,
                "manufacturer": str(m.get("manufacturer", "")),
                "category": cat,
                "version": str(m.get("version", "1.0.0")),
                "sdk_abi": str(m.get("sdk_abi", "1.0")),
                "status": status,
                "requires_internet": False,
                "description": str(m.get("description", "")),
                "homepage": str(m.get("homepage", "")),
                "base_url": base_url,
                "illustration": illustration,
                "files": files,
                "download_url": f"{base_url}/manifest.json",
            }
        )
    modules.sort(key=lambda item: (item["name"].lower(), item["id"].lower()))
    return modules


def main() -> int:
    ap = argparse.ArgumentParser(description="Validate modules and optionally write catalogue.json")
    ap.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    ap.add_argument("--validate-only", action="store_true", help="Validate manifests without writing catalogue.json")
    args = ap.parse_args()

    repo_root = args.root.resolve()
    modules = collect_modules(repo_root)

    if args.validate_only:
        print(f"Validated {len(modules)} module(s) without modifying catalogue.json")
        return 0

    out_path = repo_root / "catalogue.json"
    payload = {"schema_version": 1, "modules": modules}
    out_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {out_path} with {len(modules)} module(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
