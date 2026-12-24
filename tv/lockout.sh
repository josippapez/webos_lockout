#!/bin/sh
# webos_lockout: blocks LG's tracking on a rooted webOS TV. Runs at boot from
# /var/lib/webosbrew/init.d, and is safe to run again.
# https://github.com/josippapez/webos_lockout
#
# The address list and the IP drops are in place before this returns. The rest
# (stubs, stopping services, app jails, clock, weekly check) runs on its own as
# "lockout.sh late", so the next boot hook does not wait for it.
#
#   lockout.sh          apply everything
#   lockout.sh update   look for new addresses now
#   lockout.sh stubs    print the programs the settings replace with a stub
#
# How services are stubbed, answered for and kept out of jails, and the AirPlay
# fix, follow Life's Good Without Spying (LGWS), MIT, Copyright (c) 2026 Lewis
# Wood: https://github.com/lewisdoesstuff/lifesgoodwithoutspying

set -u
# The boot hook's PATH is not exported, so timeout could not find ls-control.
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

DIR=/var/lib/webosbrew/lg-lockout
SETTINGS=$DIR/settings.conf
LOG=$DIR/lockout.log
HOSTS=/etc/hosts
MARKER='# --- lg-lockout ---'
CHAIN=LG_LOCKOUT
STUB=$DIR/stub-noop
OVERRIDES=$DIR/services
JAILS=/var/palm/jail
BUS_SERVICES=/usr/share/luna-service2/services.d
OPTION_PREFS=/var/luna/preferences/option
MFI_FLAG=/tmp/mfi_key_requested
REPO=josippapez/webos_lockout
LGWS=lewisdoesstuff/lifesgoodwithoutspying
LGWS_HOOK=/var/lib/webosbrew/init.d/50-lifesgoodwithoutspying

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG"; }
have() { command -v "$1" >/dev/null 2>&1; }

# Whether this is a real folder of root's that nobody else can write to.
only_root_writes() {
  [ -d "$1" ] && [ ! -L "$1" ] &&
    [ "$(ls -ldn "$1" | awk '{ print substr($1, 6, 1) substr($1, 9, 1) $3 }')" = "--0" ]
}

# Everything this script leaves for later runs until the next restart. Not in
# /tmp: any app can put a link there under a name we are about to write to.
private_folder() {
  RUN=/run/lg-lockout
  if ! only_root_writes /run || { ! mkdir -m 700 $RUN 2>/dev/null && ! only_root_writes $RUN; }; then
    RUN=$DIR/run
    mkdir -m 700 "$RUN" 2>/dev/null || only_root_writes "$RUN" || { log "ERROR: no folder that only root can write to"; exit 1; }
  fi
  HOSTS_BUILD=$RUN/lg-lockout-hosts
  ANSWER=$RUN/lg-lockout.answer
}

on() { # <setting> <value when it is not in the file>
  value=$(sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([a-z]*\).*/\1/p" "$SETTINGS" 2>/dev/null | tail -n 1)
  [ "${value:-$2}" = on ]
}

# --- What the settings turn on -------------------------------------------

# Programs replaced by a stub that exits at once. These only track, log and
# suggest; nothing on the TV needs them.
STUBBED="remotelogger service-logger contentminer nudge acr2 sportsalarm"
UNITS="remotelogger service-logger contentminer nudge"
# Stubbed services other programs still call, and then wait for (answer.js).
ANSWERED=
LISTS="domains.txt domains-extra.txt wildcard-bases.txt patterns.txt"
# Groups of LGWS's lists for the weekly check. Never 50-thinq: the ThinQ app
# must not lose more than it has.
LGWS_GROUPS="10-smartad 30-dashboard 40-telemetry 45-sdp"

if on block_lg_content off; then
  LISTS="$LISTS domains-content.txt"
  LGWS_GROUPS="$LGWS_GROUPS 32-lgrecommends 35-wiselg 60-galleryplus 80-lgchannels"
fi
if on block_tv_updates off; then
  LISTS="$LISTS domains-updates.txt"
  LGWS_GROUPS="$LGWS_GROUPS 90-updates"
fi
# LGWS, when it is installed, stubs ad and voice programs by its own settings.
# A service that is called and never answers hangs its caller, so without node
# to answer for them those stay as they are.
if [ ! -e "$LGWS_HOOK" ]; then
  if on block_ad_programs off; then
    STUBBED="$STUBBED adoverlay-service livepick rdxd uploadd com.webos.app.livepick com.webos.app.livepick-full"
    UNITS="$UNITS livepick rdxd uploadd"
    if have node; then ANSWERED="admanager"; fi
  fi
  if on block_voice off; then
    STUBBED="$STUBBED voiceinput_network voiceinput_preprocessor voiceinput_hidraw voiceinput_sound voiceclick nlpmanager performer com.webos.app.voice"
    if have node; then ANSWERED="$ANSWERED voiceconductor voiceinput"; UNITS="$UNITS voiceinput voiceconductor"; fi
  fi
  STUBBED="$STUBBED $ANSWERED"
fi

# --- Before returning: address list, IP drops, settings ------------------

# Makes a hosts file out of the lists and prints how many names it blocks. One
# awk for everything: a sed for each name took 14 s of every boot. It stops at
# a file it cannot open, so it only gets the ones that are there.
#
# IPv6 lines use "::", as Glasshouse's do. Its boot hook copies our lines into
# its own table, and dropped "::1" lines for names it also handles.
build_hosts() { # <file to write> <hosts file to start from> <list> ...
  out=$1; shift
  awk -v out="$out" -v marker="$MARKER" '
    function block(h) {
      h = tolower(h)
      if (h in seen) return
      seen[h] = 1; total++
      print "0.0.0.0 " h > out
      print ":: " h > out
    }
    FILENAME == ARGV[1] { print > out; next }
    FNR == 1 { list = FILENAME; sub(/.*\//, "", list)
      if (!started++) print "\n" marker "\n# Made at boot by lockout.sh from the lists in its folder." > out }
    { sub(/#.*/, ""); gsub(/[ \t\r]/, "") }
    !length($0) { next }
    list == "prefixes.txt" { prefix[++n] = $0; next }
    list == "patterns.txt" { for (i = 1; i <= n; i++) { h = $0; gsub(/[{]p[}]/, prefix[i], h); block(h) }; next }
    { block($0) }
    list == "wildcard-bases.txt" { for (i = 1; i <= n; i++) block(prefix[i] "." $0) }
    END { print total + 0 }
  ' "$@"
  chmod 644 "$out" # every program reads the list
}

# The weekly names were picked for the settings of that time. After a change
# they wait for the next check.
weekly_names_fit() { [ "$(cut -d' ' -f4- "$DIR/lgws-check" 2>/dev/null)" = "$LGWS_GROUPS" ]; }

# The file the visible /etc/hosts comes from, as the mount table names it.
hosts_top() { awk '$5 == "/etc/hosts" { top = $4 } END { print top }' /proc/self/mountinfo; }

# nsswitch.conf has "hosts:files ... dns", so /etc/hosts is asked before DNS.
stage_hosts() {
  set --
  # shellcheck disable=SC2086
  for f in prefixes.txt $LISTS; do
    if [ -r "$DIR/$f" ]; then set -- "$@" "$DIR/$f"; else log "hosts: ERROR $f missing, going on without it"; fi
  done
  [ $# -gt 0 ] || return
  if [ -r "$DIR/domains-lgws.txt" ] && weekly_names_fit; then set -- "$@" "$DIR/domains-lgws.txt"; fi

  if grep -qF "$MARKER" "$HOSTS"; then
    # Ours is in place already. Write the new list into it, unless Glasshouse
    # or LGWS put its own on top, which has a copy of ours. The list of an older
    # version is in /tmp: ours goes on top of it.
    in_place=
    case $(hosts_top) in
      */lg-lockout/lg-lockout-hosts | */lg-lockout/run/lg-lockout-hosts) in_place=1 ;;
      */lg-lockout-hosts) ;;
      *)
        log "hosts: already applied; another tool's list is on top, so changes count from the next start"
        [ -s "$HOSTS_BUILD" ] || awk -v marker="$MARKER" '$0 == marker { on = 1 } on { print }' "$HOSTS" > "$HOSTS_BUILD"
        return ;;
    esac
    awk -v marker="$MARKER" '$0 == marker { exit } { print }' "$HOSTS" > "$HOSTS_BUILD.base"
    count=$(build_hosts "$HOSTS_BUILD.new" "$HOSTS_BUILD.base" "$@")
    if [ "${count:-0}" -gt 0 ] && if [ -n "$in_place" ]; then cat "$HOSTS_BUILD.new" > "$HOSTS"
        else mv -f "$HOSTS_BUILD.new" "$HOSTS_BUILD" && mount --bind "$HOSTS_BUILD" "$HOSTS"; fi; then
      log "hosts: list replaced, $count domains blocked"
    else log "hosts: ERROR list not replaced"; fi
    rm -f "$HOSTS_BUILD.new" "$HOSTS_BUILD.base"
    return
  fi

  count=$(build_hosts "$HOSTS_BUILD" "$HOSTS" "$@")
  if [ "${count:-0}" -gt 0 ] && mount --bind "$HOSTS_BUILD" "$HOSTS"; then
    log "hosts: bind-mounted, $count domains blocked"
  else
    log "hosts: ERROR not applied (${count:-0} names)"
  fi
}

ips() { sed -n "s/^[[:space:]]*\($1\).*/\1/p" "$DIR/ips.txt"; } # <pattern>

drop_one_by_one() { # <iptables or ip6tables> <address> ...
  tool=$1; shift
  "$tool" -N "$CHAIN" 2>/dev/null
  "$tool" -F "$CHAIN" 2>/dev/null || return 1
  "$tool" -C OUTPUT -j "$CHAIN" 2>/dev/null || "$tool" -I OUTPUT 1 -j "$CHAIN" || return 1
  for ip in "$@"; do "$tool" -A "$CHAIN" -d "$ip" -j DROP || return 1; done
}

# LG addresses that programs use without DNS. One restore call sets the chain
# up, or empties and refills it.
stage_iptables() {
  if [ ! -r "$DIR/ips.txt" ]; then log "iptables: ERROR ips.txt missing"; return; fi
  if ! have iptables; then log "iptables: not on this TV"; return; fi
  v4=$(ips '[0-9][0-9]*\.[0-9./]*')
  jump="-I OUTPUT 1 -j $CHAIN"
  iptables -C OUTPUT -j "$CHAIN" 2>/dev/null && jump=
  # shellcheck disable=SC2086
  if { have iptables-restore &&
      { echo '*filter'; echo ":$CHAIN - [0:0]"; echo "$jump"
        for ip in $v4; do echo "-A $CHAIN -d $ip -j DROP"; done; echo COMMIT; } |
        iptables-restore --noflush 2>/dev/null; } || drop_one_by_one iptables $v4 2>/dev/null; then
    log "iptables: $CHAIN active with $(echo "$v4" | grep -c .) DROP rules"
  else
    log "iptables: ERROR rules not applied"
  fi
  # The shipped list has no IPv6 address, and many TVs have no IPv6 filter.
  v6=$(ips '[0-9a-fA-F]*:[0-9a-fA-F:/]*')
  # shellcheck disable=SC2086
  if [ -n "$v6" ] && have ip6tables; then drop_one_by_one ip6tables $v6 2>/dev/null || log "iptables: no IPv6 filter on this TV"; fi
}

# luna-send returns nothing over SSH, so the file is edited. The backup, made
# once, is what undo.sh goes back to.
stage_prefs() {
  [ -f "$OPTION_PREFS" ] || return
  [ -f "$OPTION_PREFS.lg-lockout.bak" ] || cp "$OPTION_PREFS" "$OPTION_PREFS.lg-lockout.bak"
  for key in usageCare dbgLogUpload faultLogUpload; do
    grep -q "\"$key\": *true" "$OPTION_PREFS" || continue
    sed -i "s/\"$key\": *true/\"$key\":false/" "$OPTION_PREFS" && log "prefs: set false: $key"
  done
}

# --- Late: everything that can wait --------------------------------------

# Runs a command for at most 10 seconds. Older BusyBox wants "timeout -t 10".
limited() {
  if [ -z "${LIMIT+x}" ]; then
    LIMIT=
    if timeout 1 true 2>/dev/null; then LIMIT="timeout 10"
    elif timeout -t 1 true 2>/dev/null; then LIMIT="timeout -t 10"; fi
  fi
  $LIMIT "$@"
}

# The paths on stdin whose top mount is not a stub yet, ours or LGWS's. Binding
# again would stack mounts, and copies spread to every shared jail.
not_stubbed() {
  awk '
    NR == FNR { top[$5] = $4; next }
    top[$0] !~ /\/(stub-noop|lifesgoodwithoutspying\.stub)$/ { print }
  ' /proc/self/mountinfo -
}

# Every copy of the programs to stub: the TV's own, or ($1 = jails) those in the
# app jails that are set up now.
programs() {
  if [ "$1" = jails ]; then set -- "$JAILS"/*/usr; else set -- /usr; fi
  for usr in "$@"; do
    [ -d "$usr" ] || continue
    for name in $STUBBED; do
      for path in "$usr/sbin/$name" "$usr/bin/$name"; do
        if [ -f "$path" ]; then echo "$path"; fi
      done
    done
  done
}

stub() {
  not_stubbed | while read -r path; do
    mount --bind "$STUB" "$path" || log "stubs: ERROR could not stub $path"
  done
}

stop_units() {
  if have systemctl; then
    # shellcheck disable=SC2086
    systemctl --no-block stop $UNITS 2>/dev/null
  elif have initctl; then # webOS 4 and older
    for unit in $UNITS; do limited initctl stop "$unit" >/dev/null 2>&1; done
  fi
}

stage_stubs() {
  [ -x "$STUB" ] || { printf '#!/bin/sh\nexit 0\n' > "$STUB"; chmod 755 "$STUB"; }
  # The TV's own first: a jail that shares /usr gets those binds by itself.
  programs host | stub
  programs jails | stub
  stop_units
  paths=$(programs host; programs jails)
  for signal in TERM KILL; do
    # shellcheck disable=SC2012
    pids=$(ls -l /proc/[0-9]*/exe 2>/dev/null | awk -v paths="$paths" '
      BEGIN { n = split(paths, p, "\n"); for (i = 1; i <= n; i++) want[p[i]] = 1 }
      { for (i = 1; i < NF; i++) if ($i == "->" && ($(i + 1) in want)) { split($(i - 1), part, "/"); print part[3] } }')
    [ -n "$pids" ] || break
    # shellcheck disable=SC2086
    kill -$signal $pids 2>/dev/null
    sleep 1
  done
  log "stubs: $(echo "$paths" | grep -c .) programs stubbed"
}

# Services the bus starts through the jailer get a fresh /usr without our stubs,
# so their service file is pointed at the stub and the bus reads it again.
stage_jailed_services() {
  have ls-control || return
  changed=
  # An Exec we already replaced no longer names the jailer, so it is not listed.
  for file in $(awk -v paths="$(programs host)" '
      BEGIN { n = split(paths, p, "\n"); for (i = 1; i <= n; i++) want[p[i]] = 1 }
      /^Exec=([^ ]*\/)?jailer / && ($NF in want) { print FILENAME }
    ' "$BUS_SERVICES"/*.service 2>/dev/null); do
    name=${file##*/}
    mkdir -p "$OVERRIDES"
    sed "s#^Exec=.*#Exec=$STUB#" "$file" > "$OVERRIDES/$name" &&
      mount --bind "$OVERRIDES/$name" "$file" && changed="$changed $name"
  done
  [ -n "$changed" ] || return
  if limited ls-control scan-services >/dev/null 2>&1; then
    log "stubs: bus reread$changed"
  else
    log "stubs: ERROR the bus did not reread$changed"
  fi
}

# Answers for one stubbed service. The bus can hold the real one's name for a
# moment, so a failed start is tried again.
answer() {
  service=com.webos.service.$1
  [ -f "/usr/sbin/$1" ] || return
  if [ -f "$ANSWER.$1" ] && kill -0 "$(cat "$ANSWER.$1")" 2>/dev/null; then return; fi
  pgrep -f "answer.js $service" >/dev/null && return # from an older version
  (
    tries=0
    while [ $tries -lt 20 ]; do
      NODE_PATH=/usr/lib/nodejs node "$DIR/answer.js" "$service" 2>"$ANSWER.$1.err"
      tries=$((tries + 1))
      sleep 5
    done
    log "answers: ERROR gave up on $service: $(tail -n 1 "$ANSWER.$1.err")"
  ) &
  echo $! > "$ANSWER.$1"
}

# AirPlay asks LG for a key once per power-on and fails to pair while it waits
# for the blocked answer. The key is on the TV already. This flag means "asked";
# as a folder with something in it, LG's rm cannot take it away.
#
# Any app can put something else under this name. That is moved aside whole:
# deleting what is in a folder of someone else's could be led elsewhere.
stage_airplay() {
  if ! only_root_writes "$MFI_FLAG"; then
    if [ -e "$MFI_FLAG" ] || [ -L "$MFI_FLAG" ]; then
      aside=$(mktemp -d /tmp/lg-lockout-aside.XXXXXX) && mv -f "$MFI_FLAG" "$aside/"
      rm -f "$aside/${MFI_FLAG##*/}" 2>/dev/null || rmdir "$aside/${MFI_FLAG##*/}" 2>/dev/null
      rmdir "$aside" 2>/dev/null
    fi
    mkdir -m 755 "$MFI_FLAG" || { log "airplay: ERROR could not set the flag"; return; }
  fi
  [ -e "$MFI_FLAG/lg-lockout" ] || mkdir "$MFI_FLAG/lg-lockout"
}

# LG copies /etc/hosts into an app's jail when it sets the jail up, so a jail
# from before this boot's list has the old one. A jail belongs to its app, which
# can change anything in it at any moment. So go in, check where that led, and
# never write to a file there: the copy is finished in a folder only root can
# enter, on the same disk, and then moved over the old one in one step.
stage_jail_hosts() {
  copied=0
  only_root_writes "$JAILS" || return
  ready=$(mktemp -d "$JAILS/.lg-lockout.XXXXXX") || return
  disk=$(stat -c %d "$ready" 2>/dev/null)
  for etc in "$JAILS"/*/etc; do
    cd -P "$etc" 2>/dev/null && [ "$(pwd -P)" = "$etc" ] || continue
    [ -f hosts ] && [ ! -L hosts ] || continue
    cmp -s "$HOSTS" hosts && continue
    # From another disk a move would be a copy.
    if [ -z "$disk" ] || [ "$(stat -c %d .)" != "$disk" ]; then log "jails: $etc is on another disk, left as it is"; continue; fi
    cat "$HOSTS" > "$ready/hosts" && chmod 644 "$ready/hosts" || continue
    # Not into a folder a link leads to. Older BusyBox has no mv -T.
    if mv -fT "$ready/hosts" hosts 2>/dev/null || ln -fn "$ready/hosts" hosts; then copied=$((copied + 1)); fi
    rm -f "$ready/hosts"
  done
  cd /
  rm -rf "$ready"
  log "jails: hosts list copied into $copied"
}

# Recordings and results of voice and content recognition left on the TV. Not in
# an app's own folders: the app could swap one for a link while we delete.
stage_purge() {
  found=$(find /var/log /tmp /var/run -maxdepth 3 -type d ! -user root -prune -o -type f \
    ! -name 'lg-lockout*' ! -name 'lifesgoodwithoutspying*' \
    \( -iname '*acr*' -o -iname '*voice*' -o -iname '*alphonso*' -o -iname '*stt*' \) \
    -print -exec rm -f {} \; 2>/dev/null)
  [ -z "$found" ] || log "purge: removed $(echo "$found" | tr '\n' ' ')"
}

# A TV without a clock battery starts in 2023 and gets the time from LG's
# nextlgsdp.com, mostly before this script runs. When the network comes up
# later than that, the block would leave it in 2023, where no secure connection
# works. Then take the time from NTP, waiting up to 10 minutes for the network.
clock_wrong() { [ "$(date +%Y)" -lt 2026 ]; }
stage_clock() {
  clock_wrong || return
  if ! have node; then log "clock: ERROR wrong, and this TV has no node to set it"; return; fi
  tries=0
  while clock_wrong && [ $tries -lt 60 ]; do
    if now=$(node "$DIR/clock.js" 2>/dev/null); then
      # "sdp" is LG's name for network time: with it the time counts as valid.
      limited luna-send -n 1 luna://com.webos.service.systemservice/clock/setTime \
        "{\"utc\":$now,\"source\":\"sdp\",\"available\":true}" >/dev/null 2>&1
      if clock_wrong; then date -u -s "@$now" >/dev/null; fi
      log "clock: was wrong, set from NTP"
      return
    fi
    tries=$((tries + 1))
    sleep 10
  done
  if clock_wrong; then log "clock: ERROR no NTP answer, still wrong"; fi
}

# --- Weekly check --------------------------------------------------------
#
# New names from the lists of LGWS's latest release go into domains-lgws.txt,
# for the next start. That file is replaced as a whole, so a name LGWS drops
# goes away again; the other lists are never changed.
#
# What comes back is not trusted: it is only ever read as text by awk, only
# plain host names are taken, and an update that looks wrong is refused whole.
# A new version of webos_lockout is only announced, never installed.

MAX_BYTES=200000 # a list is 5 KB today
MAX_NEW=150
# Never added, whatever a list says: a name with one of these as a part of it
# (netflix.com, api.nuvio.tv), or one under these domains.
NEVER_PART="localhost local apple icloud google youtube netflix spotify amazon
  primevideo amazonvideo disney disneyplus hbo hbomax max stremio strem nuvio
  tmdb themoviedb metahub open-meteo github webosbrew"
NEVER_UNDER="lgthinq.com lgtviot.com ntp.org githubusercontent.com mzstatic.com
  cdn-apple.com aaplimg.com apple-dns.net googleapis.com gstatic.com
  googleusercontent.com googlevideo.com gvt1.com gvt2.com ytimg.com ggpht.com
  youtu.be youtube-nocookie.com android.com nflxvideo.net nflxext.com
  nflximg.net nflximg.com nflxso.net scdn.co spotifycdn.com amazonaws.com
  cloudfront.net media-amazon.com ssl-images-amazon.com aiv-cdn.net
  aiv-delivery.net pv-cdn.net disney-plus.net bamgrid.com dssott.com
  discomax.com hbomaxcdn.com tmdb.org"

# Gets an https address into a file. One that is cut short, too big, not there
# or from a server without a valid certificate fails.
fetch() { # <address> <file>
  { curl -q -sS --fail --proto =https --connect-timeout 10 -m 30 -A curl "$1" 2>"$2.err"; echo $? > "$2.rc"; } | head -c $((MAX_BYTES + 1)) > "$2"
  if [ "$(wc -c < "$2")" -gt $MAX_BYTES ]; then why="${1##*/} is too big"; return 1; fi
  if [ "$(cat "$2.rc")" != 0 ]; then why="${1##*/}: $(head -n 1 "$2.err" | cut -c1-150)"; return 1; fi
}

get_update() { # fills $work; leaves the reason in $why when it fails
  # The newest release sends us on to .../releases/tag/<version>.
  tries=0
  until tag=$(curl -q -sS --fail --proto =https --connect-timeout 10 -m 30 -A curl -o /dev/null \
      -w '%{redirect_url}' "https://github.com/$LGWS/releases/latest" 2>"$work/err"); do
    tries=$((tries + 1))
    if [ $tries -ge 4 ]; then why=$(head -n 1 "$work/err" | cut -c1-150); return 1; fi
    sleep 30
  done
  case $tag in "https://github.com/$LGWS/releases/tag/v"[0-9]*) ;; *) why="no release found"; return 1 ;; esac
  tag=${tag##*/}
  case $tag in *[!v0-9.]*) why="odd release name"; return 1 ;; esac
  for group in $LGWS_GROUPS; do
    fetch "https://raw.githubusercontent.com/$LGWS/$tag/app/init/blocklist.d/$group.txt" "$work/$group" || return 1
    if [ -n "$(tail -c 1 "$work/$group")" ]; then why="$group.txt is cut short"; return 1; fi
  done

  # What our own lists already block.
  set --
  for f in prefixes.txt $LISTS; do
    [ -r "$DIR/$f" ] && set -- "$@" "$DIR/$f"
  done
  build_hosts "$work/own" /dev/null "$@" >/dev/null
  set --
  for group in $LGWS_GROUPS; do set -- "$@" "$work/$group"; done
  awk -v part="$NEVER_PART" -v under="$NEVER_UNDER" -v facts="$work/facts" '
    function host(h,  i, l, n) {
      if (length(h) > 253 || h !~ /^[a-z0-9][a-z0-9.-]*\.[a-z][a-z]+$/ || h ~ /\.\.|\.-|-\./) return 0
      n = split(h, l, "."); for (i = 1; i <= n; i++) if (length(l[i]) > 63) return 0
      return 1
    }
    function never(h,  i, l, n, tail) {
      n = split(h, l, "."); for (i = 1; i <= n; i++) if (l[i] in parts) return 1
      for (i = n; i > 0; i--) { tail = l[i] (i < n ? "." tail : ""); if (tail in unders) return 1 }
      return 0
    }
    BEGIN {
      n = split(part, a, /[ \n]+/); for (i = 1; i <= n; i++) parts[a[i]] = 1
      n = split(under, a, /[ \n]+/); for (i = 1; i <= n; i++) unders[a[i]] = 1
    }
    FILENAME == ARGV[1] { if ($1 == "0.0.0.0") own[$2] = 1; next }
    { sub(/#.*/, ""); gsub(/^[ \t]+|[ \t\r]+$/, "") }
    !length($0) { next }
    { h = tolower($0) }
    !host(h) { junk[FILENAME]++; next }
    { good[FILENAME]++ }
    h in seen { next }
    { seen[h] = 1; total++ }
    h in own { next }
    never(h) { kept = kept " " h; next }
    { print h }
    END {
      for (i = 2; i < ARGC; i++) if (!good[ARGV[i]] || junk[ARGV[i]] > good[ARGV[i]]) { bad = ARGV[i]; sub(/.*\//, "", bad) }
      print "total=" total + 0 > facts; print "bad=" bad > facts; print "kept=" kept > facts
    }
  ' "$work/own" "$@" | sort > "$work/names"
}

newer() { # <version> <version>: whether the first is newer
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
    for (i = 1; i <= n; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0)
    exit 1
  }'
}

check_version() {
  fetch "https://raw.githubusercontent.com/$REPO/main/VERSION" "$work/VERSION" || return
  newest=$(head -n 1 "$work/VERSION")
  case $newest in '' | *[!0-9.]* | ????????????*) return ;; esac
  echo "$newest" > "$DIR/newest"
}

stage_update() { # weekly: only when the last good check is a week old
  state=$DIR/lgws-check # "<time of the last good check> <names LGWS had> <release> <groups>"
  now=$(date +%s); last=0; had=0
  if weekly_names_fit; then read -r last had _ < "$state"; fi
  if [ "${1:-}" = weekly ] && [ "$now" -ge "$last" ] && [ $((now - last)) -lt 604800 ]; then return; fi
  if clock_wrong; then log "update: not checked, the clock is wrong"; return; fi
  if ! have curl; then log "update: not checked, this TV has no curl"; return; fi
  work=$(mktemp -d /tmp/lg-lockout-update.XXXXXX) || return
  trap 'rm -rf "$work"' EXIT
  why=
  list=$DIR/domains-lgws.txt
  if get_update; then
    total=$(sed -n 's/^total=//p' "$work/facts"); bad=$(sed -n 's/^bad=//p' "$work/facts"); kept=$(sed -n 's/^kept=//p' "$work/facts")
    sed -n '/^[^#]/p' "$list" 2>/dev/null | sort > "$work/old"
    added=$(awk 'FILENAME == ARGV[1] { old[$1] = 1; next } !($1 in old)' "$work/old" "$work/names")
    new=$(printf '%s' "$added" | grep -c .)
    if [ -z "$total" ]; then why="the lists could not be read"
    elif [ -n "$bad" ]; then why="$bad.txt does not look like a list"
    elif [ $((total * 2)) -lt "$had" ]; then why="LGWS went from $had names to $total"
    elif [ "$new" -gt $MAX_NEW ]; then why="$new new names at once is more than $MAX_NEW"
    fi
  elif [ -z "$why" ]; then why="no answer"
  fi
  (check_version) # on its own, so it leaves $why alone
  if [ -n "$why" ]; then log "update: nothing changed: $why"; return; fi
  [ -z "$kept" ] || log "update: never blocked, left out:$(echo "$kept" | cut -c1-500)"
  if cmp -s "$work/old" "$work/names"; then
    log "update: LGWS $tag has nothing new"
  else
    { echo "# Names from the lists of Life's Good Without Spying (github.com/$LGWS,"
      echo "# MIT, Copyright (c) 2026 Lewis Wood) that the other lists here lack."
      echo "# lockout.sh replaces this file by itself: put your own names in domains.txt."
      cat "$work/names"; } > "$list.new" || return
    mv "$list.new" "$list"
    log "update: LGWS $tag, $new new, $(wc -l < "$work/names" | tr -d ' ') in all, from the next start: $(printf '%s' "$added" | head -n 20 | tr '\n' ' ')"
  fi
  echo "$now $total $tag $LGWS_GROUPS" > "$state"
}

# --- Message on the TV ---------------------------------------------------

# What is really in force now, or what is missing. It looks at the live state,
# after Glasshouse or LGWS has put its own list on top.
stage_notice() {
  want=$(awk '/^0\.0\.0\.0 / { n++ } END { print n + 0 }' "$HOSTS_BUILD" 2>/dev/null)
  live=$(awk 'FILENAME == ARGV[1] { if ($1 == "0.0.0.0") ours[$2] = 1; next }
    $1 == "0.0.0.0" && !($2 in live) { live[$2] = 1; n++ }
    END { for (h in ours) if (!(h in live)) gone++; print n + 0, gone + 0 }' "$HOSTS_BUILD" "$HOSTS" 2>/dev/null)
  gone=${live#* }; live=${live% *}; missing=
  if [ "${want:-0}" -eq 0 ] || [ "${gone:-1}" -ne 0 ]; then missing="address list"; fi
  if have iptables && ! iptables -C OUTPUT -j "$CHAIN" 2>/dev/null; then missing="$missing${missing:+, }LG servers"; fi
  if [ -n "$(programs host | not_stubbed)" ]; then missing="$missing${missing:+, }tracking programs"; fi
  # Say so the first time a changed script, list or setting is in use.
  version=$(cat "$DIR/lockout.sh" "$SETTINGS" "$DIR"/*.txt "$DIR"/*.js 2>/dev/null | md5sum | cut -c1-12)
  word=is
  if [ -f "$DIR/version" ] && [ "$version" != "$(cat "$DIR/version")" ]; then word="was updated and is"; fi
  if [ -z "$missing" ]; then text="Privacy blocking $word on: $live addresses."; echo "$version" > "$DIR/version"
  else text="Privacy blocking has a problem: $missing."; fi
  if [ -s "$DIR/newest" ] && newer "$(cat "$DIR/newest")" "$(cat "$DIR/VERSION" 2>/dev/null)"; then
    text="$text Version $(cat "$DIR/newest") is out: github.com/$REPO"
  fi
  log "notice: $text"
  on show_message on || return
  limited luna-send -a webosbrew -n 1 luna://com.webos.notification/createToast \
    "{\"sourceId\":\"webosbrew\",\"message\":\"$text\"}" >/dev/null 2>&1
}

# -------------------------------------------------------------------------

case ${1:-} in stubs) ;; *) private_folder ;; esac
case ${1:-} in
  notice) stage_notice; exit ;;
  update) stage_update "${2:-}"; exit ;;
  stubs) programs host; exit ;;
  jails) stage_jail_hosts; exit ;; # for undo.sh
  late)
    stage_airplay
    if [ -e "$LGWS_HOOK" ]; then
      # Let LGWS place its stubs first: it would put them on top of ours.
      log "stubs: ad and voice programs are left to Life's Good Without Spying"
      sleep 5; tries=0
      while pgrep -f nospy-apply.sh >/dev/null && [ $tries -lt 60 ]; do sleep 2; tries=$((tries + 1)); done
    fi
    stage_stubs
    stage_jailed_services
    for name in $ANSWERED; do answer "$name"; done
    stage_jail_hosts
    if [ ! -e "$LGWS_HOOK" ] && on block_voice off; then stage_purge; fi
    log "=== lockout late part done ==="
    # Home is up and other tools have added their lists by a minute after
    # power-on.
    ( while read -r up _ < /proc/uptime && [ "${up%.*}" -lt 60 ]; do sleep 2; done; stage_notice ) &
    notice=$!
    stage_clock
    wait $notice
    if on check_weekly on; then sh "$0" update weekly; fi
    exit ;;
  '') ;;
  *) echo "usage: $0 [update|stubs|notice]" >&2; exit 2 ;;
esac

read -r began _ < /proc/uptime
log "=== lockout start (pid $$) ==="
stage_hosts
stage_iptables
stage_prefs
set -- sh "$0" late
if have nice; then set -- nice -n 5 "$@"; fi
if have setsid; then set -- setsid "$@"; fi
"$@" </dev/null >>"$LOG" 2>&1 &
read -r ended _ < /proc/uptime
log "=== lockout done, up $began to $ended s; the rest runs in the background ==="
