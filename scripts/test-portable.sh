#!/bin/bash
set -euo pipefail

# Uses the same test methods as swift test, without requiring XCTest or Xcode.
# Policies, private temporary files and dummy workers exercise recovery without monitor I/O.
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_work="$(mktemp -d "${TMPDIR:-/tmp}/screenscontrol-tests.XXXXXX")"
trap 'rm -rf "$test_work"' EXIT
test_cache="$test_work/ModuleCache"
mkdir -p "$test_cache"
export CLANG_MODULE_CACHE_PATH="$test_cache"

command -v swiftc >/dev/null || { echo "swiftc is required (install macOS Command Line Tools)." >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required to discover the existing test methods." >&2; exit 1; }

swiftc -swift-version 5 -module-cache-path "$test_cache" -enable-testing \
    -module-name ScreenCore -emit-library -emit-module \
    -emit-module-path "$test_work/ScreenCore.swiftmodule" \
    -Xlinker -install_name -Xlinker '@rpath/libScreenCore.dylib' \
    "$project_dir"/Sources/ScreenCore/*.swift -o "$test_work/libScreenCore.dylib"

swiftc -swift-version 5 -module-cache-path "$test_cache" -enable-testing \
    -module-name ScreenHardware -emit-library -emit-module \
    -emit-module-path "$test_work/ScreenHardware.swiftmodule" \
    -I "$test_work" -L "$test_work" -lScreenCore \
    -framework CoreGraphics -framework IOKit -framework AppKit \
    -Xlinker -install_name -Xlinker '@rpath/libScreenHardware.dylib' \
    "$project_dir"/Sources/ScreenHardware/*.swift -o "$test_work/libScreenHardware.dylib"

# Link the demo store and its dependencies without starting AppKit or
# requiring SwiftUI compiler plugins for the app's views.
store_dir="$project_dir/Sources/ScreensControl"
swiftc -swift-version 5 -module-cache-path "$test_cache" -enable-testing \
    -module-name ScreensControl -emit-library -emit-module \
    -emit-module-path "$test_work/ScreensControl.swiftmodule" \
    -I "$test_work" -L "$test_work" -lScreenCore -lScreenHardware \
    -Xlinker -install_name -Xlinker '@rpath/libScreensControl.dylib' \
    "$store_dir"/{DisplayDiagnostics,DisplayStore,HardwareSession,DisplaySleepController,BlackoutController,BrightnessRecoveryKeyMonitor,RecoveryKeyListeningController,ControlTrace}.swift \
    -o "$test_work/libScreensControl.dylib"

python3 - "$project_dir" "$test_work/main.swift" <<'PY'
from pathlib import Path
import json
import re
import sys

project = Path(sys.argv[1])
output = Path(sys.argv[2])
sources = []
invocations = []
test_count = 0

for path in sorted((project / "Tests").glob("*Tests/*Tests.swift")):
    source = path.read_text()
    classes = re.findall(r"\bclass\s+(\w+)\s*:\s*XCTestCase\s*\{", source)
    # These tests have no setup/teardown, async methods, parameters, or shared
    # fixtures. Refuse more elaborate XCTest suites instead of silently skipping.
    if len(classes) != 1 or re.search(r"\b(?:setUp|tearDown)\b|\basync\b", source):
        raise SystemExit(f"Portable runner cannot safely execute {path}")
    methods = re.findall(r"\bfunc\s+(test\w+)\s*\(\s*\)\s*(throws)?\s*\{", source)
    all_test_methods = re.findall(r"\bfunc\s+test\w+\b", source)
    if not methods or len(methods) != len(all_test_methods):
        raise SystemExit(f"Unsupported or missing test methods in {path}")
    # XCTest normally re-exports Foundation; preserve that visibility and line
    # count when replacing its import with our assertion shim.
    source = re.sub(r"^import XCTest[ \t]*$", "import Foundation", source, flags=re.MULTILINE)
    sources.append(f"#sourceLocation(file: {json.dumps(str(path))}, line: 1)\n{source}\n#sourceLocation()\n")
    for method, throws in methods:
        qualified_name = f"{classes[0]}.{method}"
        # A fresh case for each test matches XCTest's instance isolation.
        call = f"{'try ' if throws else ''}{classes[0]}().{method}()"
        invocations.append(f"PortableTests.run({json.dumps(qualified_name)}) {{ {call} }}")
        test_count += 1

if not test_count:
    raise SystemExit("No tests found; refusing an empty successful run")
# main.swift runs these synchronous cases on the main thread, including the
# @MainActor demo store tests that process their callbacks on the main run loop.
output.write_text("\n".join(sources + ["MainActor.assumeIsolated {"] + invocations + ["}", "PortableTests.finish()\n"]))
print(f"Running {test_count} existing test methods without XCTest...", flush=True)
PY

swiftc -swift-version 5 -module-cache-path "$test_cache" \
    -I "$test_work" -L "$test_work" -lScreenCore -lScreenHardware -lScreensControl \
    -Xlinker -rpath -Xlinker "$test_work" \
    "$project_dir/scripts/PortableAssertions.swift" "$test_work/main.swift" \
    -o "$test_work/ScreenTests"

"$test_work/ScreenTests"
