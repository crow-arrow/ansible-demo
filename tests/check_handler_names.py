import sys
from collections import defaultdict
from pathlib import Path

import yaml


def handler_names(handler):
    names = [handler.get("name")]
    listen = handler.get("listen", [])
    names += [listen] if isinstance(listen, str) else list(listen)
    return [name for name in names if name]


def main():
    owners = defaultdict(set)
    for path in sorted(Path("roles").glob("*/handlers/*.yml")):
        role = path.parts[1]
        for handler in yaml.safe_load(path.read_text()) or []:
            for name in handler_names(handler):
                owners[name].add(role)

    clashes = {name: roles for name, roles in owners.items() if len(roles) > 1}
    for name, roles in sorted(clashes.items()):
        print(f"ERROR: handler '{name}' is defined in roles {', '.join(sorted(roles))}.")
    if clashes:
        print("Handler names are global in a play: notify runs only one of them. Rename one.")
        return 1
    print(f"OK: {len(owners)} handler names, each in one role")
    return 0


if __name__ == "__main__":
    sys.exit(main())
