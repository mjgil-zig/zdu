# zdu

[![CI](https://github.com/mjgil-zig/zdu/actions/workflows/ci.yaml/badge.svg)](https://github.com/mjgil-zig/zdu/actions/workflows/ci.yaml)

A low-memory disk usage analyzer with an interactive TUI and a scriptable CLI.

## Installation

### macOS and Linux

```bash
curl -fsSL https://mjgil.com/zdu/install.sh | bash
```

The default install directory is `~/.local/bin`. Use `bash -s -- --no-modify-path`
in the install command to leave shell startup files alone.

### Windows

```powershell
irm https://mjgil.com/zdu/install.ps1 | iex
```

The default install directory is `%LOCALAPPDATA%\Programs\zdu\bin`. The
installer adds the chosen directory to the user PATH. To skip the PATH change,
run the standalone [`install.ps1`](install.ps1) with `-NoModifyPath`.

[GitHub Releases](https://github.com/mjgil-zig/zdu/releases/latest) also provides
archives and SHA-256 checksums for x86-64 and ARM64 on Windows, Linux, and macOS.
The installers verify the archive before replacing an existing executable.

## Performance

### Speed and correctness checks

Run the deterministic hard-link fixture check and interleaved timing comparison
after a release build:

```bash
zig build -Doptimize=ReleaseFast
python3 perf-links.py --zdu zig-out/bin/zdu
```

The script verifies default, `-l/--count-links`, and `--no-count-links` totals
and reports median child CPU time and wall time. GitHub CI runs the same check
on the Linux x86_64 release build with a smaller fixture and wider threshold.
The job summary contains the timing table and the workflow uploads
`perf-links.json` / `perf-links.txt` as a `zdu-perf-<sha>` artifact for 90 days
so results can be compared from workflow history.

### Memory Usage

`zdu --no-tui` used about **2 MiB of peak resident memory** on Apple Silicon
macOS. The table shows the median of seven runs per fixture with a release-mode
build, measured using `/usr/bin/time -lp`.

| Scan fixture | Peak resident memory |
|---|---:|
| 10,000 empty files | 1.81 MiB |
| 100,000 empty files | 1.81 MiB |
| 1,000,000 empty files | 1.75 MiB |
| 32,000 top-level directories with a warm serial cache (`--cache-ttl 600`) | 1.84 MiB |

The TUI keeps the entries for the current directory and its parent views in
the navigation history. The default serial TUI fills directory totals in place
as the initial scan progresses.

## CLI Reference

```
Usage: zdu [options] [path]

Options:
  -h, --help              Show this help message and exit
  -v, --version           Show version and exit
  --no-tui                Print total size and exit (no interactive UI)
  --format <human|json>   Output format for --no-tui (default: human)
  --max-depth <n>         Limit recursion depth
  --show-hidden           Include dotfiles in output
  --summarize             Show totals only (default for --no-tui)
  --no-count-links        Count each hard-linked inode once in fresh scans
  -l, --count-links       Count hard links per path (default)
  --cache-ttl [seconds]   Trust cached stats within TTL (default 60s if no value)
  --refresh-cache         Recompute and rewrite cache entries
  --parallel              Enable parallel directory scanning
  --jobs, -j <n>          Number of parallel workers (implies --parallel)
  --bench                 Run benchmark and exit
```

`--max-depth` and `--show-hidden` apply to plain `--no-tui` scans. With a positive
`--cache-ttl`, `--refresh-cache`, or `--parallel` (including `--jobs`), headless
scans traverse the full tree and include hidden entries.

Hard links are counted per path by default, matching earlier releases;
`-l`/`--count-links` makes that explicit. `--no-count-links` counts each
hard-linked inode once across directories in fresh headless and library scans.
Headless scans using `--no-count-links` run fresh without reading or writing
persistent cache records so deduplicated totals cannot mix with cached per-path
totals. The interactive TUI currently uses the default path counting.

In JSON output, `total_size` is in bytes. Depending on the build and available
filesystem metadata, file sizes come from allocated blocks or apparent file
lengths. `total_dirs` counts directories below the root in a plain scan. Cached
and parallel summaries count the root as well.

### Examples

**Interactive TUI (default)**
```bash
zdu
zdu /home/user/git
```

**Quick size check**
```bash
zdu --no-tui /home/user/git
# 17.2M
```

**JSON output**
```bash
zdu --no-tui --format json /home/user/git
# {
#   "total_size": 18022400,
#   "total_files": 1423,
#   "total_dirs": 87
# }
```

**Limit recursion depth**
```bash
zdu --no-tui --max-depth 2 /home/user/git
```

**Include hidden files**
```bash
zdu --no-tui --show-hidden /home/user/git
```

**Benchmark mode**
```bash
zdu --bench /home/user/git
```

This prints `worker_thread_ms` for the recursive walker and `stack_machine_ms`
for the explicit-stack walker to stderr. Both durations are in milliseconds.

## Cache behavior

ZDU stores recursive sizes, file and directory counts, expiry times, and cache
generations in `user.zdu.dir_stats.v4`. It uses extended attributes on Linux
and macOS and NTFS alternate data streams on Windows. Directories with their
original cache generation can fall back to older v3 records or size-only v2
records when the v4 record is absent.

Plain `--no-tui` scans bypass the metadata cache. The TUI normally recomputes
totals on startup and writes directory records from the bottom up when the
filesystem supports them. During default serial navigation, it uses cached
subdirectory totals and displays unknown totals for missing or expired records.

A positive `--cache-ttl` lets TUI startup and headless scans reuse unexpired
subtree totals. The value sets the lifetime of newly written records. Existing
records use their stored expiry. The flag defaults to 60 seconds when given
without a value. A zero TTL gives records written by a scan no time-based expiry.

### Keeping the cache warm

`--refresh-cache` recomputes totals from the filesystem and writes fresh cache
records. The following cron example refreshes every 30 minutes with a 35-minute
TTL. Adjust the executable and scan paths for your installation.

```cron
*/30 * * * * /usr/local/bin/zdu --no-tui --refresh-cache --cache-ttl 2100 /path/to/scan >/dev/null 2>&1
```

## Delete behavior

Once the TUI shows the complete confirmation prompt, press uppercase `Y` or
`Enter` to confirm. Press lowercase `n` or `Esc` to cancel. ZDU checks the
selected entries before starting permanent deletion. During deletion, `Esc`
requests cancellation. Items already removed stay deleted.

When any entries are removed, ZDU attempts to invalidate cached totals for the
containing directory and its filesystem ancestors. The TUI rescans the current
directory and reloads affected parent views when you return to them.

## Parallel cache refresh

With multiple workers, `--parallel` starts with immediate child directories and
can split nested subtrees across workers. Available cached file counts help the
scheduler prioritize larger subtrees. Workers can also split subtrees when the
queue has spare capacity. Parent totals are written after their scanned children
finish.

`--parallel`, `--jobs`, and `--refresh-cache` apply to both headless scans and TUI
startup and directory navigation.

```bash
zdu --no-tui --parallel --jobs 8 --refresh-cache --cache-ttl 1800 /path/to/scan
```

```bash
zdu --parallel --jobs 8 --refresh-cache --cache-ttl 1800 /path/to/scan
```

## Library API

In Zig, `zdu.scan()` returns totals, elapsed time, and an error count.
`zdu.scanAndFormat()` can stream per-entry output to a writer when
`.summarize = false`.
