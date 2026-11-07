#!/usr/bin/env python3
"""Launch one frozen upstream REPL runtime. stdout is reserved for MCP."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import uuid


class BootstrapFailure(RuntimeError):
    pass


def digest(path):
    with Path(path).open("rb") as handle:
        value = hashlib.sha256()
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            value.update(chunk)
        return value.hexdigest()


def absolute(value):
    if (
        not isinstance(value, str)
        or not value
        or "\0" in value
        or not Path(value).is_absolute()
    ):
        raise BootstrapFailure("Expected an absolute path")
    return Path(value)


def private_profile(path, *, with_digest=False):
    path = absolute(str(path))
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "rb") as stream:
            metadata = os.fstat(stream.fileno())
            if (
                not stat.S_ISREG(metadata.st_mode)
                or metadata.st_uid != os.getuid()
                or metadata.st_mode & 0o077
                or not 0 < metadata.st_size <= 16 * 1024 * 1024
            ):
                raise BootstrapFailure("Expected an owned private profile")
            raw = stream.read(16 * 1024 * 1024 + 1)
            if len(raw) > 16 * 1024 * 1024:
                raise BootstrapFailure("Profile limit exceeded")
    except OSError as error:
        raise BootstrapFailure("Private profile unavailable") from error
    value = json.loads(raw)
    if (
        not isinstance(value, dict)
        or value.get("version") != 1
        or value.get("provider") != "upstream"
    ):
        raise BootstrapFailure("Unsupported profile")
    return (value, hashlib.sha256(raw).hexdigest()) if with_digest else value


# Fail closed before launching *any* Node evaluator or native action.
# A Developer ID CuaDriver from /Applications is NOT the maintained fork.
FORK_DRIVER = "/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local"
FORK_BUNDLE_ID = "com.trycua.driver.local"
FORK_REPOSITORY = "https://github.com/Veer376/cua"


def verify_fork_driver(path):
    path = absolute(str(path))
    if str(path) != FORK_DRIVER or path.is_symlink():
        raise BootstrapFailure("Only the Veer376/cua signed local driver is supported")
    bundle = path.parent.parent.parent
    try:
        for command in (
            ["/usr/bin/codesign", "--verify", "--deep", "--strict", str(bundle)],
            [str(path), "list-tools"],
        ):
            checked = subprocess.run(
                command, capture_output=True, text=True, timeout=12, check=False
            )
            if checked.returncode != 0:
                raise BootstrapFailure("Fork driver signature or tool roster failed")
            if command[1] == "list-tools" and not re.search(
                r"(?m)^select_text:\s", checked.stdout
            ):
                raise BootstrapFailure("Fork driver does not advertise select_text")
        details = subprocess.run(
            ["/usr/bin/codesign", "-dv", "--verbose=2", str(bundle)],
            capture_output=True,
            text=True,
            timeout=8,
            check=False,
        )
        if (
            details.returncode != 0
            or f"Identifier={FORK_BUNDLE_ID}" not in details.stderr.splitlines()
        ):
            raise BootstrapFailure("Wrong native driver bundle identity")
    except (OSError, subprocess.TimeoutExpired) as error:
        raise BootstrapFailure("Fork driver verification unavailable") from error


def validate(profile):
    # Capture checkpoints are metadata-only and opt-in per private profile;
    # a string or inherited environment value is not authority to enable one.
    if "diagnosticCheckpoint" in profile and type(profile["diagnosticCheckpoint"]) is not bool:
        raise BootstrapFailure("Invalid diagnostic checkpoint setting")
    runtime = absolute(profile["runtime"])
    metadata = runtime.lstat()
    if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid():
        raise BootstrapFailure("Invalid runtime ownership")
    files = profile["files"]
    if not isinstance(files, dict) or not files or "dist/server.js" not in files:
        raise BootstrapFailure("Missing runtime inventory")
    for relative, expected in files.items():
        child = Path(relative)
        if (
            not relative
            or child.is_absolute()
            or ".." in child.parts
            or not re.fullmatch("[0-9a-f]{64}", expected)
        ):
            raise BootstrapFailure("Invalid runtime inventory")
        path = runtime / child
        if path.is_symlink() or not path.is_file() or digest(path) != expected:
            raise BootstrapFailure("Runtime integrity mismatch")
    for key in ("node", "driver"):
        path = absolute(profile[key])
        if (
            not path.is_file()
            or not os.access(path, os.X_OK)
            or digest(path) != profile[key + "SHA256"]
        ):
            raise BootstrapFailure("Executable integrity mismatch")
    if (
        profile.get("driverRepository") != FORK_REPOSITORY
        or profile.get("driverBundleID") != FORK_BUNDLE_ID
    ):
        raise BootstrapFailure("Runtime profile is not pinned to Veer376/cua")
    verify_fork_driver(profile["driver"])
    for key in ("home", "desktopLease"):
        absolute(profile[key])
    selected = profile["selectedApps"]
    if not isinstance(selected, list) or not all(
        isinstance(item, str) and re.fullmatch("[A-Za-z0-9_.-]+", item)
        for item in selected
    ):
        raise BootstrapFailure("Invalid application scope")
    if "upstreamSocket" in profile:
        absolute(profile["upstreamSocket"])
    if any(
        key in profile
        for key in (
            "chromeExecutable",
            "chromeTokenFile",
            "chromeProfileDirName",
            "browserMode",
            "browserPairingRoot",
            "openclaw",
            "openclawTrial",
        )
    ):
        raise BootstrapFailure(
            "Browser configuration is not accepted by native-only releases"
        )
    if "configurationGeneration" in profile:
        try:
            uuid.UUID(profile["configurationGeneration"])
        except (ValueError, TypeError, AttributeError):
            raise BootstrapFailure("Invalid configuration generation")
    return runtime


def boot_identity():
    return str(
        uuid.UUID(
            subprocess.check_output(
                ["/usr/sbin/sysctl", "-n", "kern.bootsessionuuid"], text=True
            ).strip()
        )
    )


def environment(profile, inherited, boot):
    # This allowlist excludes every legacy helper credential, authorization and
    # connection variable. Host policy and its inherited FD remain independent.
    env = {
        key: value
        for key, value in inherited.items()
        if key in ("HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG")
    }
    for key, default in (
        ("COMPANION_CUA_FOREGROUND", "deny"),
        ("COMPANION_CUA_COORDINATES", "deny"),
    ):
        value = inherited.get(key, default)
        if value not in ("allow", "deny"):
            raise BootstrapFailure("Invalid host input policy")
        env[key] = value
    if "COMPANION_CUA_HOST_FD" in inherited:
        fd = inherited["COMPANION_CUA_HOST_FD"]
        if not fd.isdecimal() or not 3 <= int(fd) <= 1024:
            raise BootstrapFailure("Invalid host descriptor")
        os.fstat(int(fd))
        os.set_inheritable(int(fd), True)
        env["COMPANION_CUA_HOST_FD"] = fd
    env.update(
        COMPANION_CUA_NATIVE_PROVIDER="upstream",
        COMPANION_CUA_RELEASE=profile["release"],
        COMPANION_CUA_UPSTREAM_EXECUTABLE=profile["driver"],
        COMPANION_CUA_HOME=profile["home"],
        COMPANION_CUA_DESKTOP_LEASE=profile["desktopLease"],
        COMPANION_CUA_BOOT_SESSION_UUID=str(uuid.UUID(boot)),
        COMPANION_CUA_SELECTED_APPS=json.dumps(profile["selectedApps"]),
        DO_NOT_TRACK="1",
        CUA_DRIVER_RS_TELEMETRY_ENABLED="0",
        CUA_DRIVER_RS_UPDATE_CHECK="false",
    )
    if profile.get("diagnosticCheckpoint") is True:
        env["COMPANION_CUA_DIAGNOSTIC_CHECKPOINT"] = "1"
    if "upstreamSocket" in profile:
        env["COMPANION_CUA_UPSTREAM_SOCKET"] = profile["upstreamSocket"]
    # Explicit in-app Browser settings are the only source of pairing
    # authority. No browser token or executable path is accepted from a
    # release profile, and nothing secret is written back to connection.json.
    mode = inherited.get("COMPANION_OFFICIAL_PLAYWRIGHT_MODE")
    profile_name = inherited.get("COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME")
    token = inherited.get("COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN")
    if mode is not None or profile_name is not None or token is not None:
        invalid_token = token is not None and (
            not isinstance(token, str) or not token
            or len(token.encode("utf-8")) > 512
            or any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in token)
        )
        if mode != "extension" or profile_name != "Default" or invalid_token:
            raise BootstrapFailure("Invalid Playwright extension pairing configuration")
        relative = "node_modules/@playwright/mcp/cli.js"
        cli = Path(profile["runtime"]) / relative
        if relative not in profile["files"] or not cli.is_file():
            raise BootstrapFailure("Pinned Playwright MCP is missing from this release")
        env["COMPANION_OFFICIAL_PLAYWRIGHT_CLI"] = str(cli)
        env["COMPANION_OFFICIAL_PLAYWRIGHT_MODE"] = "extension"
        env["COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME"] = profile_name
        # No token means the official extension must show its user-controlled
        # "Allow & select" tab-approval dialog. Never invent a token.
        if token is not None:
            env["COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN"] = token
    return env


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--profile", required=True)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    profile, profile_hash = private_profile(args.profile, with_digest=True)
    runtime = validate(profile)
    if args.check:
        print(
            json.dumps(
                {
                    "provider": "upstream",
                    "release": profile["release"],
                    "integrity": "verified",
                    "selectedApps": profile["selectedApps"],
                    "browserConfigured": "chromeExecutable" in profile
                    or profile.get("browserMode") in ("paired", "openclaw-api"),
                }
            )
        )
        return
    env = environment(profile, os.environ, boot_identity())
    env.update(
        COMPANION_CUA_CONNECTION_PROFILE=str(absolute(args.profile)),
        COMPANION_CUA_CONNECTION_PROFILE_SHA256=profile_hash,
    )
    os.execve(profile["node"], [profile["node"], str(runtime / "dist/server.js")], env)


def report():
    issue = dict(
        code="bootstrap_failure",
        phase="bootstrap",
        delivery="not_dispatched",
        cleanup="not_required",
        recovery="repair_configuration",
        correlationID=str(uuid.uuid4()),
    )
    fd = os.environ.get("COMPANION_CUA_HOST_FD", "")
    if fd.isdecimal() and 3 <= int(fd) <= 1024:
        try:
            os.write(
                int(fd),
                (
                    json.dumps(
                        {"event": "startup_failed", "protocol": 1, "error": issue}
                    )
                    + "\n"
                ).encode(),
            )
        except OSError:
            pass
    print(json.dumps({"computerUseError": issue}), file=sys.stderr)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        report()
        sys.exit(1)
