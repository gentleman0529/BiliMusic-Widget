#!/usr/bin/env python3
"""Build and sign the Android widget using Android SDK 35 and JDK 17."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

PROJECT = Path(__file__).resolve().parent
OUTPUT = PROJECT / "build"


def build():
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk:
        raise SystemExit("Set ANDROID_HOME to your Android SDK directory.")

    tools = Path(sdk).resolve() / "build-tools" / "35.0.0"
    android_jar = Path(sdk).resolve() / "platforms" / "android-35" / "android.jar"
    if not tools.is_dir() or not android_jar.is_file():
        raise SystemExit("Install Android SDK platform 35 and build-tools 35.0.0.")

    env = os.environ.copy()
    java_home = env.get("JAVA_HOME")
    if java_home:
        env["PATH"] = str(Path(java_home) / "bin") + os.pathsep + env["PATH"]
    java = {name: shutil.which(name, path=env["PATH"])
            for name in ("java", "javac", "keytool")}
    if any(path is None for path in java.values()):
        raise SystemExit("Set JAVA_HOME to JDK 17 or make it available on PATH.")

    def run(*args, cwd=PROJECT):
        subprocess.run(args, cwd=cwd, env=env, check=True)

    def sdk_tool(name, batch=False):
        suffix = (".bat" if batch else ".exe") if os.name == "nt" else ""
        return str(tools / (name + suffix))

    OUTPUT.mkdir(exist_ok=True)
    release_keystore = env.get("WIDGET_KEYSTORE")
    if release_keystore:
        required = ("WIDGET_KEY_ALIAS", "WIDGET_STORE_PASSWORD", "WIDGET_KEY_PASSWORD")
        if not all(env.get(key) for key in required):
            raise SystemExit("Set WIDGET_KEY_ALIAS, WIDGET_STORE_PASSWORD and WIDGET_KEY_PASSWORD.")
        keystore = Path(release_keystore).resolve()
        if not keystore.is_file():
            raise SystemExit("WIDGET_KEYSTORE must point to an existing keystore.")
        alias = env["WIDGET_KEY_ALIAS"]
    else:
        keystore = OUTPUT / "debug.keystore"
        alias = "androiddebugkey"
        env["WIDGET_STORE_PASSWORD"] = env["WIDGET_KEY_PASSWORD"] = "android"
        if not keystore.exists():
            run(java["keytool"], "-genkeypair", "-keystore", str(keystore),
                "-alias", alias, "-keyalg", "RSA", "-keysize", "2048",
                "-validity", "10000", "-storepass:env", "WIDGET_STORE_PASSWORD",
                "-keypass:env", "WIDGET_KEY_PASSWORD", "-dname", "CN=Android Debug")

    with tempfile.TemporaryDirectory(dir=OUTPUT) as tmp:
        root = Path(tmp)
        generated = root / "gen"
        classes = root / "classes"
        generated.mkdir()
        classes.mkdir()
        run(sdk_tool("aapt2"), "compile", "--dir", str(PROJECT / "res"), "-o", "compiled.zip", cwd=root)
        run(sdk_tool("aapt2"), "link", "-o", "unsigned.apk", "-I", str(android_jar),
            "--manifest", str(PROJECT / "AndroidManifest.xml"), "--java", "gen",
            "compiled.zip", cwd=root)

        sources = sorted([*(PROJECT / "src").rglob("*.java"), *generated.rglob("*.java")])
        # Keep paths with spaces in a single javac argument.
        (root / "sources.txt").write_text(
            "\n".join(f'"{path.as_posix()}"' for path in sources), encoding="utf-8",
        )
        run(java["javac"], "-J-Dfile.encoding=UTF-8", "-encoding", "utf-8",
            "--release", "11", "-classpath", str(android_jar), "-d", "classes",
            "@sources.txt", cwd=root)

        with zipfile.ZipFile(root / "classes.jar", "w") as jar:
            for cls in sorted(classes.rglob("*.class")):
                jar.write(cls, cls.relative_to(classes).as_posix())
        # The Android SDK ships Java entry points as JARs on all host platforms.
        # Calling them directly also avoids Windows batch-file quoting issues.
        run(java["java"], "-cp", str(tools / "lib" / "d8.jar"), "com.android.tools.r8.D8",
            "--release", "--min-api", "29", "--lib", str(android_jar), "--output", ".",
            "classes.jar", cwd=root)

        with zipfile.ZipFile(root / "unsigned.apk", "a") as apk:
            apk.write(root / "classes.dex", "classes.dex")
        run(sdk_tool("zipalign"), "-f", "4", "unsigned.apk", "aligned.apk", cwd=root)

        signer = (java["java"], "-jar", str(tools / "lib" / "apksigner.jar"))
        run(*signer, "sign", "--ks", str(keystore), "--ks-key-alias", alias,
            "--ks-pass", "env:WIDGET_STORE_PASSWORD", "--key-pass", "env:WIDGET_KEY_PASSWORD",
            "--out", "widget.apk", "aligned.apk", cwd=root)
        run(*signer, "verify", "widget.apk", cwd=root)
        target = OUTPUT / "BiliMusic-Glass.apk"
        (root / "widget.apk").replace(target)
        print(target)


if __name__ == "__main__":
    build()
