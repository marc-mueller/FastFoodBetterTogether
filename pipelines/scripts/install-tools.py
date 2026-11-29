#!/usr/bin/env python3
"""Install reviewed public distributions into a caller-owned temporary directory."""
import hashlib
import io
import platform
import sys
import tarfile
import urllib.request
from pathlib import Path

PINS = {
    "notation": ("notaryproject/notation", "1.3.2", {
        "linux_amd64": "e1a0f060308086bf8020b2d31defb7c5348f133ca0dba6a1a7820ef3cbb6dfe5",
        "linux_arm64": "34143c7b816a50104824278080a5cf12bbf855488e003f62e6acf27ed25c423c",
        "darwin_amd64": "72fade2ccb0765e2ff26b53c9ca663dd33dc4f2020b2b8493e703a9ccf6174a2",
        "darwin_arm64": "054bf6e9fb2619390dab9c74e5d6c511bde7609f3a060ee512c6aead2440c214"}),
    "oras": ("oras-project/oras", "1.3.0", {
        "linux_amd64": "6cdc692f929100feb08aa8de584d02f7bcc30ec7d88bc2adc2054d782db57c64",
        "linux_arm64": "7649738b48fde10542bcc8b0e9b460ba83936c75fb5be01ee6d4443764a14352",
        "darwin_amd64": "82c33f7da8430ea7fa7e7bdf7721be0a0d0481e5ccb2472ea438490d5e8641a9",
        "darwin_arm64": "e10c6552c02d5a7c7eaf7170d3b6f7f094b675a98a1e0edf4d4478a909447245"}),
    "trivy": ("aquasecurity/trivy", "0.76.2", {
        "Linux-64bit": "bc0fc726e017b8927a62b2d3531d7a84ee01769daf5c99ed866dced54089fdbf",
        "Linux-ARM64": "ab9d51f86e6a5fb936f605faff6b593ac51bc378fff4d3e8b9d58358b9c367c3",
        "macOS-64bit": "e08bb9ea449ecf66c6bfb03cbb8697c503ff33d35fc585c9747e3eaeb7ed4c7b",
        "macOS-ARM64": "ae7ea358326960406b703c77b2ac490190797d80b306b5b50c2a27221da0a5b8"}),
}

def install(destination, names):
    destination.mkdir(parents=True, exist_ok=True)
    system = platform.system().lower()
    machine = {"aarch64": "arm64", "arm64": "arm64", "x86_64": "amd64"}[platform.machine()]
    for name in names:
        repo, version, pins = PINS[name]
        suffix = f"{system}_{machine}"
        if name == "trivy": suffix = ("macOS" if system == "darwin" else "Linux") + ("-ARM64" if machine == "arm64" else "-64bit")
        filename = f"{name}_{version}_{suffix}.tar.gz"
        url = f"https://github.com/{repo}/releases/download/v{version}/{filename}"
        data = urllib.request.urlopen(url, timeout=60).read()
        if hashlib.sha256(data).hexdigest() != pins[suffix]: raise ValueError(f"Checksum mismatch: {filename}")
        with tarfile.open(fileobj=io.BytesIO(data)) as archive:
            binary = archive.extractfile(name)
            if binary is None: raise ValueError(f"Missing {name}")
            (destination / name).write_bytes(binary.read())
        (destination / name).chmod(0o755)
        print(f"Installed verified {name} {version}")

if __name__ == "__main__": install(Path(sys.argv[1]), sys.argv[2:] or list(PINS))
