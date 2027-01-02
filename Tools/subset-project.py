#!/usr/bin/env python3
"""Remove the five external cores from Folium.xcodeproj.

The app links five emulator cores that live in submodules and are pulled in as sub-projects:

    externals/Vion    -> Vita3K.xcodeproj     (PlayStation Vita)
    externals/PPSSPP  -> PPSSPPKit.xcodeproj  (PlayStation Portable)
    externals/RPCS3   -> RPCS3-iOS.xcodeproj  (PlayStation 3)
    externals/Cemu    -> CemuCore.xcodeproj   (GameCube, Wii)
    externals/Ludara  -> yuzu.xcodeproj       (Switch, repository no longer exists)

None of those five projects exists in a fresh checkout: each fork has to generate it with its own
tooling, and Ludara's source repository is gone. An archive therefore cannot link, so this script
removes them from the project, leaving the twelve cores that are built by targets inside
Folium.xcodeproj itself.

Usage:
    Tools/subset-project.py            rewrite Folium.xcodeproj/project.pbxproj in place
    Tools/subset-project.py --check    report what would be removed, change nothing
    Tools/subset-project.py --restore  git checkout the project file

The rewrite is structural only: object definitions, their references in lists, and the
projectReferences entries. Nothing else is touched.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent / "Folium.xcodeproj" / "project.pbxproj"

EXTERNAL_PROJECTS = {
    "Vita3K.xcodeproj",
    "PPSSPPKit.xcodeproj",
    "RPCS3-iOS.xcodeproj",
    "CemuCore.xcodeproj",
    "yuzu.xcodeproj",
}

EXTERNAL_PATHS = (
    "externals/Vion/",
    "externals/PPSSPP/",
    "externals/RPCS3/",
    "externals/Cemu/",
    "externals/Ludara/",
)

OBJECT_START = re.compile(r"^\t\t([0-9A-F]{24})(?: /\* (.*?) \*/)? = \{")


class Objects:
    """Object definitions of a pbxproj, by id, with their line ranges."""

    def __init__(self, lines: list[str]) -> None:
        self.lines = lines
        self.spans: dict[str, tuple[int, int]] = {}
        self.bodies: dict[str, str] = {}
        self.comments: dict[str, str] = {}

        index = 0
        while index < len(lines):
            match = OBJECT_START.match(lines[index])
            if not match:
                index += 1
                continue
            identifier, comment = match.group(1), match.group(2) or ""
            start = index
            if lines[index].rstrip().endswith("};"):
                end = index
            else:
                end = index + 1
                while end < len(lines) and not re.match(r"^\t\t\};", lines[end]):
                    end += 1
            self.spans[identifier] = (start, end)
            self.bodies[identifier] = "\n".join(lines[start : end + 1])
            self.comments[identifier] = comment
            index = end + 1

    def find(self, pattern: str) -> list[str]:
        """Ids whose definition matches a regex."""
        return [i for i, body in self.bodies.items() if re.search(pattern, body)]

    def parents_of(self, identifier: str) -> list[str]:
        return [i for i, body in self.bodies.items() if identifier in body]


def select_removals(objects: Objects) -> dict[str, str]:
    """Everything that belongs to the external cores, with a reason each."""
    reasons: dict[str, str] = {}

    def add(identifier: str, reason: str) -> None:
        reasons.setdefault(identifier, reason)

    # 1. the five sub-project file references
    for identifier in objects.find(r'lastKnownFileType = "wrapper\.pb-project"'):
        name = re.search(r'name = ("?)([^";]+)\1;', objects.bodies[identifier])
        project = name.group(2) if name else objects.comments[identifier]
        if project in EXTERNAL_PROJECTS:
            add(identifier, f"sub-project {project}")

    project_refs = {i for i, reason in reasons.items() if reason.startswith("sub-project")}

    # 2. the container item proxies that point at them, and the products they carry
    removed_proxies: set[str] = set()
    for identifier in objects.find(r"isa = PBXContainerItemProxy;"):
        portal = re.search(r"containerPortal = ([0-9A-F]{24})", objects.bodies[identifier])
        if portal and portal.group(1) in project_refs:
            add(identifier, "container proxy of a removed sub-project")
            removed_proxies.add(identifier)

    for identifier in objects.find(r"isa = PBXReferenceProxy;"):
        remote = re.search(r"remoteRef = ([0-9A-F]{24})", objects.bodies[identifier])
        if remote and remote.group(1) in removed_proxies:
            add(identifier, "product of a removed sub-project")

    # 3. file references whose path lives inside an external core
    for identifier in objects.find(r"isa = PBXFileReference;"):
        path = re.search(r'path = "?([^";]+)"?;', objects.bodies[identifier])
        if path and any(segment in path.group(1) for segment in EXTERNAL_PATHS):
            add(identifier, f"file inside {path.group(1).split('/')[1]}")

    # 4. the groups that only hold those products
    removed_groups: set[str] = set()
    for identifier in objects.find(r"isa = PBXGroup;"):
        children = re.findall(r"([0-9A-F]{24})", objects.bodies[identifier])
        if children and all(child in reasons for child in children):
            add(identifier, "group of removed products")
            removed_groups.add(identifier)

    # 5. build files that reference anything above
    for identifier in objects.find(r"isa = PBXBuildFile;"):
        reference = re.search(r"fileRef = ([0-9A-F]{24})", objects.bodies[identifier])
        if reference and reference.group(1) in reasons:
            add(identifier, "build file of a removed product")

    # 6. target dependencies on the removed projects, and their proxies
    for identifier in objects.find(r"isa = PBXTargetDependency;"):
        proxy = re.search(r"targetProxy = ([0-9A-F]{24})", objects.bodies[identifier])
        if proxy and proxy.group(1) in removed_proxies:
            add(identifier, "dependency on a removed sub-project")

    return reasons


def strip_references(text: str, removed: set[str], project_refs: set[str]) -> tuple[str, int]:
    """Delete every reference to a removed object."""
    dropped = 0

    # projectReferences entries, which carry a ProjectRef
    def drop_reference_block(match: re.Match[str]) -> str:
        nonlocal dropped
        block = match.group(0)
        if any(identifier in block for identifier in project_refs):
            dropped += 1
            return ""
        return block

    text = re.sub(
        r"\n\t\t\t\t\{\n\t\t\t\t\tProductGroup = [0-9A-F]{24} /\* .*? \*/;\n"
        r"\t\t\t\t\tProjectRef = [0-9A-F]{24} /\* .*? \*/;\n\t\t\t\t\},",
        drop_reference_block,
        text,
    )

    for identifier in removed:
        # list membership: a whole line ending in a comma
        text, count = re.subn(rf"^\t+{identifier}(?: /\* .*? \*/)?,\n", "", text, flags=re.M)
        dropped += count
        # inline property values
        text, count = re.subn(rf"{identifier}(?: /\* .*? \*/)?", "", text)
        dropped += count

    return text, dropped


def consistency(lines: list[str]) -> list[str]:
    """Every 24 character id that is used must still be defined."""
    defined = set(re.findall(r"^\t\t([0-9A-F]{24})\b", "\n".join(lines), flags=re.M))
    used = set(re.findall(r"\b[0-9A-F]{24}\b", "\n".join(lines)))
    return sorted(used - defined)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="report, change nothing")
    parser.add_argument("--restore", action="store_true", help="git checkout the project file")
    arguments = parser.parse_args()

    if arguments.restore:
        subprocess.run(["git", "checkout", "--", str(PROJECT)], check=True)
        print(f"restored {PROJECT}")
        return 0

    original = PROJECT.read_text()
    lines = original.split("\n")
    objects = Objects(lines)
    reasons = select_removals(objects)
    removed = set(reasons)

    if not removed:
        print("nothing to remove: the external cores are already gone")
        return 0

    print(f"{len(removed)} object(s) belong to the external cores:")
    for identifier in sorted(removed, key=lambda i: reasons[i]):
        print(f"  {identifier}  {reasons[identifier]:<45} {objects.comments[identifier]}")

    if arguments.check:
        print("\n--check: nothing written")
        return 0

    # remove the definitions, last first so the line numbers stay valid
    spans = sorted((objects.spans[i] for i in removed), reverse=True)
    for start, end in spans:
        del lines[start : end + 1]

    text, dropped = strip_references("\n".join(lines), removed, removed)

    # the five "Products" groups of the sub-projects are now referenced by nothing: drop them,
    # and any further group that becomes unreferenced as a result
    while True:
        remaining = Objects(text.split("\n"))
        orphans = [
            identifier
            for identifier, body in remaining.bodies.items()
            if "isa = PBXGroup;" in body and text.count(identifier) == 1
        ]
        if not orphans:
            break
        spans = sorted((remaining.spans[i] for i in orphans), reverse=True)
        orphan_lines = text.split("\n")
        for start, end in spans:
            del orphan_lines[start : end + 1]
        text = "\n".join(orphan_lines)
        dropped += len(orphans)

    text = re.sub(r"\n{3,}", "\n\n", text)

    dangling = consistency(text.split("\n"))
    if dangling:
        print(f"\nrefusing to write: {len(dangling)} reference(s) would dangle:", file=sys.stderr)
        for identifier in dangling[:10]:
            print(f"  {identifier}", file=sys.stderr)
        return 1

    opened, closed = text.count("{"), text.count("}")
    if opened != closed:
        print(f"refusing to write: unbalanced braces ({opened} open, {closed} close)", file=sys.stderr)
        return 1

    PROJECT.write_text(text)
    print(
        f"\nremoved {len(removed)} objects and {dropped} references, "
        f"{len(text.split(chr(10)))} lines left, braces balanced"
    )
    print("kept targets:", " ".join(sorted(set(re.findall(r"productName = (\w+);", text)))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
