# IZON's prepare service on a Hugging Face Space (Docker SDK, free CPU: 2 vCPUs, 16 GB, 50 GB).
# The Space holds only this file and the README beside it: the sources come from the repository, so
# a change there is a Space restart away. The build compiles horizon-prepare once (ten to twenty
# minutes) and the image then carries Java 25 for the exporters.
FROM rust:1-bookworm AS build
ARG IZON_REF=izon/ios-allocator-and-memory-fit
RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates \
 && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch ${IZON_REF} https://github.com/100ihrsmedmc/Izon-launcher /src
WORKDIR /src
RUN cargo build --release -p horizon-prepare

FROM eclipse-temurin:25-jdk
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 ca-certificates \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build /src/research-lock.json /app/research-lock.json
COPY --from=build /src/mods /app/mods
COPY --from=build /src/tools/prepare_download.py /app/tools/prepare_download.py
COPY --from=build /src/tools/prepare_service.py /app/tools/prepare_service.py
COPY --from=build /src/target/release/horizon-prepare /app/target/release/horizon-prepare
# A Space's disk is ephemeral: the cache lives in /tmp and starts empty after every restart.
ENV HOME=/tmp
EXPOSE 8098
CMD ["python3", "tools/prepare_service.py", "--port", "8098", "--cache", "/tmp/izon-cache", "--keep-gb", "35", "--jobs", "1"]
