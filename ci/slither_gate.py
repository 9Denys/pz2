import json
import subprocess
import sys
from collections import Counter
from pathlib import Path


def key(detector):
    elements = detector["elements"]
    if detector["check"] not in ("pragma", "solc-version"):
        elements = elements[:1]  # Compare the enclosing function, event or declaration.
    locations = []
    for element in elements:
        source = element["source_mapping"]
        first, *rest = source["lines"]
        span = str(first) + (f"-{rest[-1]}" if rest else "")
        locations.append(source["filename_relative"].replace("\\", "/") + "#" + span)
    return detector["check"], detector["impact"], detector["confidence"], tuple(sorted(locations))


def check(path, status):
    # Default Slither returns -1 (255 on Linux) when findings exist.
    if status not in (0, 255, 4294967295):
        raise SystemExit(f"Slither failed with status {status}")
    result = json.loads(path.read_text(encoding="utf-8"))
    if result["success"] is not True or result.get("error"):
        raise SystemExit("Slither analysis failed")
    reviewed = Counter()
    baseline = Path(__file__).with_name("slither-baseline.json")
    for name, impact, confidence, paths in json.loads(baseline.read_text(encoding="utf-8")):
        if not isinstance(paths, list) or not paths or not all([name, impact, confidence, *paths]):
            raise SystemExit("Incomplete Slither baseline")
        reviewed[name, impact, confidence, tuple(sorted(paths))] += 1
    actual = Counter(key(d) for d in result["results"]["detectors"])
    print(f"Slither exit {status}, {sum(actual.values())} findings. Baseline: {baseline.name}")
    for label, diff in [("Unreviewed", actual - reviewed), ("Missing", reviewed - actual)]:
        for finding, count in diff.items():
            print(label, count, finding)
    if not reviewed or actual != reviewed or (status == 0 and actual):
        raise SystemExit("Slither result changed or inconsistent. Review raw report and decisions.")


if __name__ == "__main__":
    report = Path("reports/slither.json")
    if report.exists():
        raise SystemExit("Expected a fresh report directory")
    result = subprocess.run([sys.executable, "-m", "slither", ".", "--compile-force-framework",
                             "foundry", "--json", str(report)])
    check(report, result.returncode)
