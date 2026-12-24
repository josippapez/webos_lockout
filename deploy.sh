#!/usr/bin/env bash
# Puts the lockout on a rooted LG webOS TV over SSH.
# Usage: ./deploy.sh [install|apply|verify|undo|status|logs]
# TV_HOST says which TV: root@<its address>, or a name from ~/.ssh/config.
set -euo pipefail

TV="${TV_HOST:-c5}"
REMOTE=/var/lib/webosbrew/lg-lockout
HOOK=/var/lib/webosbrew/init.d/20-lg-lockout
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LISTS=(domains.txt domains-extra.txt domains-content.txt domains-updates.txt ips.txt wildcard-bases.txt prefixes.txt patterns.txt)
SCRIPTS=(lockout.sh verify.sh undo.sh sockets.py answer.js clock.js)

sshtv() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$TV" "$@"; }

require_tv() {
  if ! sshtv true 2>/dev/null; then
    echo "cannot reach '$TV' over SSH with a key." >&2
    echo "say which TV:         TV_HOST=root@192.168.1.20 $0 $*" >&2
    echo "a key with password:  ssh-add <your key> first" >&2
    exit 1
  fi
}

# Someone may have edited a list on the TV. Find the shipped version that is
# closest to it, and put the edits on top of the new one.
merge_list() { # <list> <folder>: from <folder>/old and this repo to <folder>/new
  local list=$1 old="$2/old/$1" new="$2/new/$1" base="$2/base" best='' least='' commit lines
  cp "$HERE/$list" "$new"
  if [ ! -s "$old" ] || cmp -s "$new" "$old"; then return; fi
  for commit in $(git -C "$HERE" log --format=%H -- "$list" 2>/dev/null); do
    git -C "$HERE" show "$commit:$list" > "$base" 2>/dev/null || continue
    if cmp -s "$base" "$old"; then return; fi # never edited
    lines=$(diff -U0 "$base" "$old" | grep -c '^[-+][^-+]' || true)
    if [ -z "$best" ] || [ "$lines" -lt "$least" ]; then best=$commit; least=$lines; fi
  done
  if [ -z "$best" ]; then
    echo "    $list on the TV is not one we shipped: replaced, yours is kept as $list.old"
    cp "$old" "$new.old"; return
  fi
  git -C "$HERE" show "$best:$list" > "$base"
  git merge-file -q -p --union "$old" "$base" "$HERE/$list" > "$new"
  echo "    $list: kept your changes ($least changed lines)"
}

cmd_install() {
  require_tv install
  local tmp list
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  echo "==> installing version $(cat "$HERE/VERSION") to $TV:$REMOTE"
  mkdir "$tmp/old" "$tmp/new"
  # Only what is in the lists comes from the TV, never file names or links.
  for list in "${LISTS[@]}"; do
    sshtv "f=$REMOTE/$list; if [ -f \$f ] && [ ! -L \$f ]; then cat \$f; fi" > "$tmp/old/$list"
    merge_list "$list" "$tmp"
  done
  for list in "${SCRIPTS[@]}"; do cp "$HERE/tv/$list" "$tmp/new/"; done
  cp "$HERE/VERSION" "$HERE/settings.conf" "$tmp/new/"
  # Beside the old files first, then moved: the old script may still be running,
  # and a broken upload must not become the boot script.
  COPYFILE_DISABLE=1 tar cf - -C "$tmp/new" . | sshtv "set -e
    mkdir -p $REMOTE
    rm -rf $REMOTE/new; mkdir $REMOTE/new; cd $REMOTE/new; tar xf - 2>/dev/null
    for f in ${LISTS[*]} ${SCRIPTS[*]} VERSION settings.conf; do [ -s \$f ]; done
    sh -n lockout.sh; sh -n undo.sh; sh -n verify.sh
    chown 0:0 *; chmod 644 *; chmod 755 *.sh *.py
    if [ -f ../settings.conf ]; then rm settings.conf; fi
    mv -f * ..; cd ..; rmdir new; sync"
  echo "==> registering boot hook $HOOK"
  sshtv "mkdir -p ${HOOK%/*} && ln -sf $REMOTE/lockout.sh $HOOK && ls -l $HOOK"
  echo "==> done. './deploy.sh apply' turns it on now, or restart the TV."
  echo "    settings: $REMOTE/settings.conf on the TV"
}

cmd_apply()  { require_tv apply; echo "==> applying"; sshtv "$REMOTE/lockout.sh; tail -6 $REMOTE/lockout.log"; }
cmd_verify() { require_tv verify; sshtv "$REMOTE/verify.sh"; }
cmd_undo()   { require_tv undo; sshtv "$REMOTE/undo.sh"; }
cmd_logs()   { require_tv logs; sshtv "tail -40 $REMOTE/lockout.log"; }

cmd_status() {
  require_tv status
  echo "TV:        $TV ($(sshtv 'cat /etc/starfish-release'))"
  echo "installed: $(sshtv "[ -x $REMOTE/lockout.sh ] && echo yes, version \$(cat $REMOTE/VERSION 2>/dev/null || echo 1) || echo no")"
  echo "boot hook: $(sshtv "[ -L $HOOK ] && echo yes || echo no")"
  echo "init.d:"; sshtv 'ls -l /var/lib/webosbrew/init.d/' | sed 's/^/  /'
}

case "${1:-install}" in
  install) cmd_install ;;
  apply)   cmd_apply ;;
  verify)  cmd_verify ;;
  undo)    cmd_undo ;;
  status)  cmd_status ;;
  logs)    cmd_logs ;;
  *) echo "usage: $0 [install|apply|verify|undo|status|logs]" >&2; exit 2 ;;
esac
