"""Merge Dart LCOV line hits from Flutter and Patrol at the same revision."""

import argparse
from collections import defaultdict
from pathlib import Path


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

    covered = total = 0
    with args.output.open("w") as merged:
        for source, lines in sorted(hits.items()):
            file_covered = sum(count > 0 for count in lines.values())
            print(f"SF:{source.as_posix()}", file=merged)
            for number, count in sorted(lines.items()):
                print(f"DA:{number},{count}", file=merged)
            print(f"LF:{len(lines)}\nLH:{file_covered}\nend_of_record", file=merged)
            covered += file_covered
            total += len(lines)

    print(f"Dart line coverage: {covered}/{total} ({covered / total:.1%}) across {len(hits)} files")


if __name__ == "__main__":
    main()
