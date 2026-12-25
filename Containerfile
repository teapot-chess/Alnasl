# Alnasl (hosted edition) as an image. Built by CI (image.yml) on our own runners,
# never on the server. Every dependency (Arkab included) is public: no build secret.
#
# Pinned base images; the same pair as OpenPairings, once that is on 29.2.1 too.
ARG BUILDER=docker.io/hexpm/elixir:1.20.5-erlang-29.2.1-debian-bookworm-20261218-slim
ARG RUNNER=docker.io/library/debian:bookworm-20261218-slim

# ---------------------------------------------------------------- build ----
FROM ${BUILDER} AS build

ARG BUILD_REF=unknown
ENV MIX_ENV=prod \
    BUILD_REF=${BUILD_REF}

RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential git ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /build/app
COPY mix.exs mix.lock ./
COPY config config
RUN mix local.hex --force && mix local.rebar --force && mix deps.get --only prod

COPY lib lib
COPY priv priv
COPY assets assets
COPY rel rel
COPY CHANGELOG.md CHANGELOG.md

# Order matters: assets.deploy needs the colocated hooks `mix compile` writes.
RUN mix deps.compile && mix compile && mix assets.setup && mix assets.deploy \
 && mix release alnasl

# -------------------------------------------------------------- runtime ----
FROM ${RUNNER}

RUN apt-get update \
 && apt-get install -y --no-install-recommends libstdc++6 libncurses6 openssl ca-certificates curl tzdata \
 && rm -rf /var/lib/apt/lists/*

# Same uid/gid as the data directory on the server, so a copied database keeps
# its owner and the container needs no chown.
RUN groupadd -g 989 alnasl \
 && useradd -r -u 989 -g 989 -d /var/lib/alnasl -s /usr/sbin/nologin alnasl

COPY --from=build --chown=989:989 /build/app/_build/prod/rel/alnasl /app

# Read-only root file system: the release keeps its scratch files in /tmp.
# The server has 400 MB for Alnasl: libraries are loaded when they are used,
# not all at the start, and a process gives back what it no longer needs
# after 5 small collections, not after 65,535. Its one core is shared with
# other programs: a thread with nothing to do sleeps, it does not spin.
ENV LANG=C.UTF-8 \
    HOME=/tmp \
    RELEASE_TMP=/tmp \
    RELEASE_MODE=interactive \
    ERL_FULLSWEEP_AFTER=5 \
    ERL_AFLAGS="+sbwt none +sbwtdcpu none +sbwtdio none" \
    PHX_SERVER=true \
    PORT=4006

USER 989:989
WORKDIR /app
EXPOSE 4006
CMD ["/app/bin/alnasl", "start"]
