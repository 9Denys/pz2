import sys
from pathlib import Path

# Reject partial source mappings even when all reported lines and branches are covered.
FLOOR = {
    "src/CampaignManager.sol": (93, 29),
    "src/CreatorRegistry.sol": (5, 1),
    "src/RewardToken.sol": (3, 0),
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def totals(record, name):
    lines, branches, counters = {}, {}, {}
    limit = len(Path(name).read_text(encoding="utf-8").splitlines())
    for key, value in record:
        if key in ("LF", "LH", "BRF", "BRH"):
            require(key not in counters and value.isdecimal(), f"{name}: invalid {key}")
            counters[key] = int(value)
        elif key == "DA":
            line, hits = value.split(",")
            require(0 < int(line) <= limit and int(line) not in lines and hits.isdecimal(),
                    f"{name}: invalid DA {line}")
            lines[int(line)] = int(hits) > 0
        elif key == "BRDA":
            line, block, arm, hits = value.split(",")
            branch = (int(line), int(block), int(arm))
            require(0 < branch[0] <= limit and branch not in branches and
                    (hits == "-" or hits.isdecimal()), f"{name}: invalid BRDA {line}")
            branches[branch] = hits != "-" and int(hits) > 0
    actual = dict(LF=len(lines), LH=sum(lines.values()), BRF=len(branches), BRH=sum(branches.values()))
    require(actual == counters, f"{name}: detail differs from totals {actual} vs {counters}")
    lf, brf = FLOOR[name]
    require(len(lines) >= lf and len(branches) >= brf, f"{name}: incomplete mapping, review baseline")
    return actual


def check(path):
    sources = {p.as_posix() for p in Path("src").rglob("*.sol")}
    interfaces = {"src/interfaces/ICreatorRegistry.sol", "src/interfaces/IRewardToken.sol"}
    require(sources == set(FLOOR) | interfaces, "Production files changed: review coverage scope")
    data = Path(path).read_text(encoding="utf-8-sig").strip().split("end_of_record")
    require(not data.pop().strip(), "Truncated LCOV")
    rows = {}
    for chunk in data:
        fields = [x.split(":", 1) for x in chunk.strip().splitlines()]
        [name] = [value for key, value in fields if key == "SF"]
        source = Path(name.replace("\\", "/")).resolve()
        name = source.relative_to(Path.cwd().resolve()).as_posix()
        if name.startswith(("test/", "script/", "lib/")):
            continue
        require(name in FLOOR and name not in rows, f"Unexpected or duplicate source {name}")
        rows[name] = totals(fields, name)
        print(name, rows[name])
    require(rows.keys() == FLOOR.keys(), f"Missing LCOV entries: {FLOOR.keys() - rows.keys()}")
    checks = []
    for label, hit, found in [("lines", "LH", "LF"), ("branches", "BRH", "BRF")]:
        n, d = [sum(row[key] for row in rows.values()) for key in (hit, found)]
        print(f"{label}: {n}/{d}, minimum 90%")
        checks.append(d > 0 and n * 100 >= d * 90)
    require(all(checks), "Production coverage below 90%")


if __name__ == "__main__":
    check(sys.argv[1])
