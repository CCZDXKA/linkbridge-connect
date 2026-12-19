"""Build the LinkBridge Connect stable feed. Requires Python 3.11+ and cryptography.
Maintainer use only. No signing material belongs in the checkout or CI."""
# SPDX-License-Identifier: AGPL-3.0-only
import argparse
import base64
import ctypes as ct
import hashlib
import json
import os
from pathlib import Path
import re
import tomllib
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

ROOT = Path(__file__).resolve().parents[1]
PUBLIC = ROOT / "apps/codex-plus-manager/src-tauri/src/linkbridge_update/public-key.txt"
TARGETS = ("win-x64.exe", "win-arm64.exe", "mac-universal.dmg")
PRODUCT = "com.linkbridgecloud.connect/stable/v1"


def require(value, message):
    if not value:
        raise ValueError(message)


def dpapi(data, encrypt):
    """DPAPI, current user only. Never serialize or print a plaintext private key."""
    from ctypes import wintypes as w

    class Blob(ct.Structure):
        _fields_ = [("length", w.DWORD), ("data", ct.c_void_p)]

    lib = ct.WinDLL("crypt32", use_last_error=True)
    kernel = ct.WinDLL("kernel32", use_last_error=True)
    func = lib.CryptProtectData if encrypt else lib.CryptUnprotectData
    func.argtypes = [ct.POINTER(Blob)] + [ct.c_void_p] * 4 + [w.DWORD, ct.POINTER(Blob)]
    func.restype = w.BOOL
    raw = ct.create_string_buffer(data)
    src = Blob(len(data), ct.addressof(raw))
    dst = Blob()
    try:
        if not func(ct.byref(src), None, None, None, None, 1, ct.byref(dst)):
            raise ct.WinError(ct.get_last_error())
        return ct.string_at(dst.data, dst.length)
    finally:
        ct.memset(ct.addressof(raw), 0, len(data))
        if dst.data:
            ct.memset(dst.data, 0, dst.length)
            kernel.LocalFree(ct.c_void_p(dst.data))


def key_file():
    require(os.name == "nt", "Signing requires the Windows release account")
    folder = Path(os.environ["LOCALAPPDATA"]) / "LinkBridgeRelease/ConnectSigning"
    require(folder.is_dir() and folder.resolve() == folder and not folder.is_relative_to(ROOT),
            "Prepare a private local folder outside the repository")
    return folder / "stable-v1.dpapi"


def encode(value):
    return base64.b64encode(value).decode("ascii")


def load_public():
    return Ed25519PublicKey.from_public_bytes(base64.b64decode(PUBLIC.read_text().strip(), validate=True))


def initialize():
    dest = key_file()
    require(not PUBLIC.exists() and not dest.exists(), "Refusing to replace a signing identity")
    key = Ed25519PrivateKey.generate()
    sealed = dpapi(key.private_bytes_raw(), True)
    pub = key.public_key().public_bytes_raw()
    require(Ed25519PrivateKey.from_private_bytes(dpapi(sealed, False)).public_key().public_bytes_raw() == pub,
            "DPAPI round trip failed")
    with dest.open("xb") as f:
        f.write(sealed)
    with PUBLIC.open("x", encoding="ascii", newline="\n") as f:
        f.write(encode(pub) + "\n")
    load_public().verify(key.sign(b"Connect release key self-test"), b"Connect release key self-test")
    print("Created local current-user protected key. Public fingerprint:", hashlib.sha256(pub).hexdigest())


def payload(directory):
    version = tomllib.loads((ROOT / "Cargo.toml").read_text("utf8"))["workspace"]["package"]["version"]
    require(re.fullmatch(r"\d+\.\d+\.\d+", version), "Unexpected version")
    heading = "## " + version + " - "
    changes = (ROOT / "CHANGELOG.md").read_text("utf8").lstrip()
    require(changes.startswith(heading), "Missing release notes")
    notes = changes.split("\n", 1)[1].split("\n## ", 1)[0].strip()
    require(notes and len(notes.encode()) <= 4096, "Unexpected release summary")
    entries = []
    for target in TARGETS:
        name = "LinkBridge-Connect-" + version + "-" + target
        p = directory / name
        require(p.is_file() and p.resolve() == p and 0 < p.stat().st_size <= 512 * 1024**2, "Bad input file")
        with p.open("rb") as f:
            digest = hashlib.file_digest(f, "sha256").hexdigest()
        require(Path(str(p) + ".sha256").read_text("ascii").split() == [digest, name],
                "Mismatched checksum for " + name)
        entries.append(dict(name=name, size=p.stat().st_size, sha256=digest))
    return json.dumps(dict(product=PRODUCT, version=version, summary=notes, files=entries),
                      ensure_ascii=False, separators=(",", ":")).encode("utf8")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("init", "sign", "verify"))
    parser.add_argument("packages", type=Path, nargs="?")
    parser.add_argument("feed", type=Path, nargs="?")
    args = parser.parse_args()
    if args.action == "init":
        initialize()
        return
    require(args.packages and args.feed, "Supply release folder and manifest path")
    body = payload(args.packages.resolve())
    pub = load_public()
    if args.action == "sign":
        key = Ed25519PrivateKey.from_private_bytes(dpapi(key_file().read_bytes(), False))
        signature = key.sign(body)
        pub.verify(signature, body)
        with args.feed.open("x", encoding="ascii", newline="\n") as f:
            f.write(json.dumps(dict(payload=encode(body), signature=encode(signature))) + "\n")
    data = json.loads(args.feed.read_bytes())
    require(set(data) == {"payload", "signature"} and data["payload"] == encode(body), "Incorrect release")
    pub.verify(base64.b64decode(data["signature"], validate=True), body)
    print("Verified LinkBridge Connect", json.loads(body)["version"], "stable release for three targets")


if __name__ == "__main__":
    main()
