"""Package the verified ARM64 1.12.1 build with offline signing helpers."""
import hashlib
import sys
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent
apk = "BiliMusic-Widget-1.12.1-arm64-v8a.apk"
sha = "48ed97ce55b9ce17e66e592514e76b4d99faf87bf57939a2168c9188330fd8e3"
with zipfile.ZipFile(sys.argv[1]) as source:
    payload = source.read(apk)
if hashlib.sha256(payload).hexdigest() != sha:
    sys.exit("Unexpected APK checksum")
files = {
    apk: payload,
    "SHA256SUMS.txt": f"{sha}  {apk}\n".encode(),
    "LICENSE": (root.parents[1] / "LICENSE").read_bytes(),
}
for name in ("Sign-BiliMusic.cmd", "Sign-BiliMusic.ps1", "Sign-BiliMusic.command", "签名前请读.txt"):
    files[name] = (root / name).read_bytes()

with zipfile.ZipFile(sys.argv[2], "w") as kit:
    for name, content in files.items():
        info = zipfile.ZipInfo(name, (2026, 12, 27, 11, 19, 20))
        info.create_system = 3
        info.external_attr = (0o100755 if name.endswith(".command") else 0o100644) << 16
        kit.writestr(info, content)
with zipfile.ZipFile(sys.argv[2]) as kit:
    if kit.testzip() is not None or kit.read(apk) != payload:
        sys.exit("Failed to package APK")
