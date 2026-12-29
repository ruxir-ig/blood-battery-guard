# Five optimization rounds

Starting point: `f1aced7`. Each round builds on what the earlier ones kept.
Alerts, polling, settings, output and the command line did not change.

## Result

| | Before | After | Floor measured |
|---|---|---|---|
| Replay, peak memory (300,000 lines) | 11,560 KiB | 4,232 KiB | |
| Replay, time (same file) | 38.3 ms | 32.2 ms | |
| On-battery poll, CPU | 29.2 us | 27.6 us (paired ratio 0.90) | 19.7 us, bare C loop reading three files |
| AC poll, CPU | 68.9 us | 66.0 us (0.98, within noise) | 59.9 us, bare C loop reading one file |
| `--status` | 397 us | 393 us (0.99, within noise) | 206 us, empty C program |
| Idle memory (RSS) | 2,616 KiB | 2,616 KiB | 1,868 KiB, C program that only waits |
| Switches in 30 s | 10 | 10 | 10, one per poll |

Only replay memory (-63%) comes near an 80% gain. The idle loop has little left
to remove: most of its cost is waking up and the kernel answering the reads.

## Protocol

- Blood 0.0.25, 12 performance cores, other work running on the machine. Clock
  speed moved between runs, so compare ratios, not absolute times from different
  rounds.
- Polls: CPU time from `/proc/PID/schedstat` over 2.5 s at a 0.1 s interval, all
  builds at the same moment on their own core, cores rotated over 6 rounds. The
  ratio is the median of same-round ratios. At the default 3 s interval the CPU
  is colder and each poll costs more.
- One-shot runs: builds alternated on one core; medians of 4 to 8 batches, each
  of 40 to 60 runs for `--status` and 5 for replay.
- On-battery polls used a simulated power supply directory on tmpfs. AC polls
  read the real adapter. All runs were dry runs with no notifications. Nothing
  here measures energy use.
- Correctness: output, errors and exit status compared with the starting build on
  8,000 random replays (over half malformed) and 94 inputs around and beyond the
  read size, by file and pipe. Alerts compared with the original Python guard on
  300 random traces (2,542 events). No differences, after allowing for the known
  "60 min" and "1 h 00 min" wording.

## Rounds

1. **Sampling. Kept, on-battery poll ratio 0.93.** Stored energy is only used in
   a load warning, so it is read only when a recent sample is at least 75% of the
   threshold.
   - Rejected: reading everything from the battery's one `uevent` file. 205 us,
     against about 2 us for each separate value.
   - Rejected: keeping the files open. A C model put it at ratio 0.72 on AC, but
     a file that is replaced would be read stale for as long as the guard runs.

2. **Startup and `--status`. Kept, ratio 0.99, about the size of the noise.** On
   AC the stored energy is not read, and a battery that was just listed is not
   looked up again: 89 to 85 system calls.
   - Where the time goes: of 327,000 user instructions in `--version`, about
     186,000 are the dynamic loader and libc. About 126,000 are Blood's runtime
     searching the environment for its own settings at the first heap allocation.
     Neither can be changed from this repository.
   - Rejected: dropping the standard library's process and sleep code, which pull
     in its thread pool. Stubbing out both saved 156 KiB and 2.6% of `--status`.
     The real version needs hand-written, unsafe process spawning.

3. **Replay memory. Kept, 11,540 to 4,244 KiB, time ratio 0.99.** Input is read
   in 64 KiB pieces and only whole lines are passed on, so memory no longer grows
   with the input, only with the events found. A bad line is still reported
   before anything is printed, and invalid text still takes priority over it.

4. **Replay CPU. Kept, time ratio 0.95.** Fields are found with the standard byte
   search instead of a loop over every character.
   - Rejected: a double-ended queue for the averaging window. Ratio 1.02.
   - Rejected: a shortcut for parsing short decimals. The output was identical,
     but it was slower than the standard parser: ratio 1.11, or 1.08 without the
     field change.
   - Not tried: a running sum for the average. It would round differently and
     could move a warning that sits exactly on the threshold.

5. **Binary footprint. Nothing kept; `--opt s` stays.** Ratios are to `--opt s`.

   | Build | Size | Idle RSS | Replay | `--status` |
   |---|---|---|---|---|
   | `--opt s` | 484 kB | 2,616 KiB | 1.00 | 1.00 |
   | `--opt s --lto full` | 456 kB | 2,592 KiB | 1.09 | 0.99 |
   | `--opt z` | 436 kB | 2,568 KiB | 1.24 | 1.03 |
   | `--opt z --lto full` | 396 kB | 2,536 KiB | 1.24 | 1.02 |
   | `--opt 2` | 608 kB | 2,740 KiB | 0.90 | 1.01 |
   | `--opt 2 --lto full` | 625 kB | 2,776 KiB | 0.89 | not run |

   LTO also needs `lld`. A minimal Blood program that only waits uses 1,920 KiB,
   so at most about 700 KiB of the guard's memory is its own code, the standard
   library it uses and its data.

## What is left

- Fewer reads per poll would mean keeping files open, or less information.
- Lower memory would need a static build (no musl files here to try one) or a
  standard library whose process code does not bring in the thread pool.
- Replay time is spread over field handling, the guard's rules and number
  parsing. No single part is large enough to bring an 80% gain.
