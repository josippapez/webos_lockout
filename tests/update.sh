# Runs inside a container (see run.sh): the weekly check against a made-up
# GitHub, with everything that can go wrong there.
apk add -q curl openssl python3
D=/var/lib/webosbrew/lg-lockout; L=$D/domains-lgws.txt
mkdir -p $D /tmp/rel /tmp/up; cp /repo/*.txt /repo/VERSION /repo/settings.conf /repo/tv/* $D/
printf '#!/bin/sh\necho "luna-send $*" >> /tmp/luna\n' > /usr/sbin/luna-send; chmod +x /usr/sbin/luna-send
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); tail -3 $D/lockout.log; fi; }
up() { : > $D/lockout.log; sh $D/lockout.sh update $1; }
has() { grep -qx "$1" $L 2>/dev/null; }
names() { grep -v '^#' $L; }
logged() { grep -q "$1" $D/lockout.log; }
asked() { wc -l < /tmp/requests; }

# A certificate for the two names, from an authority the machine does not know yet.
cd /tmp || exit
openssl req -x509 -newkey rsa:2048 -nodes -days 3000 -subj /CN=testca -keyout ca.key -out ca.crt 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj /CN=x -keyout s.key -out s.csr 2>/dev/null
printf 'subjectAltName=DNS:github.com,DNS:raw.githubusercontent.com' > ext
openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2000 -extfile ext -out s.crt 2>/dev/null
cat s.key s.crt > srv.pem
echo '127.0.0.1 github.com raw.githubusercontent.com' >> /etc/hosts

# A release with the names we have already.
part() { sed 's/#.*//' "/repo/$1" | grep . | sed -n "$2p" > "/tmp/rel/$3.txt"; }
part domains-extra.txt 1,60 10-smartad; part domains-extra.txt 61,120 30-dashboard
part domains-extra.txt 121,200 40-telemetry; part domains-extra.txt '201,$' 45-sdp
part domains-content.txt 1,60 32-lgrecommends; part domains-content.txt 61,90 35-wiselg
part domains-content.txt 91,120 60-galleryplus; part domains-content.txt '121,$' 80-lgchannels
part domains-updates.txt '1,$' 90-updates; echo tq.example.net > rel/50-thinq.txt; echo acr9.example.net > rel/20-acr.txt
cp /repo/VERSION rel/VERSION
reset() { cp /tmp/rel/* /tmp/up/; echo ok > /tmp/mode; }
reset; touch requests; python3 /repo/tests/update-server.py & sleep 1
own() { cat $D/domains.txt $D/domains-extra.txt $D/wildcard-bases.txt $D/prefixes.txt $D/patterns.txt $D/settings.conf $D/lockout.sh /etc/hosts | md5sum; }
before=$(own)

up; check "unknown certificate refused, nothing written" 'logged "nothing changed.*\(SSL\|certificate\)" && [ ! -e $L ] && [ ! -e $D/lgws-check ] && [ ! -e $D/newest ]'
cat ca.crt >> /etc/ssl/certs/ca-certificates.crt
up; check "nothing new" 'logged "nothing new" && [ "$(cat $D/newest)" = "$(cat /repo/VERSION)" ]'
check "groups that are off are not even asked for" '! grep -qE "thinq|updates|wiselg|lgchannels" requests'

printf 'new1.ads.example.net\nNEW2.example.net  # note\r\n' >> up/10-smartad.txt; echo gone.example.net >> up/40-telemetry.txt
printf '%s\n' eic-new.lgthinq.com x.push.lgtviot.com www.netflix.com api.nuvio.tv image.tmdb.org raw.githubusercontent.com github.com 0.pool.ntp.org localhost google.hr v3-cinemeta.strem.io open-meteo.com repo.webosbrew.org open.spotify.com live.metahub.space play.max.com www.amazon.de >> up/30-dashboard.txt
printf '%s\n' '0.0.0.0 inject.com' '$(touch /tmp/pwned).com' '`touch /tmp/pwned`' 1.2.3.4 nodot -bad.com a..b.com '*.wild.com' "x'y.com" under_score.com >> up/45-sdp.txt
up; check "new names added, and only those" '[ "$(names | tr "\n" " ")" = "gone.example.net new1.ads.example.net new2.example.net " ]'
check "ThinQ and protected names logged, junk never run" 'logged "never blocked, left out:.*lgthinq.com.*www.netflix.com" && [ ! -e pwned ]'
n=$(asked); up weekly; check "within 7 days nobody is asked" '[ "$(asked)" = "$n" ] && [ ! -s $D/lockout.log ]'
read -r _ rest < $D/lgws-check; echo "$(($(date +%s) - 8 * 86400)) $rest" > $D/lgws-check
up weekly; check "after 8 days it asks again" '[ "$(asked)" -gt "$n" ] && logged "nothing new"'
sed -i /gone.example.net/d up/40-telemetry.txt; up; check "a name removed there goes away here" '! has gone.example.net && has new2.example.net'

echo stage.lgcontent.example.net >> up/35-wiselg.txt
sed -i s/^block_lg_content=.*/block_lg_content=on/ $D/settings.conf
up weekly; check "after a settings change it asks at once, for the new groups" 'has stage.lgcontent.example.net'
sed -i s/^block_lg_content=.*/block_lg_content=off/ $D/settings.conf
up weekly; check "  and back" '! has stage.lgcontent.example.net && has new2.example.net'

m=$(md5sum $L $D/lgws-check)
same() { [ "$m" = "$(md5sum $L $D/lgws-check)" ]; }
wrong() { echo "$2" > mode; up; check "$1 refused" "same && logged '$3'"; }
wrong "web page" html "does not look like a list"
wrong "huge file" huge "too big"
wrong "broken-off transfer" short "nothing changed"
wrong "file cut in a line" cut "cut short"
wrong "odd release name" oddtag "odd release name"
wrong "release elsewhere" elsewhere "no release found"
reset; for i in $(seq 1 151); do echo "n$i.example.net"; done >> up/40-telemetry.txt; up; check "151 new at once refused" 'same && logged "151 new names at once"'
reset; for f in up/[0-9]*; do head -n 12 "$f" > x; cat x > "$f"; done; up; check "most names gone: refused" 'same && logged "LGWS went from"'
reset; : > up/45-sdp.txt; up; check "empty list refused" 'same && logged "does not look like a list"'
reset; rm up/45-sdp.txt; up; check "missing list refused" 'same && logged 404'

reset; echo 9.1 > up/VERSION; up; check "newer version noted, script not touched" '[ "$(cat $D/newest)" = 9.1 ] && [ "$before" = "$(own)" ]'
for bad in '' '1.0; reboot' '<html>' '$(reboot)' 11111111111111; do echo "$bad" > up/VERSION; up; done; check "odd version ignored" '[ "$(cat $D/newest)" = 9.1 ]'
rm up/VERSION; up; check "no VERSION file: list check goes on" 'logged "LGWS v0.13.0" && ! logged "nothing changed"'

m=$(md5sum $L $D/lgws-check); date -s "2023-01-01 00:00:20" >/dev/null; n=$(asked); up
check "wrong clock: nobody asked" 'same && logged "clock is wrong" && [ "$(asked)" = "$n" ]'; date -s "2026-12-24 12:00:00" >/dev/null
kill %1; up; check "no network: one line in the log" 'same && [ "$(wc -l < $D/lockout.log)" = 1 ]'
check "own lists, settings and /etc/hosts untouched" '[ "$before" = "$(own)" ]'
check "no message, no work folder left" '[ ! -e luna ] && ! ls -d /tmp/lg-lockout-update* 2>/dev/null'
echo "  sent: $(sed 's/^[^{]*//' requests | sort -u | tr '\n' ' ')"
exit $fails
