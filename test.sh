#!/bin/bash
# Builds cow_demo, runs it, dumps it with CRIU, restores it, and checks that
# every process still has correct memory. Prints how much memory is shared
# before the dump and after the restore, and how big the page images are.
# Usage: ./test.sh [megabytes] [children] [pages_per_child]
CRIU=${CRIU:-$HOME/criu/criu/criu}
MB=${1:-100}; KIDS=${2:-2}; TOUCH=${3:-0}
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$(mktemp -d)

fail() {
    echo "FAILED: $1"
    echo "Images and logs are in $OUT/img"
    exit 1
}

gcc -Wall -o "$HERE/cow_demo" "$HERE/cow_demo.c" || fail "compile"

setsid "$HERE/cow_demo" "$MB" "$KIDS" "$TOUCH" > "$OUT/demo.log" 2>&1 < /dev/null &
PARENT=$!

for i in $(seq 1 100); do
    [ "$(grep -c ready "$OUT/demo.log")" -ge $((KIDS + 1)) ] && break
    sleep 0.2
done
[ "$(grep -c ready "$OUT/demo.log")" -ge $((KIDS + 1)) ] || fail "demo did not start"
CHILDREN=$(pgrep -P "$PARENT" | tr '\n' ' ')

echo "== sharing before dump (pages mapped to the same physical page in all processes)"
sudo python3 "$HERE/pagemap_all.py" "$PARENT" $CHILDREN

echo "== dump"
mkdir "$OUT/img"
sudo "$CRIU" dump -t "$PARENT" -D "$OUT/img" -v4 -o dump.log || fail "dump (see dump.log)"
du -sh "$OUT/img"
ls -lh "$OUT"/img/pages-*.img

echo "== restore"
sudo "$CRIU" restore -D "$OUT/img" -d -v4 -o restore.log || fail "restore (see restore.log)"
sleep 1

echo "== sharing after restore"
sudo python3 "$HERE/pagemap_all.py" "$PARENT" $CHILDREN

echo "== memory check in every restored process"
sudo kill -USR1 "$PARENT" $CHILDREN
for i in $(seq 1 50); do
    [ "$(grep -c 'memory OK' "$OUT/demo.log")" -ge $((KIDS + 1)) ] && break
    sleep 0.2
done
grep memory "$OUT/demo.log"
[ "$(grep -c 'memory OK' "$OUT/demo.log")" -ge $((KIDS + 1)) ] || fail "memory check"

mkdir -p "$HERE/logs"
sudo cp "$OUT/img/dump.log" "$OUT/img/restore.log" "$HERE/logs/"
sudo chown "$USER" "$HERE"/logs/*.log
sudo kill "$PARENT" $CHILDREN 2>/dev/null
sudo rm -rf "$OUT"
echo "PASS"
