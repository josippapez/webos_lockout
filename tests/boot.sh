# Runs inside a container (see run.sh): a made-up TV, then one scenario.
D=/var/lib/webosbrew/lg-lockout
HOOKS=/var/lib/webosbrew/init.d
PREFS=/var/luna/preferences/option
BUS=/usr/share/luna-service2/services.d
SIX="remotelogger service-logger contentminer nudge acr2 sportsalarm"
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }
finish() { [ $fails = 0 ] || { echo "--- log"; cat $D/lockout.log; }; exit $fails; }

# --- the TV ---
mkdir -p $D $HOOKS $BUS /var/luna/preferences
for name in $SIX admanager adoverlay-service livepick rdxd uploadd voiceinput voiceinput_network voiceconductor voiceclick nlpmanager performer keepme; do cp /bin/busybox /usr/sbin/$name; done
for app in one two; do
  mkdir -p /var/palm/jail/$app/usr/sbin /var/palm/jail/$app/etc
  cp /bin/busybox /var/palm/jail/$app/usr/sbin/nudge
  cp /bin/busybox /var/palm/jail/$app/usr/sbin/admanager
  echo old > /var/palm/jail/$app/etc/hosts
done
mkdir /var/palm/jail/evil; ln -s /etc /var/palm/jail/evil/etc
printf '[D-BUS Service]\nName=x\nExec=/usr/bin/jailer -t native -i x -p /usr /usr/sbin/performer\nType=dynamic\n' > $BUS/performer.service
echo '{"usageCare":true,"dbgLogUpload":true,"faultLogUpload":false,"other":1}' > $PREFS
cp $PREFS /tmp/prefs0
mock() { cat > /usr/sbin/$1; chmod +x /usr/sbin/$1; }
for name in systemctl ls-control luna-send; do printf '#!/bin/sh\necho "%s $*" >> /tmp/calls\n' $name | mock $name; done
mock iptables <<'M'
#!/bin/sh
echo "iptables $*" >> /tmp/calls; T=/tmp/chain
case "$1 $2" in
  "-N "*) [ ! -e $T ] && : > $T ;;
  "-F "*) [ -e $T ] && : > $T ;;
  "-X "*) rm $T ;;
  "-C "*) [ -e $T.jump ] ;;
  "-I "*) : > $T.jump ;;
  "-D "*) rm $T.jump ;;
  "-A "*) echo "$4" >> $T ;;
  "-S "*) sed 's/.*/-A x -d & -j DROP/' $T ;;
esac
M
mock iptables-restore <<'M'
#!/bin/sh
: > /tmp/chain
while read -r a b c d _; do case $a in -I) : > /tmp/chain.jump ;; -A) echo "$d" >> /tmp/chain ;; esac; done
M
mock node <<'M'
#!/bin/sh
echo "node $*" >> /tmp/calls
case "$1" in *clock.js) date +%s ;; *) sleep 1000 ;; esac
M
mount --make-rshared /
# The message waits until a minute after power-on; this TV is past that.
echo '100.00 100.00' > /tmp/uptime; mount --bind /tmp/uptime /proc/uptime
cp /etc/hosts /tmp/hosts0
mounts0=$(wc -l < /proc/self/mountinfo)

# --- helpers ---
copy_files() { cp /repo/*.txt /repo/VERSION /repo/settings.conf /repo/tv/* $D/; chmod +x $D/*.sh; ln -sf $D/lockout.sh $HOOKS/20-lg-lockout; }
set_on() { for s in "$@"; do sed -i "s/^$s=.*/$s=on/" $D/settings.conf; done; }
idle() { # until the background part has said its piece
  starts=$((starts + 1)); n=0
  while [ "$(grep -c ' notice: ' $D/lockout.log)" -lt $starts ] && [ $n -lt 90 ]; do sleep 1; n=$((n + 1)); done
  sleep 1
}
starts=0
start() { : > /tmp/calls; $HOOKS/20-lg-lockout; rc=$?; idle; }
blocked() { grep -qx "0.0.0.0 $1" /etc/hosts; }
stubbed() { [ "$(wc -c < "$1")" -lt 100 ]; }
all_stubbed() { for n in "$@"; do stubbed /usr/sbin/$n || return 1; done; }
none_stubbed() { for n in "$@"; do ! stubbed /usr/sbin/$n || return 1; done; }
mounts() { wc -l < /proc/self/mountinfo; }
stacked() { awk '$4 ~ /stub/ { print $5 }' /proc/self/mountinfo | sort | uniq -d | grep -q .; }
logged() { grep -q "$1" $D/lockout.log; }
# An app that swaps every new file in its jail for a link before it is used.
lose_races() {
  echo safe > /tmp/victim.jail
  mock mktemp <<'M'
#!/bin/sh
f=$(/bin/busybox mktemp "$@") || exit
case $(pwd) in /var/palm/jail/*) rm "$f"; ln -s /tmp/victim.jail "$f" ;; esac
echo "$f"
M
}
undone() {
  check "undo: address list as it was" 'cmp -s /etc/hosts /tmp/hosts0'
  check "undo: no mount left" '[ "$(mounts)" = "$mounts0" ]'
  check "undo: IP drops gone" '[ ! -e /tmp/chain ] && [ ! -e /tmp/chain.jump ]'
  check "undo: LG settings as they were" '[ "$(cat $PREFS)" = "$(cat /tmp/prefs0)" ]'
  check "undo: boot hook gone, AirPlay flag gone" '[ ! -e $HOOKS/20-lg-lockout ] && [ ! -e /tmp/mfi_key_requested ]'
  check "undo: jails have the plain list" '! grep -q lg-lockout /var/palm/jail/one/etc/hosts'
  check "undo: nothing of ours runs" '! pgrep -f "answer.js|lockout" >/dev/null'
}

case $1 in
defaults)
  copy_files; start
  check "returns 0" '[ $rc = 0 ]'
  check "tracking names blocked, on IPv6 too" 'blocked hr.nextlgsdp.com && blocked eic.ads.lgtvcommon.com && grep -qx ":: hr.nextlgsdp.com" /etc/hosts'
  check "update servers and Content Store are not" '! blocked su.lge.com && ! blocked snu.lge.com && [ "$(sed "s/#.*//" $D/domains-content.txt $D/domains-updates.txt | while read -r h; do [ -n "$h" ] && blocked "$h" && echo "$h"; done)" = "" ]'
  check "the six tracking programs are stubbed" 'all_stubbed $SIX && stubbed /var/palm/jail/one/usr/sbin/nudge'
  check "ad and voice programs are not" 'none_stubbed admanager adoverlay-service livepick rdxd uploadd voiceinput voiceconductor performer keepme && ! stubbed /var/palm/jail/one/usr/sbin/admanager'
  check "no stand-in answers, bus left alone" '! grep -q "^node\|ls-control" /tmp/calls && ! ls $D/services 2>/dev/null'
  check "IP drops in place" '[ "$(wc -l < /tmp/chain)" = 2 ] && [ -e /tmp/chain.jump ]'
  check "jails got the list, a linked etc did not" 'cmp -s /etc/hosts /var/palm/jail/two/etc/hosts && [ "$(ls /etc/.hosts* 2>/dev/null)" = "" ]'
  check "LG settings: only ours switched" '[ "$(cat $PREFS)" = "{\"usageCare\":false,\"dbgLogUpload\":false,\"faultLogUpload\":false,\"other\":1}" ]'
  check "every user can read the list, only root the folder it is in" '[ "$(stat -c %a /etc/hosts)" = 644 ] && [ "$(stat -c %a%u /run/lg-lockout)" = 7000 ]'
  check "message says it is on" 'grep -q "createToast.*Privacy blocking is on: [0-9]* addresses" /tmp/calls'
  before=$(mounts); start
  check "second run adds no mounts" '[ "$(mounts)" = "$before" ] && ! stacked'
  echo extra.example.net >> $D/domains.txt; echo 9.9 > $D/newest; start
  check "a changed list counts right away" 'blocked extra.example.net && blocked hr.nextlgsdp.com'
  check "message tells of the change and the new version" 'grep -q "was updated and is on.*Version 9.9 is out" /tmp/calls'
  echo 1.9 > $D/newest; sed -i s/^show_message=.*/show_message=off/ $D/settings.conf; start
  check "an older version is not news; message can be off" '! grep -q createToast /tmp/calls && ! tail -5 $D/lockout.log | grep -q "is out"'
  sed -i 's/"other":1/"other":2/' $PREFS /tmp/prefs0
  lose_races; sh $D/undo.sh > /tmp/undo; undone
  check "undo wrote through no link in a jail" '[ "$(cat /tmp/victim.jail)" = safe ]'
  ;;
all-on)
  copy_files; set_on block_ad_programs block_voice block_lg_content block_tv_updates; start
  check "every list is used" '[ "$(sed "s/#.*//" $D/domains*.txt | while read -r h; do [ -n "$h" ] && ! blocked "$h" && echo "$h"; done)" = "" ]'
  check "ad and voice programs are stubbed" 'all_stubbed $SIX admanager adoverlay-service livepick rdxd uploadd voiceinput voiceconductor voiceclick performer && none_stubbed keepme && stubbed /var/palm/jail/one/usr/sbin/admanager'
  check "three services are answered for" '[ "$(grep -c "^node.*answer.js com.webos.service" /tmp/calls)" = 3 ]'
  check "the jailed service starts the stub" 'grep -q "^Exec=.*/stub-noop" $BUS/performer.service && grep -q "ls-control scan" /tmp/calls'
  before=$(mounts); start
  check "second run adds no mounts and no answers" '[ "$(mounts)" = "$before" ] && ! grep -q answer.js /tmp/calls'
  echo "names: $(awk '$1 == "0.0.0.0"' /etc/hosts | sort -u | wc -l)"
  sh $D/undo.sh > /tmp/undo; undone
  check "undo: service file is LG's" 'grep -q jailer $BUS/performer.service'
  ;;
glasshouse)
  copy_files; start
  # Its hook puts a table of its own on top, with our lines in it.
  { cat /etc/hosts; echo "# --- tvweb ---"; echo "0.0.0.0 ads.example.org"; } > /tmp/gh; mount --bind /tmp/gh /etc/hosts
  rm -r /run/lg-lockout # as after an update of a version that did not have it
  start
  check "its list stays on top, nothing doubled" 'blocked ads.example.org && logged "another tool" && [ "$(grep -c "^0.0.0.0 hr.nextlgsdp.com$" /etc/hosts)" = 1 ]'
  check "message counts what is live" 'grep -q "Privacy blocking is on" /tmp/calls'
  sh $D/undo.sh > /tmp/undo
  check "undo leaves its list and asks for a restart" 'blocked ads.example.org && grep -q "restart the TV" /tmp/undo && none_stubbed nudge'
  ;;
lgws)
  mkdir /opt/l; printf '#!/bin/sh\nexit 0\n' > /opt/l/lifesgoodwithoutspying.stub; chmod +x /opt/l/lifesgoodwithoutspying.stub
  copy_files; set_on block_ad_programs block_voice
  printf '#!/bin/sh\nsleep 8\nfor n in admanager nudge; do mount --bind /opt/l/lifesgoodwithoutspying.stub /usr/sbin/$n; done\n' > /tmp/nospy-apply.sh
  touch $HOOKS/50-lifesgoodwithoutspying; sh /tmp/nospy-apply.sh & start
  check "its stubs are not covered by ours" '! stacked && all_stubbed admanager $SIX'
  check "ad and voice programs are left to it" 'none_stubbed voiceinput rdxd && ! grep -q "^node" /tmp/calls && logged "left to Life"'
  check "message says it is on" 'grep -q "Privacy blocking is on" /tmp/calls'
  sh $D/undo.sh > /tmp/undo
  check "undo keeps its stubs" 'all_stubbed admanager nudge && none_stubbed contentminer'
  ;;
bare-tv)
  copy_files; set_on block_ad_programs block_voice
  chmod 777 /run # so not a place for our files
  rm -f /usr/sbin/iptables-restore /usr/sbin/node /usr/sbin/ls-control /usr/sbin/systemctl /usr/bin/setsid /usr/bin/nice /bin/nice /usr/bin/timeout /usr/bin/curl
  printf '#!/bin/sh\necho "initctl $*" >> /tmp/calls\n' | mock initctl
  start
  check "returns 0" '[ $rc = 0 ]'
  check "list, IP drops and stubs in place" 'blocked hr.nextlgsdp.com && [ "$(wc -l < /tmp/chain)" = 2 ] && all_stubbed $SIX rdxd'
  check "own files are where only root can write" '[ -f $D/run/lg-lockout-hosts ] && [ "$(stat -c %a%u $D/run)" = 7000 ] && [ ! -e /run/lg-lockout ]'
  check "without node, services that need an answer stay" 'none_stubbed admanager voiceinput voiceconductor'
  check "old service manager is used" 'grep -q "initctl stop nudge" /tmp/calls'
  check "says why nothing is checked weekly" 'logged "no curl"'
  check "nothing else went wrong" '! grep -v "^\[" $D/lockout.log | grep -q . && ! logged ERROR'
  start; check "second run changes nothing" '[ "$(wc -l < /tmp/chain)" = 2 ] && ! stacked'
  sh $D/undo.sh > /tmp/undo; undone
  ;;
planted)
  # An app got there first: links under the names in /tmp that were used once,
  # an AirPlay flag and jails of its own, and a mktemp that loses every race.
  adduser -D app; copy_files; set_on block_ad_programs block_voice
  for n in hosts hosts.new hosts.base answer.admanager answer.admanager.err; do echo safe > /tmp/victim.$n; ln -s /tmp/victim.$n /tmp/lg-lockout-$n; done
  for n in admanager admanager.err; do mv /tmp/lg-lockout-answer.$n /tmp/lg-lockout.answer.$n; done
  echo safe > /tmp/victim.flag; mkdir /tmp/mfi_key_requested; ln -s /tmp/victim.flag /tmp/mfi_key_requested/lg-lockout
  chown -Rh app /tmp/mfi_key_requested /var/palm/jail/one /var/palm/jail/two
  mkdir /tmp/appdir; echo mine > /tmp/appdir/voice.wav; chown -R app /tmp/appdir; echo x > /tmp/voice.wav
  lose_races
  start; start
  check "no link in /tmp was followed" '[ "$(cat /tmp/victim.hosts* /tmp/victim.answer* | sort -u)" = safe ]'
  check "blocking and answers work all the same" 'blocked hr.nextlgsdp.com && pgrep -f "answer.js com.webos.service.admanager" >/dev/null && ! logged ERROR'
  check "the app's AirPlay folder made way for ours" '[ "$(cat /tmp/victim.flag)" = safe ] && [ "$(stat -c %a%u /tmp/mfi_key_requested)" = 7550 ] && [ -d /tmp/mfi_key_requested/lg-lockout ]'
  check "  which rm cannot take away" '! rm -f /tmp/mfi_key_requested 2>/dev/null && ! rmdir /tmp/mfi_key_requested 2>/dev/null'
  check "jails got the list, not through a link" '[ "$(cat /tmp/victim.jail)" = safe ] && cmp -s /etc/hosts /var/palm/jail/one/etc/hosts && [ ! -L /var/palm/jail/one/etc/hosts ] && [ "$(stat -c %a%u /var/palm/jail/one/etc/hosts)" = 6440 ]'
  check "voice files go, but not from an app's folder" '[ ! -e /tmp/voice.wav ] && [ -e /tmp/appdir/voice.wav ]'
  check "no work folder left" '! ls -d /var/palm/jail/.lg* /var/palm/jail/*/etc/.hosts* 2>/dev/null'
  rm -r /tmp/mfi_key_requested; mkdir /tmp/other; ln -s /tmp/other /tmp/mfi_key_requested; chown -h app /tmp/mfi_key_requested; start
  check "an AirPlay flag that is a link makes way too" '[ -d /tmp/mfi_key_requested/lg-lockout ] && [ ! -L /tmp/mfi_key_requested ] && [ "$(ls /tmp/other)" = "" ]'
  mkdir -p /run/lg-lockout; echo safe > /run/lg-lockout/other
  sh $D/undo.sh > /tmp/undo; undone
  check "undo deletes only its own files" '[ "$(ls /run/lg-lockout)" = other ]'
  check "undo followed no link either" '[ "$(cat /tmp/victim.* | sort -u)" = safe ]'
  ;;
early)
  # Version 2 before its release: list and answers were in /tmp.
  copy_files; set_on block_ad_programs
  { cat /etc/hosts; echo; echo "# --- lg-lockout ---"; echo "0.0.0.0 old.example.net"; } > /tmp/lg-lockout-hosts
  mount --bind /tmp/lg-lockout-hosts /etc/hosts
  node $D/answer.js com.webos.service.admanager & sleep 1; start
  check "the new list is on top of the old one" 'blocked hr.nextlgsdp.com && ! blocked old.example.net && [ "$(grep -c lg-lockout /etc/hosts)" = 1 ]'
  check "the answers go on, not twice" '! grep -q answer.js /tmp/calls && pgrep -f answer.js >/dev/null'
  before=$(mounts); start; check "second run adds no mounts" '[ "$(mounts)" = "$before" ]'
  sh $D/undo.sh > /tmp/undo; undone
  ;;
upgrade)
  apk add -q bash git python3 >/dev/null 2>&1; git config --global --add safe.directory '*'
  # deploy.sh talks to this machine instead of a TV.
  printf '#!/bin/sh\nwhile [ "$1" = -o ]; do shift 2; done; shift; exec sh -c "$*"\n' > /usr/bin/ssh; chmod +x /usr/bin/ssh
  old() { git -C /repo show "5b0a034:$1"; }
  for f in domains.txt ips.txt wildcard-bases.txt prefixes.txt patterns.txt; do old $f > $D/$f; done
  for f in lockout.sh verify.sh undo.sh sockets.py; do old tv/$f > $D/$f; chmod +x $D/$f; done
  ln -sf $D/lockout.sh $HOOKS/20-lg-lockout
  echo my.own.example >> $D/domains.txt; sed -i /alphonso.tv/d $D/domains.txt
  echo "# all mine" > $D/patterns.txt
  $HOOKS/20-lg-lockout
  check "version 1 runs" 'blocked my.own.example && all_stubbed $SIX'
  awk '$1 == "0.0.0.0" { print $2 }' /etc/hosts | sort -u > /tmp/v1
  before=$(mounts)
  bash /repo/deploy.sh install > /tmp/out 2>&1; check "install over it" '[ $? = 0 ]'; sed 's/^/       /' /tmp/out
  check "own changes to a list are kept" 'grep -q "domains.txt: kept your changes" /tmp/out && grep -q my.own.example $D/domains.txt && ! grep -q alphonso.tv $D/domains.txt && cmp -s $D/ips.txt /repo/ips.txt'
  bash /repo/deploy.sh apply > /tmp/out 2>&1; idle
  awk '$1 == "0.0.0.0" { print $2 }' /etc/hosts | sort -u > /tmp/v2
  check "new list works without a restart" 'blocked eic.service.lgtvcommon.com && blocked my.own.example'
  check "nothing blocked before is open now" '[ "$(awk "NR == FNR { a[\$1]; next } !(\$1 in a)" /tmp/v2 /tmp/v1)" = "" ]'
  check "no stub is doubled, only jails were added" '! stacked && none_stubbed admanager voiceinput'
  set_on block_voice; echo 'mine.too.example' >> $D/domains.txt
  echo private.example > /tmp/victim; ln -sf /tmp/victim $D/ips.txt
  bash /repo/deploy.sh install > /tmp/out 2>&1
  check "a second install keeps settings and lists" 'grep -q ^block_voice=on $D/settings.conf && grep -q mine.too.example $D/domains.txt && [ "$(grep -c my.own.example $D/domains.txt)" = 1 ]'
  check "a link in the TV's folder reads and writes nothing here" '[ "$(cat /tmp/victim)" = private.example ] && [ ! -L $D/ips.txt ] && cmp -s $D/ips.txt /repo/ips.txt'
  check "no leftovers" '[ ! -e $D/new ] && [ "$(ls $D/._* 2>/dev/null)" = "" ]'
  bash /repo/deploy.sh status > /tmp/out 2>/dev/null; check "status names the version" 'grep -q "yes, version $(cat /repo/VERSION)" /tmp/out'
  bash /repo/deploy.sh undo > /tmp/undo; undone
  ;;
*) echo "no scenario $1"; exit 2 ;;
esac
finish
