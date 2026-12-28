"""Leaves Firebase's native code out of iPhone builds. Run on the cloud Mac
only, after `flutter pub get`: it edits that machine's package cache.

Firebase 13 and google_sign_in 6 need different versions of the same Apple
library, so they can't be built together. Ledgerly doesn't use Firebase on
iOS (it's only for shared budgets, which are off), so its iOS part is dropped.
"""
import json
import pathlib
import re
import urllib.parse
import urllib.request

config = json.loads(pathlib.Path(".dart_tool/package_config.json").read_text())
for package in config["packages"]:
    if package["name"] not in ("firebase_core", "firebase_auth", "cloud_firestore"):
        continue
    path = urllib.request.url2pathname(urllib.parse.urlparse(package["rootUri"]).path)
    pubspec = pathlib.Path(path) / "pubspec.yaml"
    text, count = re.subn(r"(?m)^      ios:\n(?:        .*\n)+", "", pubspec.read_text())
    if count != 1:
        raise SystemExit(f"No iOS section found in {pubspec}")
    pubspec.write_text(text)
    print("iOS part dropped:", package["name"])
