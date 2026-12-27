#!/usr/bin/env python3
# Count how many pages of a process tree's largest memory region are backed
# by the same physical page in every process (i.e. still shared after fork).
#
# Usage: sudo python3 pagemap_all.py <pid> [<pid> ...]
#
# Reads /proc/<pid>/pagemap. Physical page numbers are normally hidden from
# unprivileged users, so this was run with sudo.
# The region is taken from the first pid's /proc/<pid>/maps.
import sys, struct
pids = [int(p) for p in sys.argv[1:]]
best = None
for line in open(f"/proc/{pids[0]}/maps"):
    s, e = [int(x, 16) for x in line.split()[0].split("-")]
    if best is None or e - s > best[1] - best[0]:
        best = (s, e)
n = (best[1] - best[0]) // 4096
data = []
for pid in pids:
    with open(f"/proc/{pid}/pagemap", "rb") as f:
        f.seek(best[0] // 4096 * 8)
        data.append(struct.unpack(f"{n}Q", f.read(n * 8)))
mask = (1 << 55) - 1
same = sum(1 for i in range(n) if len({d[i] & mask for d in data}) == 1 and data[0][i] >> 63 & 1)
print("pages in region:", n)
print("pages with the same pfn in all processes:", same)
