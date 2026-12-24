#!/usr/bin/env python3
"""Rebuild catalogue.json from every plugin directory's manifest.json.

Intended for GitHub Actions on merge to `main` (never called by init_plugin.py locally).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

VALID_CATEGORIES = {"mouse", "keyboard", "speaker", "gamepad", "headset", "mic", "monitor", "other"}
VALID_STATUSES = {"tested", "untested", "unverified"}


def collect_modules(repo_root: Path) -> list[dict]:
    modules: list[dict] = []
    for entry in sorted(repo_root.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_dir() or entry.name.startswith("."):
            continue
        mf = entry / "manifest.json"
        if not mf.is_file():
            continue
        m = json.loads(mf.read_text(encoding="utf-8"))
        mid = str(m.get("id", "")).strip()
        name = str(m.get("name", "")).strip()
        if not mid or not name:
            raise ValueError(f"{mf}: missing required 'id' or 'name'")
        cat = str(m.get("category", "other")).strip().lower()
        if cat not in VALID_CATEGORIES:
            raise ValueError(f"{mf}: invalid category {cat!r}")
        status = str(m.get("status", "untested")).strip().lower()
        if status not in VALID_STATUSES:
            raise ValueError(f"{mf}: invalid status {status!r}")
        if str(m.get("runtime", "luau")).strip().lower() != "luau":
            raise ValueError(f"{mf}: runtime must be 'luau'")
        script = entry / str(m.get("entry_script", "plugin.luau"))
        if not script.is_file():
            raise ValueError(f"{mf}: entry_script not found: {script.name}")
        modules.append(
            {
                "id": mid,
                "slug": str(m.get("slug") or entry.name),
                "name": name,
                "manufacturer": str(m.get("manufacturer", "")),
                "category": cat,
                "version": str(m.get("version", "1.0.0")),
                "sdk_abi": str(m.get("sdk_abi", "1.0")),
                "status": status,
                "requires_internet": bool(m.get("requires_internet", False)),
                "description": str(m.get("description", "")),
                "homepage": str(m.get("homepage", "")),
            }
        )
    modules.sort(key=lambda item: (item["name"].lower(), item["id"].lower()))
    return modules


def main() -> int:
    ap = argparse.ArgumentParser(description="Validate plugins and optionally write catalogue.json")
    ap.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    ap.add_argument("--validate-only", action="store_true", help="Validate manifests without writing catalogue.json")
    args = ap.parse_args()

    repo_root = args.root.resolve()
    modules = collect_modules(repo_root)

    if args.validate_only:
        print(f"Validated {len(modules)} plugin(s) without modifying catalogue.json")
        return 0

    out_path = repo_root / "catalogue.json"
    payload = {"schema_version": 1, "modules": modules}
    out_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {out_path} with {len(modules)} plugin(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
