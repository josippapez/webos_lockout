#!/usr/bin/env bash
# Runs every test in a throwaway container with a made-up TV in it. Needs
# Docker, Podman or Apple's container, and the network for the images.
# Usage: tests/run.sh [boot|update]. The two can run at the same time.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit
for engine in docker podman container; do command -v $engine >/dev/null && break; done
failed=0
run() { # <image> <script> [scenario]
  echo "== $2 ${3:-} on $1"
  $engine run --rm --cap-add ALL -v "$PWD:/repo:ro" "$1" sh "/repo/tests/$2" "${3:-}" || failed=1
}
what=${1:-all}
if [ "$what" != update ]; then
  # alpine:3.9 has the older BusyBox 1.29.
  for image in alpine:3.16 alpine:3.9; do
    for scenario in defaults all-on glasshouse lgws bare-tv planted early upgrade; do run $image boot.sh $scenario; done
  done
fi
[ "$what" = boot ] || run alpine:3.16 update.sh
if [ $failed = 0 ]; then echo "all passed"; else echo "FAILED"; fi
exit $failed
