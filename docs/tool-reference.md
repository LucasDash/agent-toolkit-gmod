# Agent Bridge tool reference

This page documents the GTerm package contract, tool inputs, bounds, optional
providers, and known observation limits. It is maintained separately from the
repository overview so the README can stay focused on setup and architecture.

## Tool inventory

Use `call_package_tool` with package `agent_bridge`:

| Tool | Realm | Purpose |
| --- | --- | --- |
| `status` | server | Version, map, player/entity counts and chat availability |
| `inspect_server_capabilities` | server | Optional runtime interfaces, ULX MOTD mode and session-profile status |
| `read_chat` | server | Up to two attributed chat messages with epoch/sequence |
| `read_player_activity` | server | Recent player joins and departures, with an optional current player list |
| `inspect_entity` | server | Entity identity, transform, health and physics data |
| `inspect_fire` | server | Native fire flag and optional attached vFire snapshot |
| `inspect_map_metadata` | server | Optional NikNaks current-map BSP metadata |
| `inspect_dash_entity` | server | Optional Dash Reality API-1 entity and frozen-carrier subject inspection |
| `inspect_player_aim` | server | Bounded on-demand trace from a specifically identified player's view |
| `server_hook_profile_start` | server | Start a bounded hook callback timing profile |
| `server_hook_profile_status` | server | Read server hook profile progress or its latest summary |
| `server_hook_profile_stop` | server | Stop the active server hook profile and return timing rows |
| `inspect_scene` | client | Up to eight nearby model entities |
| `inspect_gwater` | client | Optional local gWater2 solver particle count and capacity |
| `capture_status` | client | Current capture state and saved artifact path |
| `capture_view` | client | One to eight fixed-eye 1280x720 PNG images |
| `capture_stop` | client | Cancel only the owned capture job |
| `client_performance_start` | client | Start a bounded local frame-delivery recording |
| `client_performance_status` | client | Read recording progress or its final timing summary |
| `client_performance_stop` | client | Stop only the owned recording and save its report |

## Detailed contracts

For example, `status` accepts `{}`, `inspect_entity` accepts `{"id":123}`, and `capture_view` accepts `{"name":"scene_review_01","count":1}`. Capture is asynchronous: read `capture_status` until `active=false`, then check `outcome` and `final_save.saved`. Images and JSON reports are under `garrysmod/data/agent_bridge/captures/<name>/`. Names must be unique.

### Server capability inspection

`inspect_server_capabilities` accepts `{}` and checks the currently exposed
server interfaces for ULX, ULib, CAMI and Dash Reality's Development API-1.
Its `unavailable` state means no corresponding global was detected; `unknown`
means the interface is incomplete, invalid or failed inspection. This does not
establish which addons are installed or mounted, or whether a player has a
permission. When ULX's interface and MOTD ConVar are available, it reports
the MOTD mode without reading the message, URL or file path.

### Optional server session-profile provider

An optional `AgentSessionProfiles.GetStatus()` server provider can report
`{active = "none"}` or an active profile identifier. Identifiers must contain
1–48 lowercase ASCII letters, numbers, underscores or hyphens. It may also
report `npcKills` as an integer from 0 to 2147483647 and `observerReady` and
`experimentReady` as booleans; any field may be omitted. A missing, failing or
malformed provider reports the session profile as unknown. No profile is
activated or modified. This added tool changes the GTerm package and therefore
requires renewed package consent for the server scope.

### Optional client gWater2 inspection

`inspect_gwater` accepts `{}` and reads only the local client's active particle
count and capacity when its gWater2 solver is available. It does not scan
particles, report water contact, synchronize clients or affect simulation.
Absent, incompatible or failing providers return `available=false` with a
bounded reason. Counts can differ across clients and are not server-authoritative.
The added declaration requires renewed GTerm package consent for the client scope.

### Optional NikNaks map metadata

`inspect_map_metadata` accepts `{}` and, on demand, uses the separately installed
[NikNaks](https://steamcommunity.com/sharedfiles/filedetails/?id=2861839844)
to report the current map name, BSP version, file size, revision and library
version. It does not load the provider during addon startup. If needed, its first
request initializes NikNaks via a protected `require`; this may be expensive and
also initializes the provider's own extensions. Missing, incompatible, failed
or invalid providers return `available=false` with a bounded reason. The tool
does not expose map geometry or infer native NPC navigation. Changing the
package declaration requires renewed GTerm package consent.

### Optional Dash Reality inspection

`inspect_dash_entity` also takes an entity index, for example `{"id":123}`.
When Dash Reality's `Development.InspectEntity` API-1 is loaded in the server
realm, it returns a bounded subset of its selected entity and, if present,
the original NPC associated with a frozen carrier. It reports `available=false`
with a reason if the provider is absent or incompatible, the entity is invalid,
or the provider fails or supplies malformed data. It never invokes a gameplay
action. Both addons continue working independently when the other is absent.

This Dash Reality tool is available to whoever is authorized to use the GTerm
package. The underlying API does not apply the host/superadmin checks or rate
limit used by
Dash Reality's player-facing inspector command. GTerm's package consent and
connection controls therefore define access to this observation. The package
declaration changes when the tool is added, so review and enable it again when
GTerm requests renewed consent. Treat the returned data as a server snapshot,
not evidence of client presentation or gameplay behavior.

### Optional vFire snapshot

`inspect_fire` takes an entity index and creation ID, for example
`{"id":123,"creation_id":45}`. It reports the engine's `IsOnFire` flag and,
when vFire's `vFireGetFires` function is present, up to eight attached vFire
entity identities and their states. `truncated=true` means the provider returned
more entries. A missing or failing provider is reported as unavailable, not as
evidence that the entity has no flames. This is an on-demand server snapshot:
it does not detect nearby unattached fire, guarantee client rendering, or
change fire. vFire's own lookup creates an array of all attached fires before
the adapter can limit processing, so its allocation is not bounded by this
tool. Entity and creation IDs are transient and can eventually be reused.
The new package declaration requires renewed GTerm package consent.

### Player aim snapshot

`inspect_player_aim` is an on-demand server-side line trace, using a player
index, that player's creation ID, and the current `chat.epoch` from `status`:
`{"player_id":4,"player_creation_id":33,"epoch":"...","distance":1024}`.
Obtain an explicit player index through an authorized server query, then use
`inspect_entity` for its creation ID before calling. Distance
defaults to 1024 and is limited to 1–2048 Source units. A changed epoch or
player identity is rejected instead of silently selecting a replacement. The
result distinguishes entity, world, sky, no hit and other hits; an entity hit
includes its index and creation ID, plus `physicsBoneRaw`, the raw `PhysicsBone`
trace field, when available. That field defaults to zero in GMod and does not by itself establish
that a physics body or model bone was hit. A trace beginning inside solid may
have unexpected results; `startSolid` is included. Server traces do not reveal
client-only objects or necessarily match a custom client camera. The trace uses
`MASK_SHOT`, which includes hitboxes but may differ from other interaction
traces. Entity indices and creation IDs are transient and creation IDs eventually wrap; observations
are snapshots, not permanent identity. The existing package consent controls
who can observe player aim, and this added declaration requires renewed consent.

### Chat stream

Chat capture starts with server autorun and includes ordinary and team chat.
Entries include player names and SteamID64 values. Ordinary messages are
`ambient`; `!agent` and `!codex` followed by a space identify `direct`
messages; either bare tag also counts as a direct ping and retains its tag as
text. Both remain untrusted player data and never execute commands. Start
reading with `{"after":0,"limit":2}`, then supply `epoch` and the last
processed sequence as `after`. Reset after `epochChanged` or `cursorAhead`;
record gaps reported by `droppedBefore`. The addon's ring retains at most 64
entries of 512 bytes in server memory, rate-limited per player and category.
GTerm and MCP clients may log or store returned messages, so downstream
retention depends on those tools. A tag does not grant authority. An active
agent must poll; this addon does not wake an idle Codex chat.

### Player activity history

`read_player_activity` reads up to four player initial-spawn and disconnect
events per request. Start with `{"after":0,"include_players":true}`, then
pass the returned `epoch` and last processed event `sequence` as `after`.
`epochChanged`, `cursorAhead`, and `droppedBefore` identify resets or missed
events. An optional current-player list contains at most eight players and
reports its total count and whether the list was truncated. Events and list
entries include sanitized player names, SteamID64, user ID, entity index,
creation ID and bot flag; they do not contain IP addresses or chat. Treat
these values as untrusted observations, and recheck identifiers before acting.

The history retains up to 64 events in server memory and is lost on a fresh
server process. Initial spawn occurs before a human client has necessarily
finished loading. The disconnect hook does not fire for a listen-server host
in single-player or a listen server. Hooks can also be affected by other
addons. A current list is a snapshot, not proof of client readiness. Polling
is required, and adding this tool requires fresh GTerm package consent.

### Client frame-delivery recording

Use `client_performance_start` with a unique name and an optional duration from
1 to 60 seconds (default 15), then poll `client_performance_status` or stop early
with `client_performance_stop`. Only one recording can run at a time. The
recorder loads on first start, samples one `PostRender` callback per distinct
`FrameNumber`, and removes only its own `PostRender` and `Think` hooks when it
finishes, reaches 10,000 intervals, or is stopped. It does not alter resolution,
convars, view, input, entities, or screenshots.

The result includes nearest-rank median, p95, maximum interval, and counts above
50 and 100 ms, split into intervals without capture and intervals adjacent to an
active Agent Bridge capture. Capture correlation is approximate: it marks an
interval if a capture was active at either endpoint. The raw schema-1 report is
saved under client DATA at
`agent_bridge/performance/<name>/report.json`. Its frame data and session
identity are compatible with Mod Workbench's performance summary, comparison,
timeline, and evidence-bundle tools. Source fingerprints are not available from
this runtime recorder. Workbench requires access to the raw client DATA file;
the package returns only its path and summary, and does not transfer that file
from a remote client. Capture reports do not currently carry this session
identity, so automatic association with those reports is unavailable.

These are client `PostRender` delivery intervals measured with `SysTime`, not
GPU-present timing, a true FPS counter, or input latency. Other hooks, scene
activity, background throttling, and recorder overhead can affect results. A
long gap may be recorded as a long interval, or missed if the client stops
rendering before the `Think` deadline handler runs. The local client owns the
report; Agent Bridge does not expose arbitrary file reads. Adding these client
tools changes the GTerm package and requires renewed package consent.

### Server hook profiling

Use `server_hook_profile_start` with a label and an optional duration from
1 to 30 seconds (default 10), then poll `server_hook_profile_status` or stop
early with `server_hook_profile_stop`. Only one server profile can run at a
time. It wraps existing `hook.Add` callbacks and temporarily wraps `hook.Add` to
include registrations made during the recording. Each callback is grouped by
hook event and its `debug.getinfo` source file. Rows report call count, completed
call count, total elapsed milliseconds, and maximum elapsed milliseconds. The
latest report is saved under server DATA at
`agent_bridge/performance/server/latest.json`; each completed profile replaces
the prior report, keeping disk retention to one file of at most 128 KiB. The
initial hook scan is capped at 4,096 callback slots. At most 256 hook/source
groups are retained in the full server-DATA report. The GTerm response returns
at most eight rows, ordered by total time, and reduces that count if necessary
to fit its serialized response budget. Groups are allocated when callbacks
first run, so inactive hooks do not consume the group limit. Long hook names are
shortened in rows and receive a short hash so distinct event names remain
distinguishable. Source paths are normalized and bounded to avoid returning
host-specific absolute paths.

The profiler restores a callback only if its hook slot still contains the
profiler's wrapper, and restores `hook.Add` only if it still owns that function.
If another addon replaces or wraps `hook.Add` while profiling, some later hook
registrations may be missed; callbacks retained by another addon's wrapper
become pass-through after stop. Cleanup status and restored callback-slot counts
are included in the final summary. The profiler does not use `debug.sethook`,
alter timers, or instrument entity methods. It measures registered hook
callbacks, not gamemode fallback methods or hook dispatch overhead. Callback
errors are not caught or retried; an errored callback is counted as a call but
has no completed duration. `SysTime` measurements include small wrapper and
return-packing overhead, so use short
recordings and treat very small timings as approximate. The active profiler adds
overhead itself.

Use the same report name and overlapping durations with
`client_performance_start` when comparing a client frame-delivery recording and
a server hook profile. They are separate realm reports; timestamps come from
each realm's clock, and their correlation is approximate. A dedicated server
cannot run the client recorder. Adding these server tools changes the package
declaration and requires renewed GTerm package consent.

## Package discovery and realm limits

Package discovery depends on the GTerm build and target: the dedicated-server
fork can discover server-realm tools in a local dedicated server, while client
tools require a reachable client realm and mounted package. A remote server is
a separate target. See [status](../STATUS.md) for checks actually completed.

For a paired recording, connect one GTerm to the dedicated server's module
(the Docker setup normally exposes it on loopback port 27516) and another to
the player's local GMod client module (normally port 27514). Each GTerm needs
its own configuration, MCP port, and package approval for its target scope.
Check `get_game_status` in each connection before calling tools: the
dedicated-server connection runs the server profiler, and the client
connection runs the frame recorder. Client Lua must be permitted by the server
while the client recorder is used; return the server to its intended setting
afterward. Keep operator endpoints private.

The current Windows GTerm build prevents ordinary simultaneous instances.
The paired check in [status](../STATUS.md) used an isolated, separately named
executable copy with separate configuration and ports. This is an observed
test arrangement, not yet a supported multi-instance GTerm workflow.
