#!/usr/bin/env python3
"""Fetches the crash reports TestFlight testers shared (App Store Connect › TestFlight ›
Crashes) and prints them encrypted.

The repository and its Actions logs are public, and a crash report carries the device, the
tester's comment and the app's state. So only counts, dates and build numbers are printed in
the clear; each report goes out as one base64 block encrypted to the RSA public key in
tools/crash_key.pem (RSA-OAEP-SHA256 wrapping an AES-256-GCM key). Whoever holds the private
half decrypts the blocks with `asc_crashes.py --decrypt private.pem < job.log`. Replace the
public key with your own to read them yourself.

Environment: APPSTORE_KEY_ID, APPSTORE_ISSUER_ID, APPSTORE_PRIVATE_KEY (as for asc_status.py),
optional APP_BUNDLE_ID and CRASH_LIMIT (newest reports, default 5). Needs
`pip install pyjwt cryptography`.
"""
import base64
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
BUNDLE_ID = os.environ.get("APP_BUNDLE_ID") or "io.github.dionho.waybook"
KEY_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "crash_key.pem")
BEGIN, END = "-----BEGIN WAYBOOK CRASH-----", "-----END WAYBOOK CRASH-----"


class ApiError(Exception):
    def __init__(self, status, text):
        super().__init__(f"HTTP {status}: {text}")
        self.status = status


def token():
    import jwt
    key = os.environ["APPSTORE_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key = base64.b64decode(key).decode()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["APPSTORE_ISSUER_ID"], "iat": now, "exp": now + 600,
                       "aud": "appstoreconnect-v1"}, key, algorithm="ES256",
                      headers={"kid": os.environ["APPSTORE_KEY_ID"], "typ": "JWT"})


def get(path, params=None):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + token()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        try:
            errors = json.loads(e.read()).get("errors", [])
            text = "; ".join(f"{x.get('code', '?')}: {x.get('title', '')}" for x in errors)
        except ValueError:
            text = "no details"
        raise ApiError(e.code, text) from None


def encrypt(payload: bytes) -> str:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    public = serialization.load_pem_public_key(open(KEY_FILE, "rb").read())
    key, nonce = AESGCM.generate_key(bit_length=256), os.urandom(12)
    wrapped = public.encrypt(key, padding.OAEP(mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))
    blob = len(wrapped).to_bytes(2, "big") + wrapped + nonce + AESGCM(key).encrypt(nonce, payload, None)
    return base64.b64encode(blob).decode()


def decrypt(private_file):
    """Reads a job log on stdin and prints every report in it."""
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    private = serialization.load_pem_private_key(open(private_file, "rb").read(), password=None)
    # Job logs prefix every line with a timestamp.
    lines = [re.sub(r"^\S+Z ", "", l.rstrip("\n")) for l in sys.stdin]
    i = 0
    while i < len(lines):
        if lines[i].strip() != BEGIN:
            i += 1
            continue
        j = i + 1
        while j < len(lines) and lines[j].strip() != END:
            j += 1
        blob = base64.b64decode("".join(l.strip() for l in lines[i + 1:j]))
        n = int.from_bytes(blob[:2], "big")
        key = private.decrypt(blob[2:2 + n], padding.OAEP(mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))
        nonce = blob[2 + n:14 + n]
        print(AESGCM(key).decrypt(nonce, blob[14 + n:], None).decode(errors="replace"))
        print("=" * 80)
        i = j + 1


def main():
    limit = int(os.environ.get("CRASH_LIMIT") or "5")
    apps = [a for a in get("/apps", {"filter[bundleId]": BUNDLE_ID})["data"]
            if a["attributes"].get("bundleId") == BUNDLE_ID]
    if not apps:
        print(f"No App Store Connect app record for {BUNDLE_ID}.")
        return
    try:
        response = get(f"/apps/{apps[0]['id']}/betaFeedbackCrashSubmissions", {"limit": "50", "include": "build"})
    except ApiError:
        response = get(f"/apps/{apps[0]['id']}/betaFeedbackCrashSubmissions", {"limit": "50"})
    builds = {i["id"]: i["attributes"].get("version") for i in response.get("included", []) if i["type"] == "builds"}
    reports = sorted(response["data"], key=lambda s: s["attributes"].get("createdDate") or "", reverse=True)
    print(f"crash reports shared by testers: {len(reports)} (showing the newest {min(limit, len(reports))})")
    for s in reports[:limit]:
        a = s["attributes"]
        build_id = ((s.get("relationships") or {}).get("build") or {}).get("data") or {}
        build = builds.get(build_id.get("id"), "?")
        print(f"\n{a.get('createdDate', '?')}  build {build}")
        try:
            log = get(f"/betaFeedbackCrashSubmissions/{s['id']}/crashLog")["data"]["attributes"].get("logText") or ""
        except ApiError as e:
            log = f"(crash log not available: {e})"
        details = {k: v for k, v in a.items() if k not in ("email",)}
        payload = json.dumps({"build": build, "submission": details}, indent=1) + "\n\n" + log
        print(BEGIN)
        text = encrypt(payload.encode())
        for k in range(0, len(text), 120):
            print(text[k:k + 120])
        print(END)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--decrypt":
        decrypt(sys.argv[2])
    else:
        try:
            main()
        except ApiError as e:
            print(f"::error::App Store Connect refused a request: {e}")
            sys.exit(1)
