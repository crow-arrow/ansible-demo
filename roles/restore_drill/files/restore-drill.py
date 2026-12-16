"""JSON and file work of the restore drill, called by restore-drill.sh.

Run with "python3 -I": the script is started as root, and isolated mode keeps
modules of the current directory and PYTHONPATH out of it.

  latest-snapshot            reads 'restic snapshots --json' on stdin,
                             prints the id of the latest one, or nothing
  pick WORK SAMPLE DUMP      picks the files to restore from WORK/ls.json
  compare WORK               compares the restored files with the originals
"""

import datetime
import hashlib
import json
import os
import random
import re
import sys

DUMP_RE = re.compile(r"^immich-db-backup-\d{8}T\d{6}-.*\.sql\.gz$")


def latest_snapshot():
    snapshots = json.load(sys.stdin)
    print(snapshots[-1]["id"] if snapshots else "")


def pick(work, sample, dump_dir):
    """Writes into WORK:
    include  one path per line (empty: the whole data path)
    files    the snapshot's metadata of every picked file (JSON)
    dump     path of the newest Immich dump, or nothing
    """
    nodes = []
    with open(os.path.join(work, "ls.json")) as fh:
        for line in fh:
            node = json.loads(line)
            if node.get("struct_type") == "node" and node.get("type") == "file":
                nodes.append(node)
    dumps = sorted(
        n["path"]
        for n in nodes
        if dump_dir and os.path.dirname(n["path"]) == dump_dir and DUMP_RE.match(n["name"])
    )
    dump = dumps[-1] if dumps else ""
    if sample > 0:
        picked = random.sample(nodes, min(sample, len(nodes)))
        if dump and dump not in {n["path"] for n in picked}:
            picked += [n for n in nodes if n["path"] == dump]
        include = [n["path"] for n in picked]
    else:
        picked, include = nodes, []
    with open(os.path.join(work, "include"), "w") as fh:
        fh.write("".join(p + "\n" for p in include))
    with open(os.path.join(work, "files"), "w") as fh:
        json.dump([{"path": n["path"], "size": n.get("size", 0), "mtime": n["mtime"]} for n in picked], fh)
    with open(os.path.join(work, "dump"), "w") as fh:
        fh.write(dump)
    print(f"{len(nodes)} files in the snapshot, {len(picked)} picked")


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def seconds(stamp):
    # restic writes nanoseconds; Python parses up to microseconds.
    stamp = re.sub(r"(\.\d{6})\d+", r"\1", stamp).replace("Z", "+00:00")
    return int(datetime.datetime.fromisoformat(stamp).timestamp())


def compare(work):
    """Compares every restored file with its original on the data disk. An
    original that changed or disappeared since the snapshot is skipped."""
    compared = skipped = 0
    bad = []
    with open(os.path.join(work, "files")) as fh:
        items = json.load(fh)
    for item in items:
        restored = os.path.join(work, "restore") + item["path"]
        if not os.path.isfile(restored):
            bad.append(item["path"] + " (not restored)")
            continue
        if os.path.getsize(restored) != item["size"]:
            bad.append(item["path"] + " (restored size differs from the snapshot)")
            continue
        try:
            stat = os.stat(item["path"])
        except FileNotFoundError:
            skipped += 1
            continue
        if stat.st_size != item["size"] or int(stat.st_mtime) != seconds(item["mtime"]):
            skipped += 1
            continue
        compared += 1
        if sha256(restored) != sha256(item["path"]):
            bad.append(item["path"] + " (content differs from the original)")
    print(f"{compared} compared with the original, {skipped} skipped (changed since the snapshot)")
    for line in bad[:20]:
        print("ERROR: " + line, file=sys.stderr)
    if bad:
        sys.exit(f"{len(bad)} file(s) failed the comparison")
    if compared == 0:
        sys.exit("no restored file could be compared with an original")


def main(argv):
    match argv:
        case ["latest-snapshot"]:
            latest_snapshot()
        case ["pick", work, sample, dump_dir]:
            pick(work, int(sample), dump_dir)
        case ["compare", work]:
            compare(work)
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
