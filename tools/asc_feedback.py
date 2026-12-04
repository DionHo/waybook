#!/usr/bin/env python3
"""Fetches what TestFlight testers sent: crash reports they shared and feedback with
screenshots ("Send Beta Feedback"), and prints both encrypted.

The repository and its Actions logs are public, and feedback carries the tester's comment,
screenshots of their data and their device. So only counts, dates, kinds and build numbers
are printed in the clear; each item goes out as one base64 block encrypted to the RSA public
key in tools/crash_key.pem (RSA-OAEP-SHA256 wrapping an AES-256-GCM key). Whoever holds the
private half decrypts a job log with

    asc_feedback.py --decrypt private.pem out_dir < job.log

which writes each item's text (and its screenshots as JPEG) to out_dir. Replace the public
key with your own to read them yourself.

Environment: APPSTORE_KEY_ID, APPSTORE_ISSUER_ID, APPSTORE_PRIVATE_KEY (as for asc_status.py),
optional APP_BUNDLE_ID and FEEDBACK_LIMIT (newest items of each kind, default 5). Needs
`pip install pyjwt cryptography` (and pillow to shrink screenshots, optional).
"""
import base64
import io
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
BEGIN, END = "-----BEGIN WAYBOOK FEEDBACK-----", "-----END WAYBOOK FEEDBACK-----"
# Device details are kept; the tester's address isn't needed to read the feedback.
DROP = {"email"}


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


def emit(item):
    text = encrypt(json.dumps(item).encode())
    print(BEGIN)
    for k in range(0, len(text), 120):
        print(text[k:k + 120])
    print(END, flush=True)


def screenshot_urls(attrs):
    """The screenshots' download addresses, whatever shape the asset takes."""
    urls = []
    for s in attrs.get("screenshots") or []:
        if isinstance(s, str):
            urls.append(s)
        elif isinstance(s, dict):
            if s.get("url"):
                urls.append(s["url"])
            elif s.get("templateUrl"):
                urls.append(s["templateUrl"].replace("{w}", str(s.get("width") or 1200))
                            .replace("{h}", str(s.get("height") or 2600)).replace("{f}", "png"))
    return urls


def fetch_image(url):
    """JPEG, at most 1600 px high, so a screenshot stays a few hundred KB in the log."""
    with urllib.request.urlopen(url, timeout=60) as r:
        raw = r.read()
    try:
        from PIL import Image
        img = Image.open(io.BytesIO(raw)).convert("RGB")
        if img.height > 1600:
            img = img.resize((round(img.width * 1600 / img.height), 1600))
        out = io.BytesIO()
        img.save(out, "JPEG", quality=80)
        return out.getvalue()
    except Exception:
        return raw


def submissions(app, kind):
    path = f"/apps/{app}/{kind}"
    try:
        response = get(path, {"limit": "50", "include": "build"})
    except ApiError:
        response = get(path, {"limit": "50"})
    builds = {i["id"]: i["attributes"].get("version") for i in response.get("included", []) if i["type"] == "builds"}
    items = sorted(response["data"], key=lambda s: s["attributes"].get("createdDate") or "", reverse=True)
    for s in items:
        ref = ((s.get("relationships") or {}).get("build") or {}).get("data") or {}
        s["build"] = builds.get(ref.get("id"), "?")
    return items


def main():
    limit = int(os.environ.get("FEEDBACK_LIMIT") or os.environ.get("CRASH_LIMIT") or "5")
    apps = [a for a in get("/apps", {"filter[bundleId]": BUNDLE_ID})["data"]
            if a["attributes"].get("bundleId") == BUNDLE_ID]
    if not apps:
        print(f"No App Store Connect app record for {BUNDLE_ID}.")
        return
    app = apps[0]["id"]

    crashes = submissions(app, "betaFeedbackCrashSubmissions")
    print(f"crash reports shared by testers: {len(crashes)} (showing the newest {min(limit, len(crashes))})")
    for s in crashes[:limit]:
        print(f"\ncrash  {s['attributes'].get('createdDate', '?')}  build {s['build']}")
        try:
            log = get(f"/betaFeedbackCrashSubmissions/{s['id']}/crashLog")["data"]["attributes"].get("logText") or ""
        except ApiError as e:
            log = f"(crash log not available: {e})"
        emit({"kind": "crash", "build": s["build"],
              "submission": {k: v for k, v in s["attributes"].items() if k not in DROP}, "log": log})

    shots = submissions(app, "betaFeedbackScreenshotSubmissions")
    print(f"\nfeedback with screenshots: {len(shots)} (showing the newest {min(limit, len(shots))})")
    for s in shots[:limit]:
        attrs = {k: v for k, v in s["attributes"].items() if k not in DROP and k != "screenshots"}
        images, failed = [], 0
        for url in screenshot_urls(s["attributes"]):
            try:
                images.append(base64.b64encode(fetch_image(url)).decode())
            except Exception:
                failed += 1
        print(f"\nfeedback  {s['attributes'].get('createdDate', '?')}  build {s['build']}  "
              f"{len(images)} screenshot(s)" + (f", {failed} not downloadable" if failed else ""))
        emit({"kind": "feedback", "build": s["build"], "submission": attrs, "images": images})


def decrypt(private_file, out_dir):
    """Reads a job log on stdin and writes every item in it to out_dir."""
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    private = serialization.load_pem_private_key(open(private_file, "rb").read(), password=None)
    os.makedirs(out_dir, exist_ok=True)
    # Job logs prefix every line with a timestamp.
    lines = [re.sub(r"^\S+Z ", "", l.rstrip("\n")).strip() for l in sys.stdin]
    starts = [i for i, l in enumerate(lines) if l in (BEGIN, "-----BEGIN WAYBOOK CRASH-----")]
    for n, i in enumerate(starts, 1):
        j = i + 1
        while j < len(lines) and not lines[j].startswith("-----END WAYBOOK"):
            j += 1
        blob = base64.b64decode("".join(lines[i + 1:j]))
        k = int.from_bytes(blob[:2], "big")
        key = private.decrypt(blob[2:2 + k], padding.OAEP(mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))
        plain = AESGCM(key).decrypt(blob[2 + k:14 + k], blob[14 + k:], None)
        try:
            item = json.loads(plain)
        except ValueError:  # the first version's crash blocks: header JSON, blank line, log
            item = {"kind": "crash", "text": plain.decode(errors="replace")}
        base = os.path.join(out_dir, f"{n:02d}-{item.get('kind', 'item')}")
        with open(base + ".txt", "w") as f:
            if "text" in item:
                f.write(item["text"])
            else:
                f.write(json.dumps({"build": item.get("build"), "submission": item.get("submission")}, indent=1))
                f.write("\n\n" + (item.get("log") or ""))
        for m, img in enumerate(item.get("images") or [], 1):
            with open(f"{base}-{m}.jpg", "wb") as f:
                f.write(base64.b64decode(img))
        print(f"{base}.txt" + (f" + {len(item.get('images') or [])} screenshot(s)" if item.get("images") else ""))


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--decrypt":
        decrypt(sys.argv[2], sys.argv[3])
    else:
        try:
            main()
        except ApiError as e:
            print(f"::error::App Store Connect refused a request: {e}")
            sys.exit(1)
