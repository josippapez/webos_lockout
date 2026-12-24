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
merge_list() { # <list> <copy from the TV>; the result replaces the copy
  local list=$1 theirs=$2 best='' least='' commit lines base
  base="$(dirname "$theirs")/base"
  cmp -s "$HERE/$list" "$theirs" && return
  for commit in $(git -C "$HERE" log --format=%H -- "$list" 2>/dev/null); do
    git -C "$HERE" show "$commit:$list" > "$base" 2>/dev/null || continue
    if cmp -s "$base" "$theirs"; then cp "$HERE/$list" "$theirs"; return; fi # never edited
    lines=$(diff -U0 "$base" "$theirs" | grep -c '^[-+][^-+]' || true)
    if [ -z "$best" ] || [ "$lines" -lt "$least" ]; then best=$commit; least=$lines; fi
  done
  if [ -z "$best" ]; then
    echo "    $list on the TV is not one we shipped: replaced, yours is kept as $list.old"
    cp "$theirs" "$theirs.old"; cp "$HERE/$list" "$theirs"; return
  fi
  git -C "$HERE" show "$best:$list" > "$base"
  git merge-file -q --union "$theirs" "$base" "$HERE/$list"
  echo "    $list: kept your changes ($least changed lines)"
}

cmd_install() {
  require_tv install
  local tmp list
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  echo "==> installing version $(cat "$HERE/VERSION") to $TV:$REMOTE"
  sshtv "mkdir -p $REMOTE; cd $REMOTE; tar cf - *.txt 2>/dev/null; true" > "$tmp/tv.tar"
  mkdir "$tmp/old" "$tmp/new"
  tar xf "$tmp/tv.tar" -C "$tmp/old" 2>/dev/null || true
  for list in "${LISTS[@]}"; do
    if [ -f "$tmp/old/$list" ]; then
      merge_list "$list" "$tmp/old/$list"
      cp "$tmp/old/$list" "$tmp/new/$list"
      if [ -f "$tmp/old/$list.old" ]; then cp "$tmp/old/$list.old" "$tmp/new/"; fi
    else
      cp "$HERE/$list" "$tmp/new/$list"
    fi
  done
  for list in "${SCRIPTS[@]}"; do cp "$HERE/tv/$list" "$tmp/new/"; done
  cp "$HERE/VERSION" "$HERE/settings.conf" "$tmp/new/"
  # Beside the old files first, then moved: the old script may still be running,
  # and a broken upload must not become the boot script.
  COPYFILE_DISABLE=1 tar cf - -C "$tmp/new" . | sshtv "set -e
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
