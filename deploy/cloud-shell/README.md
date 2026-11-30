# Preparing without a server, in Google Cloud Shell

The resources a world plays from are built by `horizon-prepare`, which needs a JDK that the phone
does not have ([../../ios/PREPARATION.md](../../ios/PREPARATION.md)). Cloud Shell is the cheapest
place to run it: free, no card, a Linux machine in the browser with five gigabytes that persist,
and a download button that hands the finished folder to your phone.

Nothing here is a server. You run it once, carry the folder to the phone, and the launcher imports
it; when the version changes, run it again.

## Once

Open [shell.cloud.google.com](https://shell.cloud.google.com) and paste this block. It fetches the
repository, the `horizon-prepare` binary that was built for this branch, and Java 25.

    git clone --depth 1 --branch izon/ios-allocator-and-memory-fit \
        https://github.com/100ihrsmedmc/Izon-launcher ~/izon
    cd ~/izon
    mkdir -p target/release
    curl -fL -o target/release/horizon-prepare \
        https://github.com/100ihrsmedmc/Izon-launcher/releases/download/prepare-binary/horizon-prepare-linux-x86_64
    chmod +x target/release/horizon-prepare
    curl -fL -o /tmp/jdk.tar.gz \
        "https://api.adoptium.net/v3/binary/latest/25/ga/linux/x64/jdk/hotspot/normal/eclipse"
    mkdir -p /tmp/jdk && tar xzf /tmp/jdk.tar.gz -C /tmp/jdk --strip-components=1
    export JAVA_HOME=/tmp/jdk PATH=/tmp/jdk/bin:$PATH
    java -version

`java -version` should answer `openjdk version "25…"`.

## Every version

    cd ~/izon
    export JAVA_HOME=/tmp/jdk PATH=/tmp/jdk/bin:$PATH
    python3 tools/prepare_download.py --out ~/mc --server-jar ~/mc/server.jar
    target/release/horizon-prepare --prepare --minecraft-dir ~/mc \
        --server-jar ~/mc/server.jar --root ~/izon --output ~/26.3 --complete
    target/release/horizon-prepare --check --root ~/izon --output ~/26.3
    cd ~ && zip -qr 26.3.zip 26.3 && ls -lh 26.3.zip

The first line downloads Minecraft's own files (643 MB, a minute or two). The prepare takes about
half a minute and the check prints nothing and exits 0 when the folder is sound. The zip is the one
file to carry.

## Carry it to the phone

1. In Cloud Shell, the three-dot menu at the top right -> **Download** -> `~/26.3.zip`.
2. Save it in **Files** on the phone, then tap the zip once: Files extracts it to a `26.3` folder.
3. Open IZON -> **Settings** -> **Game files** -> **Import…** -> choose that `26.3` folder.
4. Play.

## What it costs and what it does not

Cloud Shell gives five gigabytes that persist for ninety days and a session that ends after twenty
minutes of sitting idle; the home folder stays. Nothing here needs a card, a project, or a server
that keeps running: the only thing that has to survive is `~/26.3.zip`, and that is on your phone.

## A computer instead

The same three commands work on any Linux or macOS machine with Java 25 installed, and on Windows
inside WSL. Copy the zip to the phone the same way: Files, tap to extract, Import.

## A server, if you have one

If you would rather point the launcher at a service that prepares on demand,
[tools/prepare_service.py](../../tools/prepare_service.py) is that service and
[../prepare/README.md](../prepare/README.md) runs it with Docker and HTTPS. The launcher takes its
address in Settings; an empty address means Download + Import, which is what the steps above feed.
