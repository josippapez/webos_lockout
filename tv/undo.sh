#!/bin/sh
# Reverts everything lockout.sh applied, and stops it from running at boot.
# Leaves the Homebrew Channel's own stubs, and other tools' work, alone.
set -u
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
DIR=/var/lib/webosbrew/lg-lockout
CHAIN=LG_LOCKOUT
OPTION_PREFS=/var/luna/preferences/option
MFI_FLAG=/tmp/mfi_key_requested
restart=

echo "reverting lg-lockout"
rm -f /var/lib/webosbrew/init.d/20-lg-lockout && echo "  boot hook: removed"

# The background part, the weekly check and the stand-in answers.
for pid in $(pgrep -f '(lg-lockout|lockout.sh) (late|update)') $(pgrep -f 'lg-lockout/answer.js'); do
  [ "$pid" = $$ ] || kill "$pid" 2>/dev/null
done
rm -f /tmp/lg-lockout.answer.*

# The mount table names the file each mount comes from. Only a mount of ours
# that is on top can go; newest first, for the ones in stacks.
top_of() { awk -v p="$1" '$5 == p { top = $4 } END { print top }' /proc/self/mountinfo; }
ours() { awk '$4 ~ /\/lg-lockout\/(stub-noop|services\/[^\/]*)$/ { print $5 }' /proc/self/mountinfo; }
removed=0; bus=
for path in $(ours | sort -u); do
  while :; do
    case $(top_of "$path") in */lg-lockout/stub-noop) ;; */lg-lockout/services/*) bus=1 ;; *) break ;; esac
    umount "$path" 2>/dev/null || umount -l "$path" 2>/dev/null || break
    removed=$((removed + 1))
  done
done
echo "  programs: $removed stubs unmounted"
[ -z "$(ours)" ] || restart=1
[ -n "$bus" ] && command -v ls-control >/dev/null && ls-control scan-services >/dev/null 2>&1
for unit in remotelogger service-logger contentminer nudge livepick rdxd uploadd voiceinput voiceconductor; do
  if command -v systemctl >/dev/null; then systemctl --no-block start "$unit.service" >/dev/null 2>&1
  elif command -v initctl >/dev/null; then initctl start "$unit" >/dev/null 2>&1 & fi
done

case $(top_of /etc/hosts) in
  */lg-lockout-hosts)
    umount /etc/hosts 2>/dev/null || umount -l /etc/hosts
    echo "  hosts: unmounted"
    # App jails got a copy of the list.
    for etc in /var/palm/jail/*/etc; do
      cd -P "$etc" 2>/dev/null && [ "$(pwd -P)" = "$etc" ] || continue
      [ -f hosts ] && [ ! -L hosts ] && grep -qF '# --- lg-lockout ---' hosts || continue
      new=$(mktemp .hosts.XXXXXX) || continue
      cat /etc/hosts > "$new" && chmod 644 "$new" && mv -f "$new" hosts || rm -f "$new"
    done
    cd / ;;
  *) if grep -qF '# --- lg-lockout ---' /etc/hosts; then restart=1; echo "  hosts: another tool's list is on top and has a copy of ours"; fi ;;
esac

for tool in iptables ip6tables; do
  command -v $tool >/dev/null || continue
  while $tool -C OUTPUT -j "$CHAIN" 2>/dev/null; do $tool -D OUTPUT -j "$CHAIN"; done
  $tool -F "$CHAIN" 2>/dev/null && $tool -X "$CHAIN" 2>/dev/null && echo "  $tool: $CHAIN removed"
done

if [ -e "$MFI_FLAG/lg-lockout" ]; then rm -f "$MFI_FLAG/lg-lockout"; rmdir "$MFI_FLAG" 2>/dev/null; fi

# Only the settings we switched, back to what they were: the backup can be
# months old.
for key in usageCare dbgLogUpload faultLogUpload; do
  if grep -q "\"$key\": *true" "$OPTION_PREFS.lg-lockout.bak" 2>/dev/null; then
    sed -i "s/\"$key\": *false/\"$key\":true/" "$OPTION_PREFS" && echo "  prefs: $key back on (counts from the next start)"
  fi
done

[ -z "$restart" ] || echo "restart the TV to finish"
echo "the files stay in $DIR; delete that folder to remove them too"
