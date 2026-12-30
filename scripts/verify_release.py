"""Verify an already signed Lite release offline. Never signs, uploads, or installs."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import urlsplit


# Public certificate fingerprint, not an APK hash. Verified against Lite v2.0.1.
CERT = "04a5c995c16be76caa92ee14f7646107d98a0d902f0fae967212188f294dd390"
PACKAGE = "top.nyqking.tronclasslite"


def require(condition, message):
    if not condition:
        raise ValueError(message)


VERSION = re.compile(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)")
PREVIEW = re.compile(rf"({VERSION.pattern})-preview\.([1-9][0-9]*)")


def semver(value):
    require(VERSION.fullmatch(value), "expected an unprefixed x.y.z version")
    return tuple(map(int, value.split(".")))


def release_version(name, code):
    require(type(code) is int and 0 < code <= 2_100_000_000, "invalid versionCode")
    preview = PREVIEW.fullmatch(name)
    if preview:
        require(int(preview[2]) == code and code < 2_100_000_000, "preview must embed versionCode and leave room for stable")
        return semver(preview[1]), True
    return semver(name), False


def verify(manifest, directory, tools, previous):
    version = manifest["versionName"]
    code = manifest["versionCode"]
    base, preview = release_version(version, code)
    if preview:
        require(manifest.get("applicationId") == PACKAGE and manifest.get("prerelease") is True and
                manifest["force"] is False, "preview must be an optional update of the original app")
    else:
        require(manifest.get("prerelease", False) is False, "stable cannot be a prerelease")
    if previous is not None:
        prior, was_preview = release_version(previous["versionName"], previous["versionCode"])
        require(code > previous["versionCode"], "versionCode must increase")
        require(base > prior or (was_preview and base == prior),
                "versionName must increase for GitHub Releases clients")
    datetime.date.fromisoformat(manifest["publishedAt"])
    require(type(manifest["force"]) is bool, "force must be boolean")
    filename = f"TronClass-Lite-{version}.apk"
    url = urlsplit(manifest["downloadUrl"])
    require(url.scheme == "https" and url.hostname and url.username is None and
            url.port != 0 and not any(c.isspace() for c in manifest["downloadUrl"]) and
            url.path.endswith("/" + filename), "expected an HTTPS URL for " + filename)
    apk = directory / filename
    require(0 < apk.stat().st_size <= 128 * 1024 * 1024, "unexpected APK size")
    require(hashlib.sha256(apk.read_bytes()).hexdigest() == manifest["sha256"], "APK SHA-256 mismatch")
    apksigner = tools / ("apksigner.bat" if os.name == "nt" else "apksigner")
    signing = subprocess.check_output(
        [apksigner, "verify", "--verbose", "--print-certs", apk], text=True
    )
    for scheme in ("v2", "v3"):
        require(re.search(rf"^Verified using {scheme} scheme .*: true$", signing, re.M),
                f"missing {scheme} signature")
    fingerprints = re.findall(r"^.*(?:Signer|signer)[^:]*:?\s*certificate SHA-256 digest: (\w+)$", signing, re.M)
    require(fingerprints == [CERT], "not signed with the Lite release certificate")
    # aapt2 emits UTF-8 application labels independently of the Windows console code page.
    badging = subprocess.check_output([tools / "aapt2", "dump", "badging", apk], encoding="utf-8")
    require(badging.startswith(f"package: name='{PACKAGE}' versionCode='{code}' versionName='{version}'"),
            "manifest and APK package/version mismatch")
    require("application-debuggable" not in badging.splitlines(), "debuggable package")
    require("native-code: 'arm64-v8a'" in badging.splitlines(), "unexpected ABI")
    print(f"Verified {filename} ({code}), SHA-256 {manifest['sha256']}, Lite v2/v3 signature")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("directory", type=Path, help="directory containing the versioned Lite APK")
    parser.add_argument("--previous", type=Path, help="previous published manifest during release preparation")
    parser.add_argument("--tools", type=Path, default=Path(os.environ.get("ANDROID_HOME", "")) /
                        "build-tools" / "37.0.0")
    args = parser.parse_args()
    verify(json.loads(args.manifest.read_text(encoding="utf-8")), args.directory, args.tools,
           json.loads(args.previous.read_text(encoding="utf-8")) if args.previous else None)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Release check failed: {exc}")
