# Agent Bridge status

## Server hook profiler — 2026-12-05

Added an on-demand, 1–30 second server profiler for registered `hook.Add`
callbacks, aggregated by hook event and source file. It returns bounded call,
completed-call, total-time and maximum-time metrics through GTerm and saves a
server-DATA report. Callback and `hook.Add` restoration is conditional on the
profiler still owning each wrapped slot. On the Docker x86-64 dedicated server,
the enabled GTerm package completed real 15-second stationary profiles with
and without eight idle citizen NPCs. The leading Dash Reality `Tick` totals
were 3.932 ms/1,000 calls without the NPCs and 3.920 ms/1,000 with them; these
short samples show no meaningful change in those callbacks, not a general FPS
result. A separate 24-callback synthetic run returned exactly eight timing
rows, marked the response truncated, completed all 24 calls, restored all 225
wrapped slots and `hook.Add`, and reported zero cleanup errors. All 24 test
hooks were removed and confirmed absent afterward. This also verifies the
compact GTerm result stays below its 4 KiB response limit while the full report
remains in server DATA. An earlier over-limit response exposed the need for the
eight-row cap.

A subsequent ULib server review exercised 12 active callbacks among 280
synthetic hook registrations. All 12 were tracked, 481 wrapped slots and
`hook.Add` were restored, and cleanup reported no errors. A second run with
long, heavily escaped hook and source names reduced the returned rows to four
and preserved distinct hook hashes; the full report was saved. Both fixtures
were removed after the runs. The server source was hot-reloaded for this
check, and the local Docker image was rebuilt with that revision.

Callback errors propagate directly and increment the attempted call count, but
their time is not included in completed durations. Initial scanning is capped
at 4,096 callback slots and only the most recent report is retained. A single
36.7 ms `DashReality.RagdollDamage` sample coincided with active interaction and
does not establish the callback's idle cost. Behavior when another addon
replaces `hook.Add` during a recording remains a documented limitation; the
profiler restores only slots it still owns.

## Client frame-delivery recorder — 2026-12-04

Added an on-demand client recorder exposed through the GTerm package with
start/status/stop tools. It samples bounded `PostRender` intervals, optionally
correlates them with Agent Bridge capture activity, and saves a Workbench
schema-1-compatible report under client DATA. The report can be reviewed with
the existing Mod Workbench timing and evidence tools. On 2026-12-05 a real
32-bit GMod client joined the Docker dedicated server and used a separately
approved client GTerm package to record for 15 seconds. It automatically saved
299 intervals; Workbench's performance report validator accepted the resulting
terminal report and its recorded summary. A concurrent 30-second server hook
profile completed with zero cleanup errors. The client and server have separate
clocks, and the overlapping observations are not a controlled benchmark or a
causal explanation of frame delays. Remote-client report transfer and
multi-client behavior remain unverified.

## Player activity candidate — 2026-11-16

The server-only activity reader retains at most 64 initial-spawn and disconnect
events and can return a current list of up to eight players on demand. It adds
no polling loop and no gameplay actions. Lua 5.1 and LuaJIT fixtures passed 32
checks each, including history overflow, cursor validation, player-list
truncation, copied results and hook ownership across reload. An isolated GMod
x64 dedicated server loaded a SHA-256-matched development copy and a temporary
fixture. A real player bot generated initial-spawn and disconnect events; the
package run function returned its matching entity, creation ID and user ID,
listed it while present and returned an empty player list after departure. An
epoch mismatch was also rejected. The fixture invoked the package function
directly in server Lua. The temporary server was stopped and its fixture addon
removed.

The candidate was then installed in the main development server and loaded
without a restart. The owner approved the changed GTerm package; a real MCP
call returned the connected human, and the existing chat epoch was preserved.
The human then disconnected and reconnected: another MCP call returned both
events in order with distinct user and creation IDs, and the current-player
snapshot matched the new connection. After a fresh server startup, the owner
reconnected and the same GTerm package returned the new initial-spawn event
and current-player snapshot. Multiple concurrent clients and hook interactions
with other addons remain unverified.

## Optional lab player policy — 2026-11-16

The opt-in server policy keeps `PlayerNoClip` out of the generic deny-hook
loop. Its dedicated hook inspects `desiredState`: entering noclip is denied,
while exiting noclip is explicitly allowed. The existing offline policy
fixture passed under Lua 5.1 and LuaJIT for disabled/enabled states, loadout,
generic restrictions, and both noclip transitions. The main server deployment
and human-client transition check are still pending.

## Server capabilities candidate

The optional `inspect_server_capabilities` tool reports selected runtime API
shapes, the ULX MOTD mode and an optional session profile provider without
changing server state. Its offline fixture checks missing, malformed and
failing providers, ULX modes, identifier bounds, optional NPC kill counts,
observer and experiment readiness, and the server realm guard.
A fresh GMod server and an actual consented GTerm package call remain required.

## Optional gWater2 observation candidate

An on-demand client-only tool reports the local gWater2 solver's active particle
count and capacity. The addon does not load or modify gWater2, poll the solver,
scan particle positions or infer contact with fire. A Lua 5.1 fixture covered
missing, incompatible and failing providers and invalid counters. On 2026-10-29
the adapter and package run function were invoked directly in a real connected
client, returning 64 active particles and a capacity of 100,000. They were
temporarily loaded in memory and the prior global function was restored. The
new declaration has not been approved or called through GTerm MCP; other client
configurations and fresh startup remain unverified. Counts are per-client and
are not authoritative server-side water state.

## Optional vFire inspection candidate

An on-demand server tool reports the engine fire flag and a bounded list of
flames attached to a specifically identified entity through vFire's existing
lookup. A Lua 5.1 fixture covered invalid and stale identifiers, absent,
failing and incompatible providers, invalid snapshots, native fire state and
the eight-entry output limit. On 2026-10-29 an isolated dedicated server loaded
the real vFire addon: seven checks passed for provider availability, package
declaration, an empty target, one attached flame, identity rejection and flame
removal. The package run function was invoked directly from server Lua. After
the owner approved the changed package in a separate isolated GTerm instance,
an MCP call returned a real attached vFire entity and a stale identity was
rejected. The disposable fire and prop were removed. Multiplayer behavior,
visual fire and a fresh main-server startup remain unverified. vFire's lookup
allocates its full attached-fire list before the adapter can limit processing.
The candidate was then hot-loaded into the main server without restarting the
game. After separate main-GTerm package approval, an MCP call on the connected
player returned the native flag and an empty attached-fire list; the session's
chat epoch and retained entries were unchanged. An attached fire was not
created on the main server for this check.

## Optional NikNaks metadata candidate

An isolated source candidate adds a lazily initialized, bounded current-map
BSP metadata tool backed by a separate NikNaks installation. The provider is
not bundled. Twenty-one LuaJIT fixture checks cover the package declaration,
lazy loading, absent and failing providers, invalid snapshots and realm guard.
On 2026-10-29 a separate dedicated server mounted NikNaks 0.96 alongside the
development addon collection. The adapter and package declaration did not load
NikNaks until the tool was invoked. The package run function then returned
current `gm_construct` BSP metadata matching NikNaks. After the owner approved
the updated package in a separately scoped GTerm instance, the same tool ran
through MCP on the isolated dedicated server and returned map name, BSP
version 20, revision 1765 and file size 36,735,656 bytes. The candidate was
then deployed to the main dedicated server without restarting the game. The
owner separately approved its updated GTerm package there, and an actual MCP
call returned the same metadata while the existing chat epoch and messages
remained intact. Other maps and a fresh main-server startup remain unverified.
Map metadata is not evidence of routes or visibility.

## Player aim snapshot candidate

An isolated development branch adds an on-demand server line trace for an
explicit player, with session epoch and creation-ID checks and a 2048-unit cap.
Offline Lua fixtures exercise input, identity, trace type, scope and manifest
behavior. On 2026-10-29 an isolated fixture compiled and ran in the dedicated
GMod server realm without replacing the loaded addon. A fake player with real
`util.TraceLine` matched a world hit and hit position; a mocked trace exercised
the other cases. A later dedicated-server probe used an actual Player bot and
physics prop: the candidate matched the engine entity trace and identities,
rejected stale player/session identity, and cleaned up both fixtures. This is
not a human-client input test. On 2026-10-29 a human joined a separate
dedicated server. A direct package-function probe matched 240 native traces,
including world and entity hits. After the user granted fresh package consent,
`inspect_player_aim` ran through GTerm MCP and returned the same entity and
rounded hit position as an independently sampled native trace. The tested
entity was `func_reflective_glass`; a human physics-prop/hitbox trace, multiple
human players, other clients and client-only targets remain unverified. It does
not install a continuous hook.

## Optional Dash Reality adapter

The source declares a separate server-side `inspect_dash_entity` tool for the
read-only Dash Reality Development API-1. The adapter checks provider and
snapshot versions and returns a small, validated selection of fields. Its
offline fixture checks the absent, incompatible, failing and valid provider
paths. On 2026-10-28 an isolated 64-bit dedicated Sandbox server loaded both
real addons. A disposable prop returned matching identity and physics data via
the Dash API, adapter and package run function; absent/incompatible provider
and invalid entity paths passed. Deferred prop removal was verified. The package
function was invoked directly from server Lua, not through GTerm MCP. Renewed
package consent and an MCP test subsequently passed in an isolated dedicated
server: a live player returned a snapshot, and an invalid entity returned
`invalid_entity`. Provider-absent, frozen-carrier and multiplayer paths have not
been validated through MCP.

The first version provides seven GTerm package tools for session status,
chat, entity and scene inspection, and offscreen capture.

On 2026-10-28, the addon was loaded in a fresh local single-player Sandbox
session. All seven tools were called through GTerm MCP after package consent;
the capture tool produced a PNG and saved completion report. Chat was received
from the listen host; parsing and capture lifecycle were also checked with
isolated fixtures.

These checks cover the tested local session. Remote and dedicated servers,
multiplayer privacy and access behavior, and sustained load have not yet been
validated. A separate ordinary human chat message was not observed in the final
check. GTerm package discovery requires a reachable client realm; server-side
tools require an appropriate reachable server realm.
