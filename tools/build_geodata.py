#!/usr/bin/env python3
"""Builds the offline geodata the phone uses for transport and place names.

    WaybookPhone/Resources/Geodata/rail.bin       railway lines as grid cells (~55 x 52 m)
    WaybookPhone/Resources/Geodata/stations.bin   railway stations and halts
    WaybookPhone/Resources/Geodata/airports.bin   airports with scheduled service
    WaybookPhone/Resources/Geodata/towns.bin      towns for "near Peine"
    WaybookPhone/Resources/Geodata/ATTRIBUTION.txt

Everything is looked up on the phone; no position ever leaves it (SPEC section 3). Sources:
OpenStreetMap (ODbL) from Geofabrik's Germany extract, filtered with osmium (Overpass is
the slower fallback: --rail-source overpass), OurAirports (public domain), GeoNames (CC BY 4.0).
Run by .github/workflows/geodata.yml (the development container can't reach these hosts):
    python3 tools/build_geodata.py [--only rail,airports,towns] [--rail-source geofabrik|overpass]
"rail" builds rail.bin and stations.bin together.
Formats are read by WaybookKit/Sources/WaybookKit/Geodata.swift.
"""
import argparse
import csv
import os
import subprocess
import io
import json
import math
import struct
import sys
import time
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

OUT = Path("WaybookPhone/Resources/Geodata")

# Grid for rail cells: ~55 m north-south, ~52 m east-west at 51° N.
LAT_STEP = 0.0005
LON_STEP = 0.00075
LAT_OFFSET = 200_000
LON_OFFSET = 500_000

RAIL_REGIONS = ["DE-BW", "DE-BY", "DE-BE", "DE-BB", "DE-HB", "DE-HH", "DE-HE", "DE-MV",
                "DE-NI", "DE-NW", "DE-RP", "DE-SL", "DE-SN", "DE-ST", "DE-SH", "DE-TH"]
STATION_COUNTRIES = ["DE"]
# Towns with at least 1000 inhabitants here; elsewhere only bigger ones.
TOWN_COUNTRIES = {"DE", "AT", "CH", "NL", "BE", "LU", "DK", "PL", "CZ", "FR", "IT"}
OVERPASS = ["https://overpass-api.de/api/interpreter",
            "https://overpass.kumi.systems/api/interpreter",
            "https://overpass.private.coffee/api/interpreter"]
UA = {"User-Agent": "waybook-geodata-builder (offline data for an iOS app)"}
GEOFABRIK = "https://download.geofabrik.de/europe/germany-latest.osm.pbf"
RAIL_TYPES = {"rail", "light_rail", "subway", "narrow_gauge"}


def fetch(url, data=None, timeout=900):
    req = urllib.request.Request(url, data=data, headers=UA)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def overpass(query):
    body = urllib.parse.urlencode({"data": query}).encode()
    last = None
    for attempt in range(6):
        server = OVERPASS[attempt % len(OVERPASS)]
        try:
            return json.loads(fetch(server, body))
        except Exception as e:  # rate limits and timeouts are common; try the next server
            last = e
            print(f"  {server}: {e}; retrying", file=sys.stderr)
            time.sleep(20 * (attempt + 1))
    raise RuntimeError(f"Overpass failed: {last}")


def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def cell_key(lat, lon):
    ilat = math.floor(lat / LAT_STEP) + LAT_OFFSET
    ilon = math.floor(lon / LON_STEP) + LON_OFFSET
    return (ilat << 21) | ilon


def haversine(a, b):
    lat1, lon1 = map(math.radians, a)
    lat2, lon2 = map(math.radians, b)
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2
    return 2 * 6371000 * math.asin(math.sqrt(h))


def add_line(cells, pts):
    for a, b in zip(pts, pts[1:]):
        n = max(1, math.ceil(haversine(a, b) / 20))
        for i in range(n + 1):
            t = i / n
            cells.add(cell_key(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))


def write_rail(cells, ways):
    keys = sorted(cells)
    out = bytearray(b"WBRG")
    out += struct.pack("<BddII", 1, LAT_STEP, LON_STEP, len(keys), 0)
    prev = 0
    for k in keys:
        out += varint(k - prev)
        prev = k
    (OUT / "rail.bin").write_bytes(out)
    print(f"rail: {ways} ways, {len(keys)} cells, {len(out)} bytes", file=sys.stderr)


def build_rail_geofabrik():
    """Download the Germany extract once, keep railway ways and stations, read them as
    GeoJSON lines. Much faster and steadier than 16 Overpass queries."""
    tmp = Path(os.environ.get("RUNNER_TEMP", "/tmp"))
    pbf, rail, seq = tmp / "germany.osm.pbf", tmp / "rail.osm.pbf", tmp / "rail.geojsonseq"
    if not pbf.exists():
        print("downloading the Germany extract", file=sys.stderr)
        subprocess.run(["curl", "-L", "--fail", "--retry", "3", "-sS", "-o", str(pbf), GEOFABRIK], check=True)
    subprocess.run(["osmium", "tags-filter", str(pbf), "w/railway=" + ",".join(sorted(RAIL_TYPES)),
                    "n/railway=station,halt", "-o", str(rail), "--overwrite"], check=True)
    subprocess.run(["osmium", "export", str(rail), "-f", "geojsonseq", "-o", str(seq), "--overwrite",
                    "--geometry-types=point,linestring"], check=True)
    cells, stations, ways = set(), [], 0
    with open(seq, encoding="utf-8") as f:
        for line in f:
            line = line.strip().lstrip("\x1e")
            if not line:
                continue
            feature = json.loads(line)
            props = feature.get("properties") or {}
            geom = feature.get("geometry") or {}
            if geom.get("type") == "Point":
                if props.get("railway") in ("station", "halt") and props.get("name"):
                    lon, lat = geom["coordinates"][:2]
                    stations.append((lat, lon, "DE", props["name"]))
            elif geom.get("type") == "LineString":
                # Sidings, yards and spurs aren't routes anyone rides along.
                if props.get("railway") not in RAIL_TYPES or props.get("service"):
                    continue
                ways += 1
                add_line(cells, [(c[1], c[0]) for c in geom["coordinates"]])
    write_rail(cells, ways)
    write_points("stations.bin", stations)


def build_rail():
    cells, seen = set(), set()
    for region in RAIL_REGIONS:
        print(f"rail {region}", file=sys.stderr)
        q = f"""[out:json][timeout:900];
area["ISO3166-2"="{region}"]->.a;
way["railway"~"^(rail|light_rail|subway|narrow_gauge)$"]["service"!~"."](area.a);
out geom qt;"""
        data = overpass(q)
        for el in data.get("elements", []):
            if el.get("type") != "way" or el["id"] in seen:
                continue
            seen.add(el["id"])
            add_line(cells, [(p["lat"], p["lon"]) for p in el.get("geometry", [])])
        time.sleep(5)
    write_rail(cells, len(seen))
    build_stations()


def write_points(name, points):
    """points: (lat, lon, country, label); sorted by latitude for band searches."""
    points.sort(key=lambda p: p[0])
    out = bytearray(b"WBPT")
    out += struct.pack("<BI", 1, len(points))
    for lat, lon, country, label in points:
        raw = label.encode("utf-8")[:255]
        while True:  # don't cut a UTF-8 sequence in half
            try:
                raw.decode("utf-8")
                break
            except UnicodeDecodeError:
                raw = raw[:-1]
        cc = (country or "--").encode("ascii", "replace")[:2].ljust(2, b"-")
        out += struct.pack("<ii", round(lat * 1e6), round(lon * 1e6)) + cc + bytes([len(raw)]) + raw
    (OUT / name).write_bytes(out)
    print(f"{name}: {len(points)} points, {len(out)} bytes", file=sys.stderr)


def build_stations():
    points = []
    for cc in STATION_COUNTRIES:
        q = f"""[out:json][timeout:900];
area["ISO3166-1"="{cc}"][admin_level=2]->.a;
node["railway"~"^(station|halt)$"](area.a);
out qt;"""
        for el in overpass(q).get("elements", []):
            name = el.get("tags", {}).get("name")
            if name:
                points.append((el["lat"], el["lon"], cc, name))
    write_points("stations.bin", points)


def build_airports():
    raw = fetch("https://raw.githubusercontent.com/davidmegginson/ourairports-data/main/airports.csv")
    points = []
    for row in csv.DictReader(io.StringIO(raw.decode("utf-8"))):
        if row["type"] not in ("large_airport", "medium_airport") or row["scheduled_service"] != "yes":
            continue
        code = row["iata_code"] or row["icao_code"] or row["ident"]
        points.append((float(row["latitude_deg"]), float(row["longitude_deg"]), row["iso_country"],
                       f"{code} {row['municipality'] or row['name']}"))
    write_points("airports.bin", points)


def build_towns():
    raw = fetch("https://download.geonames.org/export/dump/cities1000.zip")
    points = []
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        with z.open("cities1000.txt") as f:
            for line in io.TextIOWrapper(f, encoding="utf-8"):
                c = line.rstrip("\n").split("\t")
                if len(c) < 15 or c[6] != "P":
                    continue
                pop = int(c[14] or 0)
                if (c[8] in TOWN_COUNTRIES and pop >= 1000) or pop >= 15000:
                    points.append((float(c[4]), float(c[5]), c[8], c[1]))
    write_points("towns.bin", points)


ATTRIBUTION = """Railway lines and stations: © OpenStreetMap contributors, ODbL 1.0 (openstreetmap.org/copyright)
Airports: OurAirports (ourairports.com), public domain
Towns: GeoNames (geonames.org), CC BY 4.0
"""


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", default="rail,airports,towns")
    parser.add_argument("--rail-source", default="geofabrik", choices=["geofabrik", "overpass"])
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    rail = build_rail_geofabrik if args.rail_source == "geofabrik" else build_rail
    steps = {"rail": rail, "airports": build_airports, "towns": build_towns}
    for name in args.only.split(","):
        steps[name]()
    (OUT / "ATTRIBUTION.txt").write_text(ATTRIBUTION)


if __name__ == "__main__":
    main()
