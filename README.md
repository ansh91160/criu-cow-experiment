# CRIU copy-on-write experiment

A process fills 100 MB of private memory, forks children and waits.

| Children | Pages images after dump |
|---|---|
| 2 | 301M |
| 4 | 501M |

With 2 children, after restore each process had Rss 103268 kB and Pss 34230 kB.

## Run

```
gcc -Wall -O2 cow_demo.c -o cow_demo
setsid ./cow_demo 100 2 </dev/null >out.log 2>&1 &
mkdir dump
sudo criu dump -t $(pgrep -o -x cow_demo) -D dump -v4 -o dump.log
sudo du -ch dump/pages-*.img
sudo criu restore -D dump -d -v4 -o restore.log
```

Setup: Ubuntu 24.04 VM on Apple Silicon, kernel 6.8.0-155-generic,
CRIU criu-dev at 6d76544a1.

## What I learned

The experiment showed that Linux uses copy-on-write (COW) to let the parent and its children share physical memory after fork().After restore, this is reflected in the PSS values: each of the three processes had about 34 MB of proportional memory, suggesting that they shared roughly 100 MB of resident memory in total. However, the CRIU page-image size increased from approximately 301 MB to 501 MB when the number of children increased from two to four, suggesting that the dump stored substantially more page data as the number of processes grew.
