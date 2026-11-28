# aiui-switchbot

"switchbot" — SwitchBot status viewer + bedroom AC remote
for Rokid Glasses. Shows the Hub 2 room temperature/humidity
and the listed Plug Mini wattages (read-only), and sends the
bedroom air conditioner a full setAll state (power, mode,
temperature; fan fixed auto). Design doc:
~/workspace/switchbot-laptop/AIUI-DESIGN.md (user-approved
2026-11-27).

Builds: swb-b1 = first build: status screen (hub, AC sent
record, 6 plugs, menu), AC screen (power ON/OFF send at
once, mode ->, temp ->), mode select (heat/cool/dry/fan/
auto), temp adjust (swipe -/+1 deg over 16-30, tap sends,
BACK cancels). Mode and temp sends go out with power ON
even when the record says OFF (user decision 2026-11-27).
Gestures follow the zaisen/radar lineage: swipe = select,
tap = execute, BACK = one level back (top screen =
refresh), BACK within 3 s of a swipe or the previous BACK
passes through to the OS exit. Tap detection is the
odk-b7 form (GlobalHook arm 500 ms, Enter confirms, arrow
keys cancel the arm). Device-verified by the user
2026-11-27 (status display + a real AC send).

swb-b3 (2026-11-27): same as b2, but the AC edit flow
stays on the status screen — tapping the AC row turns
that row into the edit line in place (no screen change;
user request on the b2 device check). Note from the b2
check: the page's data path needs the glasses' Wi-Fi OFF
(the listener is reached via the phone-relayed path;
see ~/TOOLS.md) — b2 itself was fine.

swb-b2 (2026-11-27, user-specced after the b1 device
check): the status screen drops the separate AC record
line — the AC menu row itself renders the last sent state
(▶エアコン:off:暖房:30℃; ▶エアコン:--:--:--℃ when no
record). Tapping it opens a cursor edit flow on one line:
[power] -> [mode] -> [temp], tap moves right, BACK moves
left; power swipe = on (up) / off (down), tap with off
sends OFF at once, tap on temp sends ON with the edited
mode/temp. Modes are 4 (heat/cool/dry/auto — fan dropped,
never used). Edits are a working copy; returning to the
status screen unsent discards them and the row shows the
last sent state again. BACK rule changed for this agent
only (user decision): no tap/swipe-then-BACK pass-through;
BACK steps back inside the edit flow, and on the status
screen BACK is never consumed (it exits). The plug sweep
also dropped TV2 and the broken Sasazuka ms01 the same
day (listener-side list; 4 plugs remain).

Pipeline: the page POSTs to the laptop listener
(GlassesChatServer) at /switchbot/status and
/switchbot/ac with the shared talk token in the
X-Talk-Token header — the same treatment as the talk and
radar repos (user decision 2026-11-27: keep the shared
token; the listener binds only to the Tailscale address,
and the token is not the SwitchBot credential). The
listener caches a status sweep for 60 s (one sweep = 7
API calls against the user's 10,000/day quota, shared
with his own monitor) and answers stale at once while a
background sweep runs; the page re-asks every 3 s until
a fresh snapshot lands.

Server side (in GlassesChatServer.java, deployed and
verified 2026-11-27): the listener signs SwitchBot API
v1.1 calls directly (HMAC-SHA256), reading the token/
secret from the official CLI's config file
(C:\Users\claude-dev\.switchbot\config.json) at call
time, held in memory only, never logged or written.
Deviation from the design doc: the doc had the listener
spawn the official CLI, but the listener process runs as
the laptop's `msnet` account and the CLI could not read
its own credential scope from that process (EPERM /
"No credentials configured"), so the listener calls the
API itself with the same credentials file. The msnet
account holds a read-only ACL grant on that one file
(user-approved 2026-11-27).

Safety (structural, server side):
- There is NO plug-command endpoint at all. Plugs are
  status-read only — a page bug cannot send to them
  (user standing rule 2026-11-26: one plug feeds the
  NAS, the "Edged" plug feeds a Tokyo router).
- The AC device id is fixed in the listener; the page
  can only ask for a state {power, mode, temp}. Mode is
  allowlisted, temp clamped 16-30, fan fixed auto, and
  sends are at least 3 s apart. All sends are explicit
  setAll states, never toggles (IR is one-way).
- The AC state on screen is the last state SENT by this
  system (listener's switchbot-ac-state.json), labelled
  送信記録. The AC's real state cannot be read back;
  changes made with the physical remote will diverge.

swb-b4 (2026-11-29): status screen gains a whole-house
power line (家全体, Remo E instantaneous watts) and a
60 s auto-refresh while the page is open (both user
requests). Server side the same day: the listener now
reads the hub, the aircon/TV plugs and the house power
from the user's Zabbix first (item-level mirror with a
10 min staleness guard), falling back to the SwitchBot
API per value; the status response carries "house":{"w":N}
(null when Zabbix has no fresh value). The Edged and
Sasazuka plugs are not in Zabbix and stay API-read.

Voice launch name: "switchbot".
Personal use only; do not submit for store review.
