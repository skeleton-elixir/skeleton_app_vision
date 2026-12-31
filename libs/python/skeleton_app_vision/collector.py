"""Builds the inventory from the installed packages and the operating system."""

import datetime
import os
import platform
import re
import ssl
from importlib import metadata

SELF = "skeleton-app-vision"
MAX_VIA = 20  # server limit
SHA_VARS = ("SKELETON_APP_VISION_GIT_SHA", "GIT_SHA", "SOURCE_COMMIT", "GITHUB_SHA", "COMMIT_SHA")

_NAME = re.compile(r"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)")


def normalize(name):
    """PEP 503: `Flask_SQLAlchemy` and `flask-sqlalchemy` are the same package."""
    return re.sub(r"[-_.]+", "-", name).lower()


def installed():
    """`{name: (version, [requirement names])}` of every installed distribution."""
    packages = {}
    for dist in metadata.distributions():
        name = dist.metadata["Name"]
        if not name or not dist.version:
            continue
        requires = []
        for line in dist.requires or []:
            # Optional extras are only there if someone else asked for them.
            if re.search(r";.*\bextra\s*==", line):
                continue
            match = _NAME.match(line)
            if match:
                requires.append(normalize(match.group(1)))
        # The first one found on sys.path is the one Python imports.
        packages.setdefault(normalize(name), (dist.version, requires))
    return packages


def components(packages):
    """A package nothing else requires is direct; the others carry the path that brought them in."""
    required = {dep for name, (_, deps) in packages.items() for dep in deps if dep != name}
    paths = {name: [] for name in sorted(packages) if name not in required}
    frontier = list(paths)
    while frontier:
        following = []
        for parent in frontier:
            for child in packages[parent][1]:
                if child in packages and child not in paths:
                    paths[child] = paths[parent] + [parent]
                    following.append(child)
        frontier = following

    return [
        {
            "ecosystem": "pypi",
            "name": name,
            "version": version,
            "direct": name not in required,
            "via": paths.get(name, [])[:MAX_VIA],
        }
        for name, (version, _) in sorted(packages.items())
        if name != SELF
    ]


def _fields(block):
    """`Key: value` (dpkg) and `K:value` (apk)."""
    fields = {}
    for line in block.split("\n"):
        key, separator, value = line.partition(":")
        if separator:
            fields[key] = value.strip()
    return fields


def _dpkg(fields):
    if not {"Package", "Version", "Status"} <= fields.keys() or not fields["Status"].endswith(" installed"):
        return None
    # Advisories are per source package: "Source: openssl (3.0.11-1)".
    match = re.match(r"^(\S+)(?:\s+\((.+)\))?$", fields.get("Source", fields["Package"]))
    if not match:
        return fields["Package"], fields["Version"]
    return match.group(1), match.group(2) or fields["Version"]


def _apk(fields):
    if "P" not in fields or "V" not in fields:
        return None
    return fields.get("o", fields["P"]), fields["V"]


def os_packages(dpkg="/var/lib/dpkg/status", apk="/lib/apk/db/installed"):
    """Reads the package manager database (runs nothing). Outside Linux, an empty list."""
    for path, ecosystem, parse in ((dpkg, "deb", _dpkg), (apk, "apk", _apk)):
        if not os.path.exists(path):
            continue
        try:
            with open(path, encoding="utf-8", errors="replace") as file:
                content = file.read()
        except OSError:
            return []
        found = {parse(_fields(block)) for block in content.split("\n\n") if block.strip()}
        return [
            {"ecosystem": ecosystem, "name": name, "version": version, "direct": False, "via": []}
            for name, version in sorted(found - {None})
        ]
    return []


def os_info(path="/etc/os-release"):
    fields = {}
    try:
        with open(path, encoding="utf-8") as file:
            for line in file:
                key, separator, value = line.strip().partition("=")
                if separator:
                    fields[key] = value.strip('"')
    except OSError:
        pass
    system = {"Darwin": "macOS"}.get(platform.system(), platform.system() or "unknown")
    return {
        "name": fields.get("PRETTY_NAME") or system,
        "release": fields.get("VERSION_CODENAME") or fields.get("VERSION_ID"),
        "kernel": platform.release(),
        "id": fields.get("ID"),
        "version_id": fields.get("VERSION_ID"),
    }


def git_sha():
    for name in SHA_VARS:
        value = os.environ.get(name, "").strip()
        if value:
            return value
    return None


def collect(environment=None):
    """The complete inventory, ready for JSON."""
    openssl = re.search(r"\d+\.\d+\.\d+", ssl.OPENSSL_VERSION)
    system = (
        [{"ecosystem": "system", "name": "openssl", "version": openssl.group(0), "direct": False, "via": []}]
        if openssl
        else []
    )
    inventory = {
        "environment": environment or os.environ.get("SKELETON_APP_VISION_ENV") or "production",
        "started_at": datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat(),
        "lib": {"name": "skeleton-app-vision (python)", "version": "0.1.0"},
        "os": os_info(),
        "runtime": [{"name": "Python", "version": platform.python_version()}],
        "components": components(installed()) + system + os_packages(),
    }
    sha = git_sha()
    if sha:
        inventory["git_sha"] = sha
    return inventory
