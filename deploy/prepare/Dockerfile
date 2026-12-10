# The prepare service: horizon-prepare, the JDK 25 its exporters need, and the HTTP service a
# player's phone talks to (tools/prepare_service.py). Build from the repository root:
#
#   docker build -f deploy/prepare/Dockerfile -t izon-prepare .
#
# The runtime copies only what --prepare reads from --root: research-lock.json and mods/, which
# `tests/` and the docs are not part of.
FROM rust:1-bookworm AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY rust-toolchain.toml ./
COPY crates ./crates
COPY third_party ./third_party
RUN cargo build --release -p horizon-prepare

FROM eclipse-temurin:25-jdk
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 ca-certificates \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build /src/target/release/horizon-prepare /app/target/release/horizon-prepare
COPY research-lock.json /app/research-lock.json
COPY mods /app/mods
COPY tools/prepare_download.py tools/prepare_service.py /app/tools/
VOLUME /srv/izon-cache
EXPOSE 8098
ENTRYPOINT ["python3", "tools/prepare_service.py", "--port", "8098", "--cache", "/srv/izon-cache"]
CMD ["--keep-gb", "100"]
