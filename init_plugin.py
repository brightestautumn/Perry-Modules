#!/usr/bin/env python3
"""Initialize and validate a Perry Luau plugin package from its manifest.json.

Usage:
  ./init_plugin.py <plugin-dir> [--force] [--check]

What it does:
  1. Reads and validates `<plugin-dir>/manifest.json` (id, slug, category, matches,
     capabilities, permissions, status: tested | untested | unverified).
  2. Creates `assets/` if absent.
  3. Generates a sandboxed ABI 1.0 Luau `plugin.luau` scaffold matched to the
     device category's standardized Perry tabs (never overwrites unless --force).
  4. Optionally runs `perry-plugin-host --check` when available (--check).

Note: `catalogue.json` is never modified locally — GitHub Actions updates it
automatically only when a plugin PR is merged into `main`.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

VALID_CATEGORIES = {"mouse", "keyboard", "speaker", "gamepad", "headset", "mic", "monitor", "other"}
VALID_STATUSES = {"tested", "untested", "unverified"}
SAFE_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")


def parse_hex_or_int(val, field: str) -> int:
    if isinstance(val, int) and not isinstance(val, bool):
        return val
    if isinstance(val, str):
        s = val.strip()
        return int(s, 16) if s.lower().startswith("0x") else int(s, 10)
    raise ValueError(f"Expected int or hex string for {field}, got {val!r}")


def validate_manifest(m: dict, plugin_dir: Path) -> dict:
    mid = str(m.get("id", "")).strip()
    if not SAFE_ID_RE.match(mid) or ".." in mid:
        raise ValueError(f"Invalid manifest id: {mid!r}")

    slug = str(m.get("slug") or plugin_dir.name).strip()
    if not SAFE_ID_RE.match(slug) or ".." in slug:
        raise ValueError(f"Invalid manifest slug: {slug!r}")

    name = str(m.get("name", "")).strip()
    if not name:
        raise ValueError("Manifest missing non-empty 'name'")

    cat = str(m.get("category", "other")).strip().lower()
    if cat not in VALID_CATEGORIES:
        raise ValueError(f"Invalid category {cat!r}; expected one of {sorted(VALID_CATEGORIES)}")

    status = str(m.get("status", "untested")).strip().lower()
    if status not in VALID_STATUSES:
        raise ValueError(f"Invalid status {status!r}; expected one of {sorted(VALID_STATUSES)}")

    matches = m.get("matches", [])
    if not isinstance(matches, list):
        raise ValueError("'matches' must be a list")
    for idx, rule in enumerate(matches):
        vid = parse_hex_or_int(rule.get("vid"), f"matches[{idx}].vid")
        pid = parse_hex_or_int(rule.get("pid"), f"matches[{idx}].pid")
        if vid <= 0 or pid <= 0 or vid > 0xFFFF or pid > 0xFFFF:
            raise ValueError(f"matches[{idx}] VID/PID out of range: {vid:#x}:{pid:#x}")

    m.setdefault("schema_version", 1)
    m["slug"] = slug
    m["category"] = cat
    m["status"] = status
    m.setdefault("version", "0.1.0")
    m.setdefault("sdk_abi", "1.0")
    m.setdefault("runtime", "luau")
    m.setdefault("entry_script", "plugin.luau")
    m.setdefault("requires_internet", False)
    m.setdefault("card_size", "1x1")
    m.setdefault("permissions", ["hid"])
    return m


def build_luau_scaffold(m: dict) -> str:
    mid = m["id"]
    name = m["name"].replace('"', '\\"')
    mfg = str(m.get("manufacturer", "Generic")).replace('"', '\\"')
    cat = m["category"]
    status = m["status"]
    caps = m.get("capabilities", {}) or {}
    verified = status == "tested"
    has_lighting = bool(caps.get("lighting", False))
    has_controls = bool(caps.get("controls", False))
    has_perf = bool(caps.get("performance", True))
    is_audio = cat in {"headset", "speaker", "mic"}
    is_monitor = cat == "monitor"

    lighting_block = ""
    if has_lighting:
        lighting_block = """
    lighting = {
      color_range = {
        kind = "rgb8bit", bit_depth = 8, max_distinct_colors = 16777216,
        indexed_stops = { "#FF0000", "#FFFF00", "#00FF00", "#00FFFF", "#0000FF", "#FF00FF" },
        supports_wheel = true, range_label = "24-bit RGB",
      },
      min_brightness = 0, max_brightness = 100, min_speed = 0, max_speed = 5,
      supports_palette = true, palette_variable_size = false, default_palette_slots = 6, max_palette_slots = 6,
      zones = { { id = "primary", name = "Primary", svg_zone_id = "" } },
      effects = {
        { id = "single_static", name = "Static", preview_pattern = "static", uses_color = true, uses_palette = false, uses_speed = false, uses_brightness = true, uses_direction = false, uses_reactive_mask = false },
        { id = "off", name = "Off", preview_pattern = "off", uses_color = false, uses_palette = false, uses_speed = false, uses_brightness = false, uses_direction = false, uses_reactive_mask = false },
      },
    },"""

    controls_block = ""
    if has_controls:
        controls_block = """
    controls = {
      remap_allowed = false,
      inputs = {},
      available_actions = {},
    },"""

    if is_audio:
        perf_items = '{ key = "volume", label = "Monitoring Level", unit = "%", type = "slider", min_val = 0, max_val = 100, step = 1 }'
        perf_title = "Audio Controls"
    elif is_monitor:
        perf_items = '{ key = "brightness", label = "Display Brightness", unit = "%", type = "slider", min_val = 0, max_val = 100, step = 1 }'
        perf_title = "Display Controls"
    else:
        perf_items = '{ key = "polling_rate", label = "Polling Rate", unit = "Hz", type = "segmented", choices = { {"125", "125 Hz"}, {"500", "500 Hz"}, {"1000", "1000 Hz"} } }'
        perf_title = "Performance Tuning"

    perf_block = ""
    if has_perf:
        perf_block = f"""
    performance_sections = {{
      {{
        id = "main", title = "{perf_title}",
        items = {{ {perf_items} }},
      }},
    }},"""

    return f"""--!nonstrict
-- Auto-initialized from manifest.json by init_plugin.py
-- Module: {mid} ({name}) · category={cat} · status={status}

local M = {{}}
local VERIFIED_HW = {"true" if verified else "false"}

local function default_state()
  return {{
    polling_rate = 500,
    volume = 70,
    brightness = 80,
    lighting = {{
      mode = "single_static",
      color = "#00BFA5",
      brightness = 80,
      speed = 3,
      user_colors = {{ "#FF0000", "#FFFF00", "#00FF00", "#00FFFF", "#0000FF", "#FF00FF" }},
    }},
  }}
end

function M.init(_ctx) end

function M.describe(_ctx)
  return {{
    device_id = "{mid}",
    display_name = "{name}",
    manufacturer = "{mfg}",
    model_number = "{name}",
    firmware_version = "Unknown",
    transport_name = "USB HID",
    category = "{cat}",
    default_state = default_state(),{controls_block}{lighting_block}{perf_block}
  }}
end

function M.validate_state(_ctx, state)
  if type(state) ~= "table" then return default_state() end
  return state
end

function M.apply_live_lighting(ctx, state)
  if ctx and ctx.device and ctx.device.simulated then return end
  if not VERIFIED_HW then
    error("Hardware writes safety-gated: set VERIFIED_HW = true after validating packets on real hardware.")
  end
  -- TODO: send vendor-specific HID packet via perry.send_feature / perry.write_output
end

function M.apply_state(ctx, state, _mode)
  if ctx and ctx.device and ctx.device.simulated then
    return "Applied in simulation mode"
  end
  if not VERIFIED_HW then
    error("Hardware writes safety-gated pending real-device packet verification.")
  end
  M.apply_live_lighting(ctx, state)
  return "Applied device state"
end

function M.run_diagnostics(_ctx, _state)
  return {{
    ok = true,
    in_sync = true,
    summary = VERIFIED_HW and "Driver ready." or "Placeholder profile (hardware writes safety-gated).",
    packet_log = "",
  }}
end

return M
"""


def main() -> int:
    ap = argparse.ArgumentParser(description="Initialize a Perry Luau plugin from manifest.json")
    ap.add_argument("plugin_dir", type=Path, help="Path to plugin directory containing manifest.json")
    ap.add_argument("--force", action="store_true", help="Overwrite existing entry script")
    ap.add_argument("--check", action="store_true", help="Run perry-plugin-host --check on generated script")
    args = ap.parse_args()

    plugin_dir = args.plugin_dir.resolve()
    manifest_path = plugin_dir / "manifest.json"
    if not manifest_path.is_file():
        print(f"ERROR: manifest.json not found in {plugin_dir}", file=sys.stderr)
        return 1

    raw = json.loads(manifest_path.read_text(encoding="utf-8"))
    manifest = validate_manifest(raw, plugin_dir)
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    (plugin_dir / "assets").mkdir(exist_ok=True)

    entry_path = plugin_dir / manifest["entry_script"]
    if entry_path.exists() and not args.force:
        print(f"Kept existing {entry_path.name} (pass --force to overwrite)")
    else:
        entry_path.parent.mkdir(parents=True, exist_ok=True)
        entry_path.write_text(build_luau_scaffold(manifest), encoding="utf-8")
        print(f"Initialized {entry_path}")

    if args.check:
        host = shutil.which("perry-plugin-host") or str(Path.home() / ".local/bin/perry-plugin-host")
        if os.path.isfile(host):
            res = subprocess.run([host, "--check", str(entry_path)], capture_output=True, text=True)
            if res.returncode != 0:
                print(res.stderr, file=sys.stderr)
                return res.returncode
            print(f"Static check passed: {entry_path}")
        else:
            print("WARNING: perry-plugin-host not found; skipped --check")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
