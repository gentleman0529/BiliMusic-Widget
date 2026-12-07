"""Check that Android releases include their required native libraries."""
import argparse
from pathlib import PurePosixPath
import sys
from zipfile import ZipFile

REQUIRED = {
    "libflutter.so",
    "libirondash_engine_context_native.so",
    "libsuper_native_extensions.so",
}


def verify(path):
    libraries = {}
    with ZipFile(path) as package:
        for name in package.namelist():
            parts = PurePosixPath(name).parts
            if len(parts) == 4 and parts[0] == "base":
                parts = parts[1:]
            if len(parts) == 3 and parts[0] == "lib":
                libraries.setdefault(parts[1], set()).add(parts[2])

    app_abis = {abi for abi, files in libraries.items() if "libapp.so" in files}
    if not app_abis:
        return [f"{path}: no compiled Flutter application found"]
    return [
        f"{path} ({abi}): missing {', '.join(sorted(REQUIRED - libraries[abi]))}"
        for abi in sorted(app_abis)
        if REQUIRED - libraries[abi]
    ]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("packages", nargs="+", help="APK or AAB files to verify")
    errors = [error for path in parser.parse_args().packages for error in verify(path)]
    if errors:
        sys.exit("\n".join(errors))
