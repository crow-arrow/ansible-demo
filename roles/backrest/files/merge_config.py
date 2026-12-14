#!/usr/bin/env python3
"""Write repos and plans from Ansible into Backrest config.

The repository guid belongs to Backrest: it sets the guid when it initializes
or first opens a repository. A repository without a guid in Ansible keeps the
guid Backrest already stored for that id, and is left without one otherwise.
A repository that has a guid is already initialized, so autoInitialize is
dropped for it: Backrest rejects a config that sets both. The multihost
identity is left in place so a later run does not replace the instance key.
"""

import argparse
import grp
import json
import os
import pwd


def is_default(item):
    # Backrest writes its config as protobuf JSON, which leaves out default
    # values: false, 0, "" and empty lists or objects. Treat them as absent.
    if item is None or item is False or item in ("", {}, []):
        return True
    return isinstance(item, (int, float)) and not isinstance(item, bool) and item == 0


def norm(value):
    if isinstance(value, dict):
        cleaned = {}
        for key in sorted(value):
            item = norm(value[key])
            if is_default(item):
                continue
            # Backrest sorts environment variables when it saves the config.
            # Their order means nothing.
            if key == "env" and isinstance(item, list):
                item = sorted(item, key=str)
            cleaned[key] = item
        return cleaned
    if isinstance(value, list):
        return [norm(item) for item in value]
    return value


def norm_section(key, value):
    # Backrest may reorder repos and plans when it saves the config (for
    # example after it initializes a repository). Their order means nothing,
    # so compare them by id.
    value = norm(value)
    if is_default(value):
        return None
    if key in ("repos", "plans") and isinstance(value, list):
        return sorted(value, key=lambda item: str(item.get("id", "")) if isinstance(item, dict) else "")
    return value


def load(path):
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def fill_guids(desired, current):
    # A stored entry with both guid and autoInitialize was written by an older
    # version of this script, which invented a random guid. Backrest never
    # stores that pair, so such a guid is not trusted and is dropped.
    existing = {
        repo.get("id"): repo.get("guid")
        for repo in current.get("repos", [])
        if repo.get("id") and repo.get("guid") and not repo.get("autoInitialize")
    }
    for repo in desired.get("repos", []):
        if not repo.get("guid"):
            repo["guid"] = existing.get(repo.get("id"), "")
        if repo["guid"]:
            repo.pop("autoInitialize", None)
    return desired


def diff_paths(current, desired, path=""):
    """Return the paths of fields that differ. Never the values: they hold secrets."""
    if isinstance(current, dict) and isinstance(desired, dict):
        paths = []
        for key in sorted(set(current) | set(desired)):
            sub = f"{path}.{key}" if path else key
            paths += diff_paths(current.get(key), desired.get(key), sub)
        return paths
    if isinstance(current, list) and isinstance(desired, list) and len(current) == len(desired):
        paths = []
        for index, (old, new) in enumerate(zip(current, desired)):
            paths += diff_paths(old, new, f"{path}[{index}]")
        return paths
    return [] if current == desired else [path]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--desired", required=True)
    parser.add_argument("--config", required=True)
    parser.add_argument("--user", required=True)
    parser.add_argument("--group", required=True)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()

    current = load(args.config)
    desired = fill_guids(load(args.desired), current)
    managed = ("version", "instance", "repos", "plans", "auth")
    unchanged = os.path.exists(args.config) and all(
        norm_section(key, current.get(key)) == norm_section(key, desired.get(key)) for key in managed
    )
    if unchanged:
        print("UNCHANGED")
        return

    print("CHANGED")
    if args.check:
        differing = [
            path
            for key in managed
            for path in diff_paths(norm_section(key, current.get(key)), norm_section(key, desired.get(key)), key)
        ]
        print("differs: " + ", ".join(differing))
        return

    merged = dict(current)
    for key in managed:
        if key in desired:
            merged[key] = desired[key]
    if "sync" in current:
        merged["sync"] = current["sync"]
    merged["modno"] = int(current.get("modno") or 0) + 1

    parent = os.path.dirname(args.config)
    os.makedirs(parent, exist_ok=True)
    temporary = args.config + ".tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump(merged, handle, indent=2, ensure_ascii=False)
        handle.write("\n")
    os.replace(temporary, args.config)

    uid = pwd.getpwnam(args.user).pw_uid
    gid = grp.getgrnam(args.group).gr_gid
    os.chown(args.config, uid, gid)
    os.chmod(args.config, 0o600)


if __name__ == "__main__":
    main()
