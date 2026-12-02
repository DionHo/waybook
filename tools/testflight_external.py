#!/usr/bin/env python3
"""Gives an uploaded build to the external TestFlight testers: waits until App Store Connect
has processed it, sets "What to test", adds it to the external group and submits it for
TestFlight App Review. The first build of a version is reviewed (usually within a day);
later builds of the same version often pass straight away.

Environment: APPSTORE_KEY_ID, APPSTORE_ISSUER_ID, APPSTORE_PRIVATE_KEY (as for
asc_status.py); optional BUILD_NUMBER (the upload's CFBundleVersion, else the newest build), APP_BUNDLE_ID,
TESTFLIGHT_GROUP (the external group's name, needed only when there are several) and
WHAT_TO_TEST. Needs `pip install pyjwt cryptography`.

The repository and its Actions logs are public: only states and counts are printed, never
names, email addresses or the test information itself.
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

API = "https://api.appstoreconnect.apple.com/v1"
BUNDLE_ID = os.environ.get("APP_BUNDLE_ID") or "io.github.dionho.waybook"
WAIT_MINUTES = 60
SETUP = "App Store Connect › Waybook › TestFlight (docs/DEPLOYMENT.md, \"Externe Tester\")"


class ApiError(Exception):
    def __init__(self, status, text):
        super().__init__(f"HTTP {status}: {text}")
        self.status = status


def fail(message):
    print("::error::" + message)
    sys.exit(1)


def token():
    key = os.environ["APPSTORE_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key = base64.b64decode(key).decode()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["APPSTORE_ISSUER_ID"], "iat": now, "exp": now + 600,
                       "aud": "appstoreconnect-v1"}, key, algorithm="ES256",
                      headers={"kid": os.environ["APPSTORE_KEY_ID"], "typ": "JWT"})


def call(method, path, params=None, body=None):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise ApiError(e.code, describe(e.read())) from None


def describe(raw):
    """Apple's error codes and titles; details only name fields, not their values."""
    try:
        errors = json.loads(raw).get("errors", [])
    except ValueError:
        return raw[:200].decode(errors="replace")
    return "; ".join(f"{e.get('code', '?')}: {e.get('title', '')} {e.get('detail', '')}".strip() for e in errors)


def find_app():
    apps = [a for a in call("GET", "/apps", {"filter[bundleId]": BUNDLE_ID})["data"]
            if a["attributes"].get("bundleId") == BUNDLE_ID]
    if not apps:
        fail(f"No App Store Connect app record for {BUNDLE_ID}.")
    return apps[0]["id"]


def check_test_information(app):
    """External testing needs a beta description, a feedback address and a review contact.
    Returns the languages of the test information, for "What to test"."""
    locs = call("GET", f"/apps/{app}/betaAppLocalizations", {"limit": "50"})["data"]
    filled = [l for l in locs if (l["attributes"].get("description") or "").strip()
              and (l["attributes"].get("feedbackEmail") or "").strip()]
    try:
        detail = call("GET", f"/apps/{app}/betaAppReviewDetail")["data"]["attributes"]
    except ApiError as e:
        # Not silently "empty": a refused read would look like missing contact details.
        fail(f"Could not read the Beta App Review details ({e}).")
    print(f"test information: {len(locs)} language(s), {len(filled)} with description and feedback email")
    missing = [] if filled else ["Beta App Description", "Feedback Email"]
    for field, label in [("contactFirstName", "contact first name"), ("contactLastName", "contact last name"),
                         ("contactPhone", "contact phone"), ("contactEmail", "contact email")]:
        if not (detail.get(field) or "").strip():
            missing.append(label)
    if missing:
        fail("Test Information is incomplete (" + ", ".join(missing) + "). Fill it in once under "
             + SETUP + " and run again; the build itself is uploaded and can also be added by hand.")
    print("test information: complete")
    return [l["attributes"]["locale"] for l in locs]


def external_group(app):
    groups = call("GET", f"/apps/{app}/betaGroups", {"limit": "200", "fields[betaGroups]": "name,isInternalGroup"})["data"]
    external = [g for g in groups if not g["attributes"].get("isInternalGroup")]
    wanted = (os.environ.get("TESTFLIGHT_GROUP") or "").strip().lower()
    if wanted:
        external = [g for g in external if (g["attributes"].get("name") or "").strip().lower() == wanted]
        if not external:
            fail("No external TestFlight group has the name in the repository variable TESTFLIGHT_GROUP.")
    if not external:
        fail("There is no external TestFlight group yet: create one under " + SETUP + ".")
    if len(external) > 1:
        fail(f"{len(external)} external groups: set the repository variable TESTFLIGHT_GROUP to the name of the one to use.")
    testers = call("GET", f"/betaGroups/{external[0]['id']}/relationships/betaTesters", {"limit": "200"})["data"]
    print(f"external group: found, {len(testers)} tester(s)")
    return external[0]["id"]


def newest_build(app):
    data = call("GET", "/builds", {"filter[app]": app, "sort": "-uploadedDate", "limit": "1",
                                   "fields[builds]": "version"})["data"]
    if not data:
        fail("The app has no builds yet.")
    return data[0]["attributes"]["version"]


def wait_for_build(app, number):
    deadline = time.time() + WAIT_MINUTES * 60
    last = None
    while True:
        data = call("GET", "/builds", {"filter[app]": app, "filter[version]": number,
                                       "fields[builds]": "processingState,version", "limit": "5"})["data"]
        state = data[0]["attributes"].get("processingState") if data else "not visible yet"
        if state != last:
            print(f"build {number}: {state}", flush=True)
            last = state
        if state == "VALID":
            return data[0]["id"]
        if state in ("FAILED", "INVALID"):
            fail(f"App Store Connect could not process build {number} ({state}); Apple's mail to the account says why.")
        if time.time() > deadline:
            fail(f"Build {number} is still not processed after {WAIT_MINUTES} minutes. Add it to the external "
                 "group by hand once it is (TestFlight › the build › Groups).")
        time.sleep(60)


def set_what_to_test(build, locales):
    text = (os.environ.get("WHAT_TO_TEST") or "").strip()[:4000]
    if not text or not locales:
        return
    existing = {l["attributes"]["locale"]: l["id"]
                for l in call("GET", f"/builds/{build}/betaBuildLocalizations", {"limit": "50"})["data"]}
    for locale in locales:
        if locale in existing:
            call("PATCH", f"/betaBuildLocalizations/{existing[locale]}",
                 body={"data": {"type": "betaBuildLocalizations", "id": existing[locale],
                                "attributes": {"whatsNew": text}}})
        else:
            call("POST", "/betaBuildLocalizations",
                 body={"data": {"type": "betaBuildLocalizations", "attributes": {"locale": locale, "whatsNew": text},
                                "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
    print(f"what to test: set in {len(locales)} language(s)")


def add_to_group(group, build):
    try:
        call("POST", f"/betaGroups/{group}/relationships/builds", body={"data": [{"type": "builds", "id": build}]})
    except ApiError as e:
        if e.status != 409:
            raise
    print("added to the external group")


def submit_for_review(build):
    # Right after processing the external state can still be settling.
    for _ in range(20):
        state = call("GET", f"/builds/{build}/buildBetaDetail")["data"]["attributes"].get("externalBuildState")
        if state == "READY_FOR_BETA_SUBMISSION":
            try:
                call("POST", "/betaAppReviewSubmissions",
                     body={"data": {"type": "betaAppReviewSubmissions",
                                    "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
            except ApiError as e:
                if "ANOTHER_BUILD_IN_REVIEW" not in str(e):
                    raise
                fail("Another build of this version is still in TestFlight review, and Apple takes the next one "
                     "only after it. This build is in the external group already; hand it over again (or "
                     "\"Re-run failed jobs\") once Apple has approved the other.")
            print("submitted for TestFlight App Review: the external testers get it once Apple approves it")
            return
        if state in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW", "BETA_APPROVED", "READY_FOR_BETA_TESTING",
                     "IN_BETA_TESTING"):
            print(f"TestFlight review: {state}")
            return
        if state == "MISSING_EXPORT_COMPLIANCE":
            fail("The build has no export compliance answer (ITSAppUsesNonExemptEncryption in project.yml).")
        if state in ("BETA_REJECTED", "EXPIRED", "PROCESSING_EXCEPTION"):
            fail(f"The build can't go to external testers: {state}.")
        time.sleep(30)
    fail(f"The build did not become ready for TestFlight review (last state: {state}).")


def main():
    number = (os.environ.get("BUILD_NUMBER") or "").strip()
    try:
        app = find_app()
        locales = check_test_information(app)
        group = external_group(app)
        if not number:
            number = newest_build(app)
            print(f"newest build: {number}")
        build = wait_for_build(app, number)
        set_what_to_test(build, locales)
        add_to_group(group, build)
        submit_for_review(build)
    except ApiError as e:
        fail(f"App Store Connect refused a request: {e}")


if __name__ == "__main__":
    main()
