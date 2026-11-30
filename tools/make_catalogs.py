#!/usr/bin/env python3
"""Writes the String Catalogs (German) for every target from tools/translations_de.json.

Run from the repository root after changing UI strings: python3 tools/make_catalogs.py
Keys come from tools/extract_strings.py; a key without a translation is reported and left
untranslated (English shows). Xcode can't extract strings without the IDE, hence this.
"""
import json
import subprocess
import sys
from pathlib import Path

TARGETS = {
    "WaybookPhone": ["WaybookPhone", "AppShared"],
    "WaybookWatch": ["WaybookWatch", "WatchShared", "AppShared"],
    "WaybookWatchWidgets": ["WaybookWatchWidgets", "WatchShared", "AppShared"],
}

# Info.plist strings (permission prompts) per target.
INFOPLIST = {
    "WaybookPhone": {
        "NSLocationWhenInUseUsageDescription": "Waybook merkt, wann du an deinen Arbeitsorten ankommst oder sie verlässt. Dein Standort bleibt auf diesem iPhone.",
        "NSLocationAlwaysAndWhenInUseUsageDescription": "Damit die Arbeitszeit von selbst startet und endet, muss Waybook auch bei geschlossener App merken, wann du an deinen Orten ankommst oder sie verlässt. Dein Standort bleibt auf diesem iPhone.",
        "NSMicrophoneUsageDescription": "Waybook nimmt deine diktierten Notizen auf. Die Aufnahmen bleiben auf deinen Geräten.",
        "NSSpeechRecognitionUsageDescription": "Waybook wandelt deine Diktate auf diesem iPhone in Text um. Die Sprache wird nicht an Apple gesendet.",
        "NSMotionUsageDescription": "Waybook nutzt Bewegungsdaten, um auf Dienstreisen Auto, Zug und Gehen zu unterscheiden. Sie bleiben auf diesem iPhone.",
        "NSLocalNetworkUsageDescription": "Waybook sichert auf dein NAS und tauscht das Arbeitsprotokoll mit deinem PC im eigenen Netz aus.",
        "NSCameraUsageDescription": "Waybook scannt die Codes, die der PC-Begleiter zeigt, um das Arbeitsprotokoll auszutauschen. Es werden keine Bilder gespeichert.",
        "NSCalendarsFullAccessUsageDescription": "Waybook liest die Termine der Kalender, die du auswählst, um deine Arbeitszeit zu beschreiben und Pausen aus Terminen herauszuhalten. Es liest nur, und die Termine bleiben auf deinen Geräten.",
        "NSPhotoLibraryUsageDescription": "Waybook übernimmt die Fotos und Videos eines Urlaubs in seine Präsentation. Sie werden in den Präsentationsordner auf diesem iPhone kopiert und gehen nirgendwo sonst hin.",
    },
    "WaybookWatch": {
        "NSMicrophoneUsageDescription": "Waybook nimmt deine diktierten Notizen auf. Die Aufnahmen bleiben auf deinen Geräten.",
        "NSLocationWhenInUseUsageDescription": "Mit „Ohne iPhone aufzeichnen“ zeichnet die Uhr eine grobe Strecke auf, während du arbeitest, unterwegs oder im Urlaub bist und das iPhone nicht da ist. Sie geht nur an dein iPhone.",
    },
}


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def main():
    root = Path(__file__).resolve().parent.parent
    de = json.loads((root / "tools/translations_de.json").read_text())
    missing = set()
    for target, dirs in TARGETS.items():
        out = subprocess.run([sys.executable, str(root / "tools/extract_strings.py"), *dirs],
                             cwd=root, capture_output=True, text=True, check=True).stdout
        keys = [k for k in out.split("\n") if k]
        strings = {}
        for k in keys:
            if k in de:
                strings[k] = {"localizations": {"de": unit(de[k])}}
            else:
                missing.add(k)
                strings[k] = {}
        catalog = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
        path = root / target / "Localizable.xcstrings"
        path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
        if target in INFOPLIST:
            info = {"sourceLanguage": "en", "version": "1.0",
                    "strings": {k: {"localizations": {"de": unit(v)}} for k, v in INFOPLIST[target].items()}}
            (root / target / "InfoPlist.xcstrings").write_text(
                json.dumps(info, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
        print(f"{target}: {len(keys)} strings")
    for k in sorted(missing):
        print("missing translation:", repr(k))


if __name__ == "__main__":
    main()
