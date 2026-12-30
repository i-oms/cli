## 5zc. The metrics tool (`tools/metrics/`)

What this machine did over time, without a daemon. A sheet tool (NOW, DAY, WEEK, MONTH,
FORECAST, PROCESSES, RECORDER) on `lib/rows.sh`. NOW measures by itself; the others read
what the recorder kept.

**Recorder.** `--sample` is run by crontab / Task Scheduler (`lib/sched.sh`, tag
`cli-toolbox-metrics`), every minute, on Windows every 5 because PowerShell needs seconds
(through `conhost.exe --headless`, so no window opens). It does not load `lib/tui.sh` and
costs about 30 ms on Linux. A second one that starts meanwhile leaves (`ut_lock`). The
first sample only stores counters; rates start with the second. Two within 2 seconds count
as one; with `--prom FILE` it waits for a running one and writes that result (`last`).  `MET_STATE` moves the data
folder; it is refused with Task Scheduler, which cannot pass it on.

**From raw to series.** `lin_raw` (one awk over `/proc`, plus `df`), `mac_raw`, `win_raw`
print the same tab-separated lines: `T` time, `U` CPU ticks, `G` gauge, `C` counter,
`B` busy time, `V` volume, `P` / `Q` processes. `DELTA_AWK` compares two readings and
prints `S` series, `M` and `N` (the 5 busiest and 5 largest programs). Names only, never
arguments: these hold passwords.

**`state/`** (git-ignored, mode 700): `DAY.tsv` (`epoch series value`), `DAY.5m`, `DAY.1h`
(`epoch series average lowest highest`), `DAY.top`, `prev` (the last raw reading),
`recorder` (`minutes raw fine keep`), `forecast`, `lock`. Days are UTC. `tidy` averages a
day after `MET_RAW` (2) and `MET_FINE` (14) days and drops it after `MET_KEEP` (400). Days
are counted by the recorded days after them, not by the clock alone, so a clock that jumps
ahead deletes nothing; a day written again after the clock went back is merged.
`forecast` is written every hour, one volume per line: `mountpoint percent per-day days
fit used size hours drop-at`, `-` for unknown, days `-1` for never. Health reads it.

**Forecast.** A straight line through at most 14 days of hours; it starts again when a
volume fell by more than 10 points. Below 24 hours it says "too early", with a fit
below 50 % it is a rough guess that raises no alarm. A volume that is full now is
critical; a read-only one without free space is an image (composefs, erofs) and is left out.
One `--sample` as root in the folder of another user leaves files that user cannot append to.

**Verbs:** `record-on [MINUTES]`, `record-off`. **`--check`:** `record disk cpu memory
steal`, over `MET_SUSTAIN` minutes or three intervals, whichever is longer. **Fixtures:** `MET_FIXTURES=DIR` with `os`, `now`, `raw1`, `raw2`, `state/`.

**awk here must be portable:** mawk wants parentheses around `>` and `?:` in `print`;
`read` with IFS=tab joins empty fields, so files write `-` for nothing.

**Limits.** A program that starts and ends between two samples is not listed. Times
before a change of summer time are off by an hour. cron on macOS may need Full Disk
Access. Load is not recorded on Windows.

**Verified** (2026-12-29): Debian 12 and bash 3.2 with busybox (sampling, 40 days of made
data, compaction, a full disk, restart, twelve samples at once), the screen through tmux
(22 checks), Windows 11 (`--list`, one `--sample`, a headless start). Not run: macOS, a
recorder that ran for days, Task Scheduler over a real night.
