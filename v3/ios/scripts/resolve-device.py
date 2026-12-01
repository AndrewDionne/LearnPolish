"""Resolve an explicitly selected physical iPhone from devicectl JSON.

CoreDevice identifier is used for installation/launch, hardware UDID for
Xcode build destination. Never guess a device from a partial/name match.
"""
import json
import re
import sys

IDENTIFIER = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f-]+")

def valid(value):
    return isinstance(value,str) and IDENTIFIER.fullmatch(value) is not None

def resolve(document, selected):
    if not valid(selected):
        raise ValueError("Provide the complete identifier from devicectl or hardware UDID.")
    rows = document.get("result", {}).get("devices", [])
    matches = []
    for row in rows:
        props = row.get("hardwareProperties") or {}
        core, udid = row.get("identifier"), props.get("udid")
        if any(isinstance(v,str) and v.casefold()==selected.casefold() for v in (core,udid)):
            matches.append((props,core,udid))
    if len(matches) != 1:
        raise ValueError("Selected identifier must match exactly one physical device.")
    props, core, udid = matches[0]
    if not str(props.get("productType","")).startswith("iPhone"):
        raise ValueError("Refusing non-iPhone or unidentified hardware.")
    if not valid(core) or not valid(udid):
        raise ValueError("Connected iPhone lacks a CoreDevice identifier or hardware UDID; unlock/reconnect it and inspect devicectl.")
    return core, udid

if __name__ == "__main__":
    try:
        with open(sys.argv[1],encoding="utf-8") as stream:
            core, udid = resolve(json.load(stream),sys.argv[2])
        print(core)
        print(udid)
    except (ValueError, KeyError, TypeError, OSError, IndexError) as error:
        sys.exit(str(error))
