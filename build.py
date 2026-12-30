#!/usr/bin/env python3
"""Build the GrindTarget package, installer, and release manifest."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

SOURCE = Path(__file__).resolve().parent
REPO = "dragons-gate-grindtarget"
RELEASES = f"https://github.com/wizzydizzy-ctrl/{REPO}/releases"


def lua_function(filename):
    return "function(...)\n" + (SOURCE / filename).read_text(encoding="utf-8") + "\nend"


def write_package(path, version, code, pattern=None):
    name = path.stem
    root = ET.Element("MudletPackage", version="1.001")
    if pattern:
        aliases = ET.SubElement(root, "AliasPackage")
        alias = ET.SubElement(aliases, "Alias", isActive="yes", isFolder="no")
        ET.SubElement(alias, "name").text = "GrindTarget Commands"
        ET.SubElement(alias, "regex").text = pattern
        ET.SubElement(alias, "script").text = (
            'local entry = DGCombatPackages and DGCombatPackages.entries.GrindTarget\n'
            'if entry then entry.run(matches[2]) else echo("\\n[GrindTarget] Runtime unavailable.\\n") end'
        )
    scripts = ET.SubElement(root, "ScriptPackage")
    script = ET.SubElement(scripts, "Script", isActive="yes", isFolder="no")
    ET.SubElement(script, "name").text = name + " Runtime"
    ET.SubElement(script, "script").text = code
    members = {
        name + ".xml": ET.tostring(root, encoding="utf-8", xml_declaration=True),
        "config.lua": f'mpackage = "{name}"\ntitle = "{name}"\nversion = "{version}"\n',
        "NOTICE.txt": (SOURCE / "NOTICE.txt").read_bytes(),
    }
    with ZipFile(path, "w") as archive:
        for filename, data in members.items():
            member = ZipInfo(filename, date_time=(2020, 1, 1, 0, 0, 0))
            member.compress_type = ZIP_DEFLATED
            member.external_attr = 0o644 << 16
            archive.writestr(member, data)


def build(version, output):
    if not re.fullmatch(r"[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}", version):
        raise ValueError("Version must have three numeric components.")
    output.mkdir(parents=True, exist_ok=True)
    initialize = "local initialize = " + lua_function("package.lua") + "\n"
    engine = lua_function("GrindTarget.lua")
    updater = lua_function("updater.lua")
    digest = lua_function("sha256.lua")
    client = lua_function("CoreClient.lua")
    game_data = lua_function("GameData.lua")
    status_box = lua_function("StatusBox.lua")
    stance = lua_function("CombatStance.lua")

    package = output / "GrindTarget.mpackage"
    abbreviations = lua_function("CommandAbbreviations.lua")
    runtime = initialize + f'initialize({{version = "{version}", repository = "{REPO}"}}, {engine}, {updater}, {digest}, {status_box}, {stance}, {abbreviations}, {client}, {game_data})\n'
    write_package(package, version, runtime, r"(?i)^grindtarget(?:[ \t]+(.*))?$")

    install = initialize + (
        'tempTimer(0.25, function()\n'
        '    local removed, reason = uninstallPackage("GrindTargetInstaller")\n'
        '    if not removed then echo("\\n[GrindTarget] " .. tostring(reason) .. "\\n"); return end\n'
        f'    initialize({{repository = "{REPO}"}}, nil, {updater}, {digest})\n'
        'end)\n'
    )
    write_package(output / "GrindTargetInstaller.mpackage", version, install)

    payload = package.read_bytes()
    manifest = {
        "package": "GrindTarget",
        "version": version,
        "minimum_mudlet": "5.0.0",
        "archive_url": f"{RELEASES}/download/v{version}/{package.name}",
        "archive_size": len(payload),
        "sha256": hashlib.sha256(payload).hexdigest(),
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("--output", type=Path, default=SOURCE / "dist")
    args = parser.parse_args()
    build(args.version, args.output)
