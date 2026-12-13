"""Use complete push boundaries rather than the truncated event.commits array."""
import json
import os
import re
import subprocess
from pathlib import Path


def plan(event, before, head):
    if not re.fullmatch("[0-9a-f]{40}", head) or head == "0" * 40:
        raise ValueError("Missing head SHA")
    if event == "pull_request":
        return [head]
    if event != "push" or not re.fullmatch("[0-9a-f]{40}", before):
        raise ValueError("Missing push boundary")
    # A new ref has no base. Traverse its full reachable history, including merges.
    revisions = [head]
    if before != "0" * 40:
        revisions.append("^" + before)
    shas = subprocess.check_output(["git", "rev-list", "--reverse", "--topo-order", *revisions],
                                   text=True).splitlines()
    if not shas:  # Moving a ref back to an existing ancestor still needs a tip check.
        shas = [head]
    if len(shas) > 256 or head not in shas:
        raise ValueError("Cannot cover this push in one Actions matrix (limit 256)")
    return shas


if __name__ == "__main__":
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    shas = plan(os.environ["GITHUB_EVENT_NAME"], event.get("before", ""), os.environ["GITHUB_SHA"])
    print("Checking", *shas)
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print("shas=" + json.dumps(shas), file=output)
