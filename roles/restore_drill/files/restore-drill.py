"""JSON and file work of the restore drill, called by restore-drill.sh.

Run with "python3 -I": the script is started as root, and isolated mode keeps
modules of the current directory and PYTHONPATH out of it.

  latest-snapshot            reads 'restic snapshots --json' on stdin,
                             prints the id of the latest one, or nothing
  pick WORK BYTES DUMP       picks the files to restore from WORK/ls.json
  compare WORK               compares the restored files with the originals
  uncache DIR                drops the files of DIR from the page cache
"""

import datetime
import hashlib
import heapq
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


def include_pattern(path):
    """A line of 'restic restore --include-file' that matches only this path:
    restic expands $NAME in the file and reads the rest as a glob pattern."""
    return re.sub(r"([\\*?\[\]])", r"\\\1", path).replace("$", "$$")


def pick(work, sample_bytes, dump_dir):
    """Writes into WORK:
    include  one pattern per line (empty: the whole data path)
    files    the snapshot's metadata of every picked file (JSON)
    dump     path of the newest Immich dump, or nothing
    bytes    total size of the picked files

    Files are picked at random until they hold BYTES, in one pass over the
    snapshot: every file draws a random key, and the heap keeps the files with
    the lowest keys that are needed to reach BYTES. Memory holds the sample,
    however large the library. BYTES 0 picks every file.
    """
    heap = []
    heap_bytes = 0
    seen = 0
    dump = None
    for node in snapshot_files(work):
        seen += 1
        if (
            dump_dir
            and os.path.dirname(node["path"]) == dump_dir
            and DUMP_RE.match(node["name"])
            and (dump is None or node["path"] > dump["path"])
        ):
            dump = slim(node)
        item = slim(node)
        heapq.heappush(heap, (-random.random(), seen, item))
        heap_bytes += item["size"]
        while sample_bytes > 0 and heap_bytes - heap[0][2]["size"] >= sample_bytes:
            heap_bytes -= heapq.heappop(heap)[2]["size"]
    picked = [item for _, _, item in heap]
    if dump and dump["path"] not in {f["path"] for f in picked}:
        picked.append(dump)
    include = [include_pattern(f["path"]) for f in picked] if len(picked) < seen else []
    picked_bytes = sum(f["size"] for f in picked)
    with open(os.path.join(work, "include"), "w") as fh:
        fh.write("".join(p + "\n" for p in include))
    with open(os.path.join(work, "files"), "w") as fh:
        json.dump(picked, fh)
    with open(os.path.join(work, "dump"), "w") as fh:
        fh.write(dump["path"] if dump else "")
    with open(os.path.join(work, "bytes"), "w") as fh:
        fh.write(str(picked_bytes))
    print(f"{seen} files in the snapshot, {len(picked)} picked, {picked_bytes / 1e6:.0f} MB")


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def seconds(stamp):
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


def uncache(directory):
    """Drops the files of a repository on a local disk from the page cache.
    The backup and the check just before the restore leave them in memory, and
    the restore would measure the memory instead of the disk."""
    os.sync()
    for parent, _, names in os.walk(directory):
        for name in names:
            fd = os.open(os.path.join(parent, name), os.O_RDONLY)
            try:
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
            finally:
                os.close(fd)


def main(argv):
    match argv:
        case ["latest-snapshot"]:
            latest_snapshot()
        case ["pick", work, sample_bytes, dump_dir]:
            pick(work, int(sample_bytes), dump_dir)
        case ["compare", work]:
            compare(work)
        case ["uncache", directory]:
            uncache(directory)
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
