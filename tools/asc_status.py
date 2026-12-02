#!/usr/bin/env python3
"""Read-only App Store Connect check: processing state of the latest builds and the app's
TestFlight groups. Prints states and counts only: the repository is public and so are its
Actions logs, so no names or email addresses.

Needs APPSTORE_KEY_ID, APPSTORE_ISSUER_ID, APPSTORE_PRIVATE_KEY in the environment and
`pip install pyjwt cryptography`.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt

BUNDLE_ID = os.environ.get("APP_BUNDLE_ID") or "io.github.dionho.waybook"
API = "https://api.appstoreconnect.apple.com"


def token():
    key = os.environ["APPSTORE_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key = base64.b64decode(key).decode()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["APPSTORE_ISSUER_ID"], "iat": now, "exp": now + 600,
                       "aud": "appstoreconnect-v1"}, key, algorithm="ES256",
                      headers={"kid": os.environ["APPSTORE_KEY_ID"], "typ": "JWT"})


def get(path, params=None, fatal=True):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + TOKEN})
    try:
        with urllib.request.urlopen(req) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code} for {path}: {e.read().decode()[:300]}")
        if fatal:
            sys.exit(1)
        return None


TOKEN = token()
apps = get("/v1/apps", {"filter[bundleId]": BUNDLE_ID})["data"]
if not apps:
    print(f"No App Store Connect app record for {BUNDLE_ID} (docs/DEPLOYMENT.md, step 3).")
    sys.exit(0)
app = apps[0]
print(f"App record: {app['attributes']['name']} ({BUNDLE_ID})")

builds = get("/v1/builds", {"filter[app]": app["id"], "sort": "-uploadedDate", "limit": "5",
                            "include": "buildBetaDetail,preReleaseVersion"})
details = {i["id"]: i["attributes"] for i in builds.get("included", []) if i["type"] == "buildBetaDetails"}
versions = {i["id"]: i["attributes"].get("version") for i in builds.get("included", []) if i["type"] == "preReleaseVersions"}
print("\nLatest builds:")
if not builds["data"]:
    print("  none yet (still being received, or the upload was rejected: check the Apple ID's mail)")
for b in builds["data"]:
    a = b["attributes"]
    rel = b.get("relationships", {})
    detail_id = (rel.get("buildBetaDetail", {}).get("data") or {}).get("id")
    pre_id = (rel.get("preReleaseVersion", {}).get("data") or {}).get("id")
    internal = details.get(detail_id, {}).get("internalBuildState", "?")
    external = details.get(detail_id, {}).get("externalBuildState", "?")
    print(f"  {versions.get(pre_id, '?')} ({a.get('version')}): processing={a.get('processingState')} "
          f"testflight-internal={internal} testflight-external={external} expired={a.get('expired')} "
          f"uploaded={a.get('uploadedDate')}")

groups = get(f"/v1/apps/{app['id']}/betaGroups", {"limit": "50"})["data"]
print("\nTestFlight groups:")
if not groups:
    print("  none: create an internal group and add yourself (docs/DEPLOYMENT.md, step 6)")
for g in groups:
    a = g["attributes"]
    testers = get(f"/v1/betaGroups/{g['id']}/relationships/betaTesters", {"limit": "200"})["data"]
    kind = "internal" if a.get("isInternalGroup") else "external"
    all_builds = a.get("hasAccessToAllBuilds")
    print(f"  {kind} group, {len(testers)} tester(s), automatic access to all builds: {all_builds}")
    # Invitation state per tester. Only these two fields are requested, so names and email
    # addresses never reach this script (or the public log).
    full = get(f"/v1/betaGroups/{g['id']}/betaTesters",
               {"limit": "200", "fields[betaTesters]": "state,inviteType"}, fatal=False)
    for t in (full or {}).get("data", []):
        ta = t.get("attributes", {})
        print(f"    tester: invitation={ta.get('inviteType', '?')} state={ta.get('state', '?')}")
        # Per-app view: the state above can be account-wide.
        usage = get(f"/v1/betaTesters/{t['id']}/apps", {"fields[apps]": "bundleId"}, fatal=False)
        if usage is not None:
            ids = [a.get("attributes", {}).get("bundleId") for a in usage.get("data", [])]
            print(f"      has access to this app: {BUNDLE_ID in ids}")

# What external testing needs (docs/DEPLOYMENT.md, 6a): only whether each field is filled.
print("\nTest Information (filled yes/no):")
locs = get(f"/v1/apps/{app['id']}/betaAppLocalizations", {"limit": "50"}, fatal=False)
if locs is None:
    print("  beta app localizations: could not be read")
else:
    if not locs["data"]:
        print("  beta app localizations: none")
    for l in locs["data"]:
        a = l["attributes"]
        print(f"  {a.get('locale')}: description={bool((a.get('description') or '').strip())} "
              f"feedback email={bool((a.get('feedbackEmail') or '').strip())} "
              f"privacy URL={bool((a.get('privacyPolicyUrl') or '').strip())}")
detail = get(f"/v1/apps/{app['id']}/betaAppReviewDetail", fatal=False)
if detail is None:
    print("  review details: could not be read")
else:
    a = detail["data"]["attributes"]
    filled = {k: bool((a.get(k) or "").strip()) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")}
    print(f"  review contact: {filled} sign-in required={a.get('demoAccountRequired')}")
