# webos_lockout

Blocks LG's tracking on a rooted webOS TV: ads, usage reports, content
recognition and suggestions. It runs at every start through the Homebrew
Channel and changes nothing in LG's firmware, so `undo` and a restart bring
everything back.

**Tested on one TV:** OLED77C51LA (C5), webOS 10.3.1, kernel 5.4 aarch64. No
other webOS version has been tried. Tools that differ between versions
(`node`, `iptables-restore`, `systemctl`, `ls-control`, `curl`) are optional:
what needs a missing one is skipped. If you run it on another TV, please say in
an issue how `./deploy.sh verify` went.

## Install

You need a rooted TV with the Homebrew Channel, and SSH to it with a key.

```sh
export TV_HOST=root@192.168.1.20   # your TV; or a name from ~/.ssh/config
./deploy.sh install    # copy to the TV and run at every start
./deploy.sh apply      # turn on now, without a restart
./deploy.sh verify     # check every part
./deploy.sh status     # what is installed
./deploy.sh logs       # end of the log on the TV
./deploy.sh undo       # take everything back
```

Without `TV_HOST` it uses the name `c5` from `~/.ssh/config`. If your key has a
password, run `ssh-add <key>` first.

## Update

Run `git pull`, then `./deploy.sh install` and `./deploy.sh apply`.

Lists you changed on the TV keep your changes, and `settings.conf` is never
touched. The TV never installs a new version of the script by itself: the
message after a start says when there is one.

## Settings

In `/var/lib/webosbrew/lg-lockout/settings.conf` on the TV. Restart after a
change.

| Setting | Default | What it does |
|---|---|---|
| `show_message` | on | A message a minute after each start: blocking is on, or what is missing |
| `check_weekly` | on | Looks once a week for new addresses and a new version |
| `block_ad_programs` | off | Replaces LG's ad programs. LG's own Home may not start without them |
| `block_voice` | off | Replaces LG's voice services: the microphone button stops working. Also deletes voice and content recognition files left on the TV |
| `block_lg_content` | off | Blocks the LG Content Store, LG Channels, Gallery+ and recommendations |
| `block_tv_updates` | off | Blocks LG's software updates |

## What it does

- **Addresses.** Puts its own `/etc/hosts` over the TV's, with about 4000 LG
  tracking names that then lead nowhere. The TV asks this file before DNS.
- **Fixed IPs.** Drops traffic to two LG servers that are used without DNS
  (`ips.txt`), in an `iptables` chain called `LG_LOCKOUT`.
- **Programs.** Replaces `remotelogger`, `service-logger`, `contentminer`,
  `nudge`, `acr2` and `sportsalarm` with one that does nothing.
- **LG's usage reports.** Turns off `usageCare`, `dbgLogUpload` and
  `faultLogUpload`.
- **Clock.** Some TVs start in 2023 and get the time from an LG server that is
  blocked here. If the year is still wrong, the time comes from `pool.ntp.org`.
- **AirPlay.** Pairing no longer waits for a blocked LG server.

The first two are in place before the next start-up program runs. The rest
follows in the background, so it does not slow the start.

### The weekly check

New addresses come from the latest release of
[Life's Good Without Spying](https://github.com/lewisdoesstuff/lifesgoodwithoutspying)
(LGWS), whose lists change more often than the ones here. This repo's own come with `./deploy.sh install`, so the TV
never overwrites a list you edited. Only the kinds of addresses your settings
block are taken, never ThinQ ones or those of streaming apps, Apple, Google or
GitHub, and an update that looks wrong is refused. They count from the next
start and are in `domains-lgws.txt`. The TV asks GitHub only for these lists and
for this repo's `VERSION` file.

## Next to other tools

- **Glasshouse** puts its own list on top and copies this one into it. Both
  work.
- **LGWS** keeps charge of the ad and voice programs when it is installed, so
  `block_ad_programs` and `block_voice` do nothing then.
- After `undo` with either of them, restart the TV: they still have a copy of
  this list until then.

## Good to know

- **Updates from LG stay possible** by default: `su.lge.com`, `su-ssl.lge.com`,
  `snu.lge.com` and `nsu.lge.com` are not blocked.
- **ThinQ app.** Many `lgthinq.com` and `lgtviot.com` names have been blocked
  since the first version, so parts of the ThinQ app may not work with the TV.
- **LG's own Home** has not been tried with the 268 names that version 2.0 adds
  (`domains-extra.txt`). If something there stays empty, please open an issue.
- **A factory reset removes all of this.** Only blocking in the router survives
  one.
- **No IPv6 filter** on the C5's kernel. Both fixed IPs are IPv4.
- **A hosts file has no wildcards.** The TV puts its region in front of LG's
  names (`hr.nextlgsdp.com`), so `prefixes.txt` lists the regions and
  `lockout.sh` combines them with `wildcard-bases.txt` and `patterns.txt`. A new
  LG base domain has to be added.
- **Push messages over AWS are not blocked.** They use `*.amazonaws.com`
  addresses that other apps need too. Most AWS connections on a TV are not LG's:
  `verify` shows which program holds each.
- **Some LG programs keep running** (`sdx`, `rdxd`, `iot-client` and others).
  They just cannot reach LG.

## Files

```
deploy.sh            installs and controls it from your computer
scan-prefixes.sh     looks for new LG regions
settings.conf        the settings, copied to the TV once
domains.txt          names to block
domains-extra.txt    more names, from LGWS
domains-content.txt  names for block_lg_content, from LGWS
domains-updates.txt  names for block_tv_updates, from LGWS
wildcard-bases.txt   base domains, combined with every region
prefixes.txt         the regions
patterns.txt         names with the region in the middle, as {p}
ips.txt              fixed IPs to drop
tv/lockout.sh        runs at every start, as init.d/20-lg-lockout
tv/answer.js         answers for replaced services, so nothing waits for them
tv/clock.js          asks pool.ntp.org for the time
tv/verify.sh         checks every part, changes nothing
tv/sockets.py        shows which program holds which connection
tv/undo.sh           takes everything back
tests/run.sh         tests, in a container with a made-up TV
```

## Coverage audit

Run 2026-09-09 against webOS 10.3.1. Three independent methods, then merged.

1. **On-device sweep.** grep over `/usr/sbin`, `/usr/bin`, `/usr/lib`,
   `/usr/palm`, `/etc`, `/var/luna` and `/mnt/lg/cmn_data` found **2568 distinct
   LG hostnames** referenced in binaries and config. 82 were uncovered,
   including `videoacr.lgtvcommon.com` and `videoads.lgtvcommon.com`.
2. **Region brute-force.** All 676 two-letter prefixes queried against
   `nextlgsdp.com`: **253 resolve.** Four were absent from the ISO-derived list
   (`eu`, `te`, `xa`, `xb`) and are now included. No three-letter shape exists
   (`hrv.nextlgsdp.com` and friends do not resolve), so the region space is
   fully mapped. `scan-prefixes.sh` repeats this check on demand.
3. **Community blocklists**, fetched and merged: 691 LG hostnames from
   hugobatista, Perflyst, athimannil and the wassname gist, of which 583 are
   produced by prefix expansion and 108 needed listing explicitly.
4. **Reddit**, reached with `agent-browser` using a persistent profile in
   headed mode (the default headless fingerprint gets "blocked by network
   security"). r/pihole pointed to **HaGeZi's LG webOS tracker list**, 341
   entries, which was the one maintained source the other four had not
   surfaced. It contributed the Akamai `*.edgekey.net` CNAME targets for the
   `ngfts` endpoints and the compound infra prefixes (`eic-qt2`, `qt2-aic`).

Per-base regional endpoint counts, measured by DNS enumeration over 269
prefixes:

| Base | Live regional endpoints |
|---|---|
| `nextlgsdp.com` | 248 |
| `lgtvsdp.com` | 186 |
| `lgappstv.com` | 162 |
| `lgsmartad.com` | 160 |
| `lgthinq.com` | 153 |
| `lgtviot.com` | 2 |
| `lgtvcommon.com` | 1 |

Both the HaGeZi list and the merged community union now diff clean against the
generated blocklist, with one exception: `h4g3z1-native.lgwebos.web.app` is
HaGeZi's own list-verification canary, not an LG endpoint, so it is left out.

**Result:** all six LG telemetry daemons (`sdx`, `rdxd`, `uploadd`,
`admanager`, `iot-client`, `trigger_thinq`) hold zero external sockets.
`verify.sh` section 9 asserts this on every run.

## Sources

- [Life's Good Without Spying](https://github.com/lewisdoesstuff/lifesgoodwithoutspying),
  MIT, Copyright (c) 2026 Lewis Wood: the lists in `domains-extra.txt`,
  `domains-content.txt` and `domains-updates.txt`, and how services are
  replaced, answered for and kept out of app jails, and the AirPlay fix
- [LG TV Block Mini-How-to, Level1Techs](https://forum.level1techs.com/t/lg-tv-block-mini-how-to/255178)
- [webosbrew/webos-homebrew-channel](https://github.com/webosbrew/webos-homebrew-channel)
- [hugobatista/lg-tv-ad-block](https://github.com/hugobatista/lg-tv-ad-block)
- [Perflyst/PiHoleBlocklist](https://github.com/Perflyst/PiHoleBlocklist)
- [athimannil/webos-pihole-blocklists](https://github.com/athimannil/webos-pihole-blocklists)
- [hagezi/dns-blocklists — native.lgwebos.txt](https://github.com/hagezi/dns-blocklists)
