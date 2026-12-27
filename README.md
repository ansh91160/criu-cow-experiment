# CRIU copy-on-write experiment

A small experiment that shows how much CRIU writes to disk when a process
and its children share memory through copy-on-write (COW).

## Why

After `fork()`, the Linux kernel does not copy a child's memory. Parent and
children point to the same physical pages until one of them writes to a page.
CRIU dumps each process separately, so pages that the kernel still shares are
saved once per process. I wanted to measure that gap, as a starting point for
the "Optimize COW memory dumping" idea on CRIU's GSoC ideas page.

## What it does

`cow_demo` fills a block of private memory, forks children and waits.
`test.sh` runs the whole experiment with one command:

1. build `cow_demo` and start it detached (`setsid`)
2. count how many pages are backed by the same physical page in every process
3. dump the process tree with CRIU and print the size of the page images
4. restore it, count shared pages again
5. send `SIGUSR1` so every restored process checks its own memory

The test prints `PASS` only if every process reports `memory OK`.

## Requirements

- Linux with CRIU built from source (default path `~/criu/criu/criu`,
  override with `CRIU=/path/to/criu ./test.sh`)
- `gcc`, `python3`, `sudo`

## Run

```
./test.sh [megabytes] [children] [pages_per_child]
./test.sh 100 2 0      # 100 MB, 2 children, children never write
./test.sh 100 2 100    # each child rewrites 100 pages after fork()
./test.sh 100 4 0      # 4 children
```

`pages_per_child` makes every child rewrite that many pages with the value
they already hold. The data does not change, but the kernel gives each child
its own physical copy of those pages. This is the negative control for the
sharing check.

`test.sh` keeps `dump.log` and `restore.log` of the last run in `logs/`
(ignored by Git).

## Results

| Run | Pages shared before dump | Page images | Pages shared after restore | Memory check |
|---|---|---|---|---|
| `100 2 0` | 25600 / 25600 | 3 x 101M = 301M | 25600 | OK (3 processes) |
| `100 2 100` | 25500 / 25600 | 3 x 101M = 301M | 25600 | OK (3 processes) |
| `100 4 0` | 25600 / 25600 | 5 x 101M = 501M | 25600 | OK (5 processes) |

The 100 MB block is 25600 pages of 4096 bytes. "Shared" means the page has the
same physical page number in `/proc/<pid>/pagemap` for every process.

## What the measurements show

- **The kernel keeps one copy.** For the 100 MB region, `/proc/<pid>/smaps`
  shows `Shared_Dirty: 102400 kB` and `Private_*: 0 kB` in the parent and in a
  child, and Pss is about a third of Rss (34133 kB with 3 processes).
- **CRIU writes one copy per process.** Each process gets its own
  `pages-N.img` of about 101M, so the images grow with the number of processes
  (301M for 3, 501M for 5) while real memory use stays at about 100 MB.
- **The copies are almost identical.** In the 2-children run, `pages-1.img` and
  `pages-2.img` differ in 38 bytes out of about 105 million. The differing
  bytes are in 4 pages: page 3 is the heap page, page 25621 is in the stack,
  and I have not identified the other two.
- **The sharing check detects unshared pages.** When each child rewrote 100
  pages, the count dropped from 25600 to 25500. A child's `smaps` showed
  `Private_Dirty: 400 kB`, which is 100 pages of 4 kB.
- **Restore rebuilds the sharing.** After restore all 25600 pages are shared
  again, even in the run where 100 pages per child had been separate physical
  copies. Those copies had identical contents. This fits a comment in
  `criu/mem.c` saying restore decides which pages are COW by comparing page
  contents, but I have only read the comment, not the function.

## What I read in CRIU

- `should_dump_page()` in `criu/mem.c` decides, for one page of one process,
  whether it must be dumped. It looks only at that process's own pagemap
  entry. It does not ask whether the page is also mapped by another process
  that has already been dumped.
- `check_cow_vmas()` and `prepare_cow_vmas_for()` in the same file match a
  child's memory regions with its parent's at restore time.
- `PE_PARENT` in `criu/include/pagemap.h` ("pages are in parent snapshot")
  already lets a pagemap entry point to data stored elsewhere. I think it is
  used for incremental dumps, which is a different kind of "parent". I have not
  read how it works.

## How CRIU is used

```
criu dump -t <parent pid> -D <dir> -v4 -o dump.log [--shell-job] [--leave-running]
criu restore -D <dir> -d -v4 -o restore.log
```

- `-t`: root of the process tree to dump (the children come with it)
- `-D`: directory for the image files
- `-v4 -o`: verbose log written to a file, which is what I read when
  something fails
- `--shell-job`: needed when the process is attached to my terminal
- `--leave-running`: keep the original processes alive after the dump
- `restore -d`: restore in the background

## A failure I hit

I started `./cow_demo 100 2` in my terminal and dumped it without
`--shell-job`. `criu dump` exited with 1 and printed:

```
Task attached to shell terminal. Consider using --shell-job option.
```

The log is only readable by root (CRIU ran under `sudo`), so I read it with
`sudo grep -n Error dump.log`:

```
Error (criu/tty.c:1831): tty: Found dangling tty with sid 7254 pgid 8316 (pts) on peer fd 0.
Error (criu/cr-dump.c:2034): Dumping FAILED.
```

The first `Error` line is the cause, the last one is only the summary.
`ps -o pid,sid,pgid,tty,cmd` showed that the demo (pgid 8316) was in the same
session and on the same terminal as my shell (sid 7254), and the shell was not
part of the tree I asked CRIU to dump. Adding `--shell-job` fixed it (exit 0).
`test.sh` avoids the problem by starting the demo with `setsid`.

## Open questions

- Should a dump detect shared pages by physical page number (cheap, but the
  100 pages in the second run would still be written three times) or by
  comparing contents (catches those too, costs CPU time)?
- Reading page numbers from `/proc/<pid>/pagemap` seems to need privileges.
  What does that mean for unprivileged dumps?
- How would restore know that a page is shared if the image of a child no
  longer contains it?

## Files

- `cow_demo.c`: the demo process
- `pagemap_all.py`: counts pages that map the same physical page in all given processes
- `test.sh`: runs the whole experiment

## Setup

Ubuntu 24.04 VM on Apple Silicon, kernel 6.8.0-155-generic, CRIU `criu-dev`
at 6d76544a1.
