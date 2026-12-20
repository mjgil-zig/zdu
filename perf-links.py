#!/usr/bin/env python3
"""Correctness and speed checks for hard-link accounting.

Generates deterministic trees with ordinary files and with hard links, verifies
default per-path ``count-links`` accounting and opt-in ``--no-count-links``
deduplication, then times both modes with fresh headless JSON scans.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import shutil
import statistics
import subprocess
import tempfile
import time


def scan_command(zdu, root, flags):
    return [str(zdu), "--no-tui", "--format", "json", *flags, str(root)]


def run_scan(zdu, root, flags):
    command = scan_command(zdu, root, flags)
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(f"{command} failed ({result.returncode}): {result.stderr.strip()}")
    return int(json.loads(result.stdout)["total_size"])


def one_benchmark(zdu, root, flags):
    command = scan_command(zdu, root, flags)
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    started = time.perf_counter()
    result = subprocess.run(command, capture_output=True, text=True, check=True)
    wall_ms = (time.perf_counter() - started) * 1000
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu_ms = ((after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime)) * 1000
    if not result.stdout.strip():
        raise RuntimeError("empty scan output")
    return wall_ms, cpu_ms


def benchmark_pair(zdu, root, runs, warmups):
    # Interleave the modes so CPU/disk drift does not favor whichever runs first.
    dedupe_flags = ["--no-count-links"]
    for index in range(warmups):
        if index % 2 == 0:
            one_benchmark(zdu, root, [])
            one_benchmark(zdu, root, dedupe_flags)
        else:
            one_benchmark(zdu, root, dedupe_flags)
            one_benchmark(zdu, root, [])
    dedupe = []
    counted = []
    for index in range(runs):
        if index % 2 == 0:
            counted.append(one_benchmark(zdu, root, []))
            dedupe.append(one_benchmark(zdu, root, dedupe_flags))
        else:
            dedupe.append(one_benchmark(zdu, root, dedupe_flags))
            counted.append(one_benchmark(zdu, root, []))
    return dedupe, counted


def write_file(path, payload):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(payload)


def make_unique_tree(root, files, dirs, block):
    for index in range(files):
        name = root / f"d{index % dirs}" / f"f{index}"
        write_file(name, block(index))


def make_hardlink_tree(root, files, links, dirs, block):
    for index in range(files):
        base = root / f"d{index % dirs}" / f"f{index}"
        write_file(base, block(index))
        for link_index in range(1, links):
            target_dir = root / f"d{(index + link_index * 7) % dirs}"
            target_dir.mkdir(parents=True, exist_ok=True)
            alias = target_dir / f"h{index}_{link_index}"
            os.link(base, alias)


def verify_tree(zdu, root, links):
    counted = run_scan(zdu, root, [])
    if counted <= 0:
        raise AssertionError("fixture produced a non-positive total")

    explicit_counted = run_scan(zdu, root, ["--count-links"])
    if explicit_counted != counted:
        raise AssertionError("--count-links differs from the default")
    short_counted = run_scan(zdu, root, ["-l"])
    if short_counted != counted:
        raise AssertionError("-l differs from default count-links")

    deduplicated = run_scan(zdu, root, ["--no-count-links"])
    if links > 1:
        if counted != deduplicated * links:
            raise AssertionError(
                f"expected deduplicated={deduplicated} and count-links={counted} "
                f"to differ by exactly {links}x"
            )
    elif counted != deduplicated:
        raise AssertionError("--no-count-links changed a tree without hard links")
    return deduplicated, counted


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zdu", default="zig-out/bin/zdu", type=Path)
    parser.add_argument("--files", type=int, default=2000, help="distinct file inodes per tree")
    parser.add_argument("--links", type=int, default=4, help="directory entries per inode")
    parser.add_argument("--dirs", type=int, default=32, help="fixture subdirectories")
    parser.add_argument("--size", type=int, default=4096, help="bytes per file")
    parser.add_argument("--runs", type=int, default=11, help="timed iterations per mode")
    parser.add_argument("--warmups", type=int, default=2, help="warmup iterations per mode")
    parser.add_argument("--max-slowdown", type=float, default=1.25,
                        help="allowed deduplicated/default-count-links median CPU ratio")
    parser.add_argument("--json-report", type=Path, help="optional path for a JSON benchmark report")
    args = parser.parse_args()

    zdu = args.zdu.expanduser().resolve()
    if not zdu.is_file() or not os.access(zdu, os.X_OK):
        parser.error(f"scanner is not executable: {zdu}")
    if args.links < 1 or args.files < 1 or args.dirs < 1 or args.runs < 1:
        parser.error("files, links, dirs, and runs must be positive")
    if args.warmups < 0:
        parser.error("warmups must not be negative")

    def payload(index):
        # Deterministic, non-trivial data so small-file compression cannot
        # collapse different fixtures to different allocation classes.
        return hashlib.shake_128(index.to_bytes(8, "little")).digest(args.size)

    root = Path(tempfile.mkdtemp(prefix="zdu-links-perf-"))
    try:
        unique_root = root / "unique"
        linked_root = root / "linked"
        unique_root.mkdir()
        linked_root.mkdir()
        make_unique_tree(unique_root, args.files, args.dirs, payload)
        make_hardlink_tree(linked_root, args.files, args.links, args.dirs, payload)

        unique_deduplicated, unique_counted = verify_tree(zdu, unique_root, 1)
        linked_deduplicated, linked_counted = verify_tree(zdu, linked_root, args.links)
        print(
            "correctness: ok "
            f"(unique={unique_counted}, linked-deduplicated={linked_deduplicated}, "
            f"linked-count-links={linked_counted})"
        )
        report_data = {
            "parameters": {
                "files": args.files,
                "links": args.links,
                "dirs": args.dirs,
                "size": args.size,
                "runs": args.runs,
                "warmups": args.warmups,
                "max_slowdown": args.max_slowdown,
                "scanner": str(zdu),
            },
            "correctness": {
                "unique": unique_counted,
                "linked_deduplicated": linked_deduplicated,
                "linked_count_links": linked_counted,
            },
            "benchmarks": {},
        }

        for name, path in (("unique", unique_root), ("hardlinks", linked_root)):
            dedupe, counted = benchmark_pair(zdu, path, args.runs, args.warmups)
            dedupe_wall = statistics.median(item[0] for item in dedupe)
            counted_wall = statistics.median(item[0] for item in counted)
            dedupe_cpu = statistics.median(item[1] for item in dedupe)
            counted_cpu = statistics.median(item[1] for item in counted)
            ratio = dedupe_cpu / counted_cpu if counted_cpu else float("inf")
            report_data["benchmarks"][name] = {
                "deduplicated": {
                    "cpu_ms": round(dedupe_cpu, 3),
                    "wall_ms": round(dedupe_wall, 3),
                },
                "count_links": {
                    "cpu_ms": round(counted_cpu, 3),
                    "wall_ms": round(counted_wall, 3),
                },
                "cpu_ratio": round(ratio, 4),
            }
            print(
                f"{name}: dedupe cpu={dedupe_cpu:.1f}ms wall={dedupe_wall:.1f}ms "
                f"| count-links cpu={counted_cpu:.1f}ms wall={counted_wall:.1f}ms "
                f"| cpu ratio={ratio:.3f}"
            )
            if ratio > args.max_slowdown:
                if args.json_report:
                    args.json_report.write_text(json.dumps(report_data, indent=2) + "\n")
                raise SystemExit(
                    f"{name} deduplication is {ratio:.3f}x count-links CPU time "
                    f"(limit {args.max_slowdown:.3f}x)"
                )
        if args.json_report:
            args.json_report.write_text(json.dumps(report_data, indent=2) + "\n")
    finally:
        shutil.rmtree(root, ignore_errors=True)


if __name__ == "__main__":
    main()
