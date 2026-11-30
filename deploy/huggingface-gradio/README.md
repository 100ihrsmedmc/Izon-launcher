---
title: IZON Prepare
emoji: 🧊
colorFrom: blue
colorTo: indigo
sdk: gradio
app_file: app.py
app_port: 7860
python_version: "3.12"
pinned: false
short_description: Prepares IZON's Minecraft resources for a signed-in player
---

# IZON Prepare

The service behind IZON's **Prepare** button. A player's phone posts the Minecraft access token it
already holds after signing in; the service checks it with Mojang (`entitlements/mcstore`, then
`minecraft/profile`) so only an account that owns Java Edition is served, downloads the pinned
version's files from Mojang once, prepares that player's own folder with `horizon-prepare` and Java
25, and answers with a zip. A token is never logged; the log names the profile.

## Why the Gradio SDK

Hugging Face asks for a paid plan to create a Docker Space, but a free personal account may still
host two Gradio Spaces. The Gradio runtime runs one file and watches one port, so `app.py` is not a
Gradio app at all: it fetches Java 25 and the `horizon-prepare` binary that a plain Space image
lacks, then hands the port to `tools/prepare_service.py` from
[the repository](https://github.com/100ihrsmedmc/Izon-launcher).

## Making this Space

1. [New Space](https://huggingface.co/new-space) -> name `izon-prepare` -> **SDK: Gradio** ->
   **Blank** -> Public -> Create.
2. Add `app.py` and `requirements.txt` from this folder (Files -> Add file), and replace `README.md`
   with this one: the block at the top tells the Space how to run it.
3. The Space builds in a few minutes and says **Running** at
   `https://<your-name>-izon-prepare.hf.space`.
4. `curl https://<your-name>-izon-prepare.hf.space/health` answers `ok`.

## What to expect

The first request after the Space has been asleep waits about a minute while Java and the binary
are fetched. The disk is ephemeral, so a restart empties the cache and the next player waits for a
preparation again. A preparation here takes a minute or two. That carries a few dozen players; past
that, [deploy/prepare](../prepare/README.md) on a machine of your own is the next step.

## Checks

    curl -s https://<name>.hf.space/health
    curl -s -X POST -H "Authorization: Bearer <a Minecraft token>" \
         https://<name>.hf.space/prepare          # {"job": "...", "ahead": 0}
    curl -s https://<name>.hf.space/job/<job>     # waiting, preparing or ready
    curl -s https://<name>.hf.space/job/<job>/zip -o resources.zip
    curl -s https://<name>.hf.space/status        # what the queue holds

`tools/prepare_service_test.py` in the repository checks the gate, the shared download, the cache
and the zip without a phone, an account or the 700 MB.
