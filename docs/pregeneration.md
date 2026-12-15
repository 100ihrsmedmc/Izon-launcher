# Pregeneration: `/pregen`

`/pregen` generates every chunk of a square or a circle ahead of the players, lights it and saves it, as
Chunky does on a Java server. It is Horizon's own command (vanilla has none), available in single player
with cheats on and to operators (level 2) on a server, from the chat or the server console
(`horizon-server cmd pregen start 2500`).

It is off until you turn it on, so `/help` and the command tree stay vanilla's:

- a server: `horizon-pregen = true` under `[properties]` in `server.toml` (or `horizon-pregen=true` in a
  vanilla folder's `server.properties`), then restart it;
- single player and LAN: turn on **Options → Horizon Settings... → Extras... → Chunk pregeneration**.
  The choice is saved in `horizon-extras.txt` and applies immediately, including in an open world.
  Cheats must still be enabled. `--pregen` also works and keeps the command enabled for that run,
  even when the saved switch is off.

Turning the switch off hides the command again; it does not cancel a running task. Use `/pregen cancel`
first, or turn the switch back on to manage it. A server you join controls its own commands: this
setting only applies to worlds you host.

```text
/pregen start <radius> [square|circle] [<x> <z>]   radius in blocks; the centre defaults to where you
                                                   stand (the world spawn from the console)
/pregen status                                     chunks done, chunks per second, time left
/pregen pause | continue                           stop scheduling new chunks, and go on
/pregen cancel                                     stop; what is done stays saved
```

The area is the chunks within `radius / 16` chunks of the centre chunk: a square of side
`2 * (radius / 16) + 1` (radius 2500 is 313 x 313 = 97,969 chunks), or the chunks whose distance from the
centre chunk is at most `radius / 16`. It runs in the dimension the command was run in; that level keeps
ticking while the task runs, whoever is in it. The progress goes to the server log every five seconds
and to the player who started it, and once more when it is done. A task is not kept across a restart:
start it again and the chunks already saved load instead of generating.

On a server with `max_view_distance` set ([hosting](hosting.md#seeing-further-max_view_distance)), the
players see the pregenerated chunks past `view_distance` as well: that ring only sends saved chunks.

## From Video Settings

A world this window hosts also preloads from **Options → Video Settings... → Performance → Preloading**
(the Performance page when the settings are on the shell; the same page in the world and in the title
menu, where it is greyed out):

- **Chunk Preloading** starts or stops the task; **Preload Chunks** is its target, from 1,000 to
  100,000 chunks in steps of 1,000, and warns past 10,000 (disk and time, not speed: the render distance
  is never touched). The estimate under it and the time left next to the progress are rough, from
  chunks a second so far;
- **Pause Preloading** and **Cancel Preloading** reach a running task. A target already reached is not
  started again.

It runs the same task `/pregen start <chunks> square` runs, and needs no cheats: the switch is the
player's own choice on a world the window hosts (single player and the LAN host, whose server thread
keeps `horizon-extras.txt`'s `pregen` switch off, so `/pregen` keeps needing cheats). On a server you
joined the rows say it is not available: that server decides its own chunks.

The start is handed to the world's server on the first tick with a player in it, at the player's
chunk, once per world open; turning the switch on in an open world starts it at once. It runs in the
dimension the player is in; leaving that dimension or the world leaves the task paused there, and
`/pregen status` on the server thread reports it.

## How it works

- `horizon_client::pregen::Pregen` cuts the area into strips at most 256 chunks wide and sweeps each
  north to south with a band of rows (`streaming::Band`) holding about a thousand chunks, and at most
  eight rows: a small target is not its whole area in flight, which a phone cannot hold.
- Streaming treats the band like a player's area: it generates its chunks and the rings around them that
  decoration and light need, and lights its own chunks. Its chunks rank after the players' own view and
  then row by row (`Ranges::priority`, `Band::priority`), because nothing counts as done until the
  band's first row is whole. Once every chunk of the band's first row is lit
  and post-processed (`LevelChunk.postProcessGeneration`, which vanilla runs before a chunk is FULL), the
  band moves down a row; the rows that fall out of its reach unload and are saved like any chunk the
  players leave, so memory holds only the rows in flight.
- The chunks a band reaches are ranked for decoration row by row as they come within its reach
  (`Streaming::set_band`). Decoration is order dependent where neighbours' writes overlap
  (`DecorationOrder`), and this makes a task decorate in the same order however its jobs are timed and
  shared among the workers: the same seed gives the same chunks.
- Between server ticks the server waits for the workers' results and hands out the next jobs at once
  (`Streaming::wait`, `pump_chunks`), instead of once a tick: a chunk passes through five jobs
  (generate, decorate, finish, light, save), each needing its neighbours' earlier ones.

The chunks of the band's outer ring are finished (FULL) but not lit, as at the edge of what a player has
loaded; they light when their neighbours load later.
