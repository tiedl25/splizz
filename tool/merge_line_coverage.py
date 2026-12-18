"""Merge Dart LCOV line hits from Flutter and Patrol at the same revision."""

import argparse
import re
from collections import defaultdict
from pathlib import Path


def ignored_ranges(source):
    """Read the inclusive Dart coverage exclusion ranges in a source file."""
    marker = re.compile(r"//\s*coverage:ignore-(start|end)[\w\s]*$")
    start = None
    for number, line in enumerate(source.read_text().splitlines(), 1):
        match = marker.search(line)
        if match is None:
            continue
        if match[1] == "start" and start is None:
            start = number
        elif match[1] == "end" and start is not None:
            yield range(start, number + 1)
            start = None
        else:
            raise ValueError(f"{source}:{number}: unexpected coverage ignore marker")
    if start is not None:
        raise ValueError(f"{source}:{start}: unclosed coverage ignore range")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("reports", type=Path, nargs="+")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    hits = defaultdict(dict)

    for report in args.reports:
        source = None
        found = False
        for line in report.read_text().splitlines():
            if line.startswith("SF:"):
                path = (root / line[3:]).resolve()
                source = path.relative_to(root) if path.is_relative_to(root / "lib") else None
            elif source is not None and line.startswith("DA:"):
                number, count, *_ = line[3:].split(",")
                number, count = int(number), int(count)
                hits[source][number] = hits[source].get(number, 0) + count
                found = True
            elif line == "end_of_record":
                source = None
        if not found:
            parser.error(f"{report} has no Dart line coverage for lib/")

    covered = total = files = 0
    with args.output.open("w") as merged:
        for source, lines in sorted(hits.items()):
            # Patrol can report lines already excluded by Flutter's collector.
            for ignored in ignored_ranges(root / source):
                for number in ignored:
                    lines.pop(number, None)
            if not lines:
                continue
            files += 1
            file_covered = sum(count > 0 for count in lines.values())
            print(f"SF:{source.as_posix()}", file=merged)
            for number, count in sorted(lines.items()):
                print(f"DA:{number},{count}", file=merged)
            print(f"LF:{len(lines)}\nLH:{file_covered}\nend_of_record", file=merged)
            covered += file_covered
            total += len(lines)

    fraction = covered / total if total else 0
    print(f"Dart line coverage: {covered}/{total} ({fraction:.1%}) across {files} files")


if __name__ == "__main__":
    main()
