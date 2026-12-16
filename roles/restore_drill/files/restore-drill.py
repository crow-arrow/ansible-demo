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


def snapshot_files(work):
    """Yields every file of the snapshot from WORK/ls.json ('restic ls --json',
    one JSON object per line), one at a time: the list is never in memory."""
    with open(os.path.join(work, "ls.json")) as fh:
        for line in fh:
            node = json.loads(line)
            if node.get("struct_type") == "node" and node.get("type") == "file":
                yield node


def slim(node):
    """The fields compare needs. restic's nodes carry many more (owner, mode,
    inode, ...): a picked file keeps only these."""
    return {"path": node["path"], "size": node.get("size", 0), "mtime": node["mtime"]}


def pick(work, sample, dump_dir):
    """Writes into WORK:
    include  one path per line (empty: the whole data path)
    files    the snapshot's metadata of every picked file (JSON)
    dump     path of the newest Immich dump, or nothing

    SAMPLE files are picked at random in one pass over the snapshot, with
    reservoir sampling: memory holds SAMPLE files, however large the library.
    SAMPLE 0 picks every file.
    """
    reservoir = []  # the files picked so far
    seen = 0  # files read so far
    dump = None  # the newest Immich dump so far
    for node in snapshot_files(work):
        seen += 1
        if (
            dump_dir
            and os.path.dirname(node["path"]) == dump_dir
            and DUMP_RE.match(node["name"])
            and (dump is None or node["path"] > dump["path"])
        ):
            # The names hold the date, so the newest sorts last.
            dump = slim(node)
        if sample == 0 or len(reservoir) < sample:
            reservoir.append(slim(node))
        else:
            # Keep this file with chance sample/seen, in place of a random
            # one: every file read so far then has the same chance to be in.
            slot = random.randrange(seen)
            if slot < sample:
                reservoir[slot] = slim(node)
    picked = reservoir
    if sample > 0 and dump and dump["path"] not in {f["path"] for f in picked}:
        picked.append(dump)
    include = [f["path"] for f in picked] if sample > 0 else []
    with open(os.path.join(work, "include"), "w") as fh:
        fh.write("".join(p + "\n" for p in include))
    with open(os.path.join(work, "files"), "w") as fh:
        json.dump(picked, fh)
    with open(os.path.join(work, "dump"), "w") as fh:
        fh.write(dump["path"] if dump else "")
    print(f"{seen} files in the snapshot, {len(picked)} picked")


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
