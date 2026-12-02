# Preparing the resources: what `horizon-prepare` does, and why iOS cannot do it yet

The game does not read Minecraft's jars. It reads a resource folder `horizon-prepare` builds from
them: 23,204 files on the pinned version, of which most are *derived* from vanilla code rather than
copied out of it. This file records what that preparation needs, so the next person does not have to
re-derive it.

## What preparation does

`crates/horizon-prepare` (`lib.rs`, `prepare_impl`) runs, in order:

1. **Find Java.** `java::find_runtime(lock.java_major, …)`, and `lib.rs` says why it is first:
   *"Java first: nothing below can finish without it"*. Every step afterwards runs in a `Run` that
   carries the `Jdk`.
2. **Import and verify** the player's own jars against `research-lock.json` (Rust, `artifacts.rs`).
3. **Compile or reuse the exporter bundle** (`exporters.rs`). Horizon's own Java classes
   (`mods/horizon/src/test/java/dev/horizonlab/parity/Vanilla*Exporter.java`) are compiled with
   `javac --release <pinned> -proc:none` against the pinned jars, then every class is verified with
   `-Xverify:all`. Release builds ship the compiled `exporters/server` and `exporters/client`
   instead, so that step needs only a runtime.
4. **Run the exporters** (`steps` in `lib.rs`): the server worker, the client worker, the command
   registries, the creative tabs, and vanilla's own data generator (`net.minecraft.data.Main`) — five
   JVMs on four lanes, holding Minecraft's initialised registries. They write block behaviour,
   entity models, collision and shape tables, data fixers, command trees, creative tabs, world
   generator tables, fonts, sounds and the rest.
5. **Copy and index** the client's assets and data (Rust, `sounds.rs`, `files.rs`, `inventory.rs`,
   `survival.rs`, `artifacts.rs`), and write `horizon-resources.json`.

Measured upstream (`docs/launcher-preparation.md`): 45–180 s and about 1.06 GB across the JVMs on a
laptop, 63–66 s of it with the batch JVM options.

## Why the app cannot do it today

- **No JVM in the app.** IZON runs the game natively (Rust, `crates/horizon-ios`); nothing in
  `ios/` links a Java runtime. There is no `libjvm`, no classpath, no `JNI_CreateJavaVM`.
- **iOS forbids the way `horizon-prepare` starts Java.** It spawns processes with
  `std::process::Command` (`java.rs`, `exporters.rs`). Third-party apps cannot `fork`/`exec`;
  `Command::new("java")` fails at run time on iOS whatever is bundled.
- **The exporters are Java bytecode compiled against Minecraft's own classes.** Reimplementing them
  in Rust means reimplementing vanilla's data generation — a rewrite of the engine this port
  explicitly does not do.
- **They are not optional.** The client reads `horizon-resources.json` and the files beside it
  (`crates/horizon-client-render/src/assets.rs`), so skipping the exporters yields a resource folder
  that does not load.

## Preparing without a computer of your own

`horizon-prepare` needs a JDK and a machine that can run one, which the phone cannot do yet. A
GitHub runner can: **Actions → Prepare → Run workflow** builds `horizon-prepare`, downloads the
pinned version's files from Mojang (`tools/prepare_download.py`, the same set the app's Download
fetches), runs the exporters with Java 25, checks the folder with `--check`, and leaves `26.3` as
the run's artifact. On the phone: download the artifact, unzip it in Files, then **Game files →
Import…** and choose the folder.

The folder holds files derived from Minecraft, so it stays out of the tree: the run keeps it three
days, and it should be deleted once imported.

## Preparing without a server, in Cloud Shell

[../deploy/cloud-shell](../deploy/cloud-shell/README.md) is the shortest path for one player who has
no computer and no card: Cloud Shell is free, runs the same three commands, and hands the finished
`26.3.zip` to the phone through its download button. Import it in Settings -> Game files.

## Preparing for a player, from a server

`tools/prepare_service.py` runs the same preparation for one signed-in player and hands that player
the folder. The app posts the Minecraft access token it already holds after sign-in; the service
checks it against Mojang's own services first (`entitlements/mcstore`, then `minecraft/profile`), so
only an account that owns Java Edition is served, and it downloads the version's files from Mojang's
CDN for that request, as the desktop flow does. Each player's copy is cached under their own id and
never handed to anyone else; no token is logged.

Preparations run one after another, so a burst of players would leave the last of them on a request
for an hour. The service answers with a job instead: `POST /prepare` returns `{"job": ..., "ahead":
...}` at once, `GET /job/<id>` says `waiting`, `preparing` or `ready` and how many players are still
ahead, `GET /job/<id>/zip` streams the folder when it is ready, and `GET /status` says what the
queue holds. A queue longer than `--queue` is refused with 429 and `Retry-After`, which is what the
app shows as "busy, try again in a minute" instead of a screen that never moves.

    cargo build --release -p horizon-prepare
    JAVA_HOME=/path/to/jdk-25 python3 tools/prepare_service.py --port 8098 --cache /srv/izon-cache

A host needs JDK 25, about 2 GB of memory and 1.5 GB of disk per player prepared (700 MB of
downloads, 690 MB of resources, and the zip); [../deploy/prepare](../deploy/prepare/README.md) runs
it with Docker and HTTPS on a free ARM machine, and
[../deploy/huggingface-gradio](../deploy/huggingface-gradio/README.md) runs it on a Hugging Face
Space that a free account may host, which asks for no card. `tools/prepare_service_test.py` checks
the gate, the queue and the player's place in it, the cache and the zip without a phone, an account
or the 700 MB: a stub answers as Mojang does, and a two-line script stands in for the preparer.

What the app still needs is the other half: a Prepare button that posts its token, downloads the zip
with progress, and unpacks it into `Documents/resources/26.3`.

## What a real on-device preparation needs

In order, and each is a project of its own:

1. An **iOS JVM**. There is no official OpenJDK for iOS; the builds used by iOS Java launchers are
   interpreter-only (`zero`) ports, GPLv2+CE, roughly 80–150 MB per slice. IZON would have to build
   and ship one, with its source offer, and add it to `THIRD_PARTY_NOTICES.md`.
2. **JNI instead of `Command`.** `horizon-prepare` would need a second backend that creates one
   in-process JVM and calls the exporter classes reflectively, and the app would need a Rust target
   for it (`crates/horizon-ios` does not build `horizon-prepare`).
3. **The precompiled exporter bundle** shipped in the app (the release path already produces it), so
   `javac` is not needed on the device.
4. **A time and memory budget.** Interpreted, the exporters will be several times slower than the
   laptop numbers above, with a peak around 1 GB. That has to be measured on a device before it can
   be promised.

None of that exists in this repository, and none of it can be validated from Linux CI: it needs a
device, a JVM build, and a signed-in Minecraft owner.

## What must not be done

- **Shipping the prepared resources in the IPA.** They are derived from Mojang's assets and code;
  redistributing them is not allowed by the EULA, and it is why Horizon makes every player prepare
  from their own copy. `ios/README.md` says the same.
- **Silently skipping the exporters.** The result looks prepared and fails at load.

## What IZON does today

- Downloads every input on the device: version file, client jar, libraries, natives, logging
  setup, asset index and all asset objects, verified against Mojang's sizes and SHA-1s, resumable,
  with a free-space check (`ios/Horizon/GameFiles/`).
- Prepares on a computer with the upstream tool and imports the `26.3` folder in the launcher
  (Files) — `ios/README.md`, "Resources".
