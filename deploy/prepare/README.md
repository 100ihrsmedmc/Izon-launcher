# The prepare service

`tools/prepare_service.py` prepares a player's resources on a machine that has a JDK, so the phone
does not have to: [../../ios/PREPARATION.md](../../ios/PREPARATION.md) records why it cannot. This
folder runs it. The image builds `horizon-prepare` and carries Java 25; Caddy puts HTTPS in front.

## A host

Oracle's Always Free ARM machine is enough: 4 OCPUs, 24 GB of memory, 200 GB of disk and 10 TB of
outbound traffic a month, which is roughly 25,000 prepared folders. Anything with Docker and about
2 GB of memory per preparation works.

## From a browser, no computer needed

1. **Create the instance.** Oracle Cloud -> Compute -> Instances -> Create. Shape
   `VM.Standard.A1.Flex`, 4 OCPUs, 24 GB, image Ubuntu 24.04, boot volume 100 GB. Copy the public
   address.
2. **Open the ports.** Networking -> Virtual cloud networks -> your VCN -> Security lists -> Default
   -> Add ingress rules for TCP 80 and 443 from 0.0.0.0/0.
3. **Log in.** The console's Cloud Shell opens in the browser and can reach the instance with the
   key it was made with: `ssh -i ~/.ssh/<key> ubuntu@<public-ip>`.
4. **Install Docker** on the instance (Docker's own three lines, or `sudo snap install docker`).
5. **Start the service.**

       git clone https://github.com/100ihrsmedmc/Izon-launcher
       cd Izon-launcher/deploy/prepare
       cp .env.example .env      # IZON_HOST=<public-ip-with-dashes>.sslip.io
       docker compose up -d --build

   The first build compiles `horizon-prepare` on the machine: ten to twenty minutes on four cores.

6. **Check it.** `curl https://<IZON_HOST>/health` prints `ok`.

`sslip.io` needs no domain of your own: `<dotted-ip>.sslip.io` resolves to that address, so Caddy
can have a Let's Encrypt certificate for it. A real domain works the same way: point an A record at
the instance and put the name in `IZON_HOST`.

## What a request does

`POST /prepare` with `Authorization: Bearer <the player's Minecraft access token>`:

- checks the token against Mojang (`entitlements/mcstore`, then `minecraft/profile`); an account
  that does not own Java Edition is refused with 403 and nothing is downloaded
- answers `202 {"job": ..., "ahead": ...}`: the preparation happens in the background, and `ahead`
  is how many players are before this one
- downloads the pinned version's files once, into the cache's `shared` folder, for every player
- prepares that player's own folder, checks it with `--check`, and holds it until the player asks
  for it

The app then asks `GET /job/<id>` until it says `ready`, and takes the folder from
`GET /job/<id>/zip`. `GET /status` says what the queue holds, and a queue longer than `--queue` is
refused with 429 and `Retry-After`, so a player is told "busy, try again" instead of waiting on a
request that will not answer for an hour.

The token is used for those two checks and dropped. It is never written to the log, which names the
profile instead.

## Settings

| flag | default | what it does |
| --- | --- | --- |
| `--jobs` | 1 | preparations at once; each needs about 2 GB of memory |
| `--queue` | 4 | players who may wait; one more is turned away with 429 |
| `--keep-gb` | 100 | players' copies kept, the least recently used dropped first |
| `--cache` | /srv/izon-cache | where the shared files and the players' folders live |

## Watching it

    docker compose logs -f prepare     # one line per player prepared
    docker system df                   # what the cache volume holds

## A note on the free tier

Oracle may reclaim an Always Free instance that sits idle for days. A cron entry that asks the
service for `/health` every ten minutes keeps it in use:

    */10 * * * * curl -fsS https://<IZON_HOST>/health > /dev/null

Its idle rule counts CPU and memory as well, so a reclaimed instance is possible. Recreating it
takes the six steps above; the cache volume does not survive, and every player is prepared again on
their next launch. A five-dollar machine elsewhere has none of this to think about.
