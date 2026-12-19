"""Reuse the verified arm64 rhttp build while its build inputs are unchanged."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

APK_SHA256 = "6f624787df733ee7d3aa4fcbeac8843d2d500f67cad79d0ae6ffc0a9faca276a"
LIB_SHA256 = "a06d223e5b0753a32a94d5681d158de1704e82d9937cc14b12dbb7189eedc042"
INPUTS = {
    "pubspec.lock": "aae15bc60d87cd888cec0a80cbefd785ca21ceebdb09eea8b6916504d3418787",
    "rust-toolchain.toml": "0e068698d4dddc3567323a2809d579dd02a866c7d8633b613e4b53acd52ca9b8",
}
URL = "https://github.com/zklall/venera-z/releases/download/v2.7.2/venera-prime-2.7.2-arm64-v8a.apk"


def prepare():
    if os.getenv("FORK_ANDROID_ABI") != "arm64-v8a":
        return False
    for path, expected in INPUTS.items():
        if hashlib.sha256(Path(path).read_bytes()).hexdigest() != expected:
            return False
    with tempfile.TemporaryDirectory() as tmp:
        apk = Path(tmp) / "previous.apk"
        try:
            subprocess.run(["curl", "-fsSL", "--max-time", "45", "--retry", "1",
                            "-o", str(apk), URL], check=True)
        except subprocess.CalledProcessError:
            return False
        if hashlib.sha256(apk.read_bytes()).hexdigest() != APK_SHA256:
            return False
        with zipfile.ZipFile(apk) as archive:
            binary = archive.read("lib/arm64-v8a/librhttp.so")
        if hashlib.sha256(binary).hexdigest() != LIB_SHA256:
            return False
    # Apply only to this CI checkout. Leave the plugin and pub cache untouched.
    dest = Path("android/app/src/main/jniLibs/arm64-v8a/librhttp.so")
    dest.parent.mkdir(parents=True, exist_ok=True)
    with dest.open("xb") as f:
        f.write(binary)
    with Path("android/build.gradle").open("a") as f:
        f.write("""
project(':rhttp').tasks.configureEach { task ->
    if (task.name == 'cargokitCargoBuildRhttpRelease') {
        task.enabled = false
    }
}
""")
    return True


if __name__ == "__main__":
    used = prepare()
    print("Using verified arm64 rhttp" if used else "Building rhttp from source")
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        print(f"reused={str(used).lower()}", file=out)
