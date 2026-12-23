# Builds the static Linux executable: docker build -f scripts/release/linux.Dockerfile -o out .
FROM ocaml/opam:alpine-ocaml-5.4 AS build
RUN opam install --yes dune
# libcurl and everything behind it, to be linked statically.
RUN sudo apk add --no-cache pkgconf curl-dev curl-static openssl-libs-static zlib-static nghttp2-static brotli-static zstd-static libidn2-static libpsl-static libunistring-static
WORKDIR /home/opam/grimoire
COPY --chown=opam dune-project dune-workspace dune ./
COPY --chown=opam vendor vendor
COPY --chown=opam core core
COPY --chown=opam native native
COPY --chown=opam bin bin
ARG TARGETARCH
RUN --mount=type=cache,id=grimoire-$TARGETARCH,target=/home/opam/grimoire/_build,uid=1000,sharing=locked GRIMOIRE_STATIC=1 opam exec -- dune build --profile release ./bin/main.exe && strip -o /tmp/ghostpaw-grimoire _build/default/bin/main.exe

FROM scratch
COPY --from=build /tmp/ghostpaw-grimoire /ghostpaw-grimoire
