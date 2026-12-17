# images/restic-backup/Dockerfile
# syntax=docker/dockerfile:1

# restic >= 0.20 needs Go >= 1.26.10 to build (BUG-018).
ARG GO_IMAGE=docker.io/library/golang:1.26-alpine@sha256:d34389256c71ba781b9caf896befc399bc5327885fe91de8d3edf449a6c04b2c

FROM ${GO_IMAGE} AS builder
ARG resticVersion=v0.20.0
ARG opensshVersion=9.9p1

RUN apk add --no-cache \
    git \
    wget \
    build-base \
    autoconf \
    musl-dev \
    zlib-dev \
    zlib-static \
    openssl-dev \
    openssl-libs-static \
    ca-certificates

RUN mkdir -p /out

# restic — static Go binary, source-pinned (Renovate: resticVersion)
RUN CGO_ENABLED=0 go install github.com/restic/restic/cmd/restic@${resticVersion} \
    && cp "$(go env GOPATH)/bin/restic" /out/restic

# openssh client — built from source, statically linked (Renovate: opensshVersion).
# --with-privsep-path=/tmp: privsep only applies to sshd, not the ssh client,
# but configure requires a path that exists — /tmp is a harmless placeholder
# in the builder stage and is never carried into the final scratch image.
RUN wget -O /tmp/openssh.tar.gz \
      "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-${opensshVersion}.tar.gz" \
    && tar -xzf /tmp/openssh.tar.gz -C /tmp \
    && cd /tmp/openssh-${opensshVersion} \
    && ./configure LDFLAGS=-static --with-privsep-path=/tmp \
    && make ssh \
    && cp ssh /out/ssh

COPY wrapper/ /src/wrapper/
# The wrapper's tests run in every build, CI's included.
RUN cd /src/wrapper \
    && CGO_ENABLED=0 go vet ./... \
    && CGO_ENABLED=0 go test ./... \
    && CGO_ENABLED=0 go build -trimpath -ldflags='-s -w' -o /out/wrapper . \
    && strip /out/restic /out/ssh \
    && printf 'root:x:0:0:root:/root:/bin/sh\n' > /out/passwd \
    && printf 'root:x:0:\n' > /out/group

FROM scratch
COPY --from=builder /out/restic /usr/bin/restic
COPY --from=builder /out/ssh /usr/bin/ssh
COPY --from=builder /out/wrapper /usr/local/bin/wrapper
COPY --from=builder /out/passwd /etc/passwd
COPY --from=builder /out/group /etc/group
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
ENTRYPOINT ["/usr/local/bin/wrapper"]
