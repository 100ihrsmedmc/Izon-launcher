---
title: IZON Prepare
emoji: 🧊
colorFrom: blue
colorTo: indigo
sdk: docker
app_port: 8098
pinned: false
short_description: Prepares IZON's Minecraft resources for a signed-in player
---

# IZON Prepare

The small service behind IZON's **Prepare** button: a player's phone posts the Minecraft access
token it already holds after signing in, the service checks it with Mojang
(`entitlements/mcstore`, then `minecraft/profile`) so only an account that owns Java Edition is
served, downloads the pinned version's files from Mojang once, prepares that player's own folder
with `horizon-prepare` and Java 25, and answers with a zip. A token is never logged; the log names
the profile.

The code is in [the repository](https://github.com/100ihrsmedmc/Izon-launcher):
`tools/prepare_service.py`, and [deploy/prepare](../prepare/README.md) runs the same service on a
machine of your own.

## Making this Space

1. [New Space](https://huggingface.co/new-space) → name `izon-prepare` → **SDK: Docker** →
   **Blank** → Public → Create.
2. In the Space, **Files → Add file → Create a new file**, name it `Dockerfile`, and paste
   [the Dockerfile beside this README](Dockerfile). Then replace this file's content with this
   README (the block at the top is what tells the Space how to run it).
3. The Space builds for ten to twenty minutes (it compiles `horizon-prepare`) and then says
   **Running**. Its address is `https://<your-name>-izon-prepare.hf.space`.
4. `curl https://<your-name>-izon-prepare.hf.space/health` answers `ok`.

`IZON_REF` in the Dockerfile names the branch it clones. It points at the pull request that brings
this service; once that is merged, change it to `main` (or drop the `--branch`).

## What to expect from the free tier

Two vCPUs, 16 GB of memory, 50 GB of disk that starts empty again after a restart, and a Space that
sleeps when nobody uses it (the first request after a sleep waits about a minute). A preparation
takes one to two minutes here instead of the half-minute four cores give. That carries a few dozen
players; past that, [deploy/prepare](../prepare/README.md) on a machine of your own is the next
step.

## Checks

    curl -s https://<name>.hf.space/health
    curl -s -X POST -H "Authorization: Bearer <a Minecraft token>" \
         https://<name>.hf.space/prepare -o resources.zip

`tools/prepare_service_test.py` in the repository checks the gate, the shared download, the cache
and the zip without a phone, an account or the 700 MB.
