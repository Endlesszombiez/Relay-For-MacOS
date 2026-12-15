FROM --platform=$BUILDPLATFORM golang:1.26-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
COPY cmd/relay-server ./cmd/relay-server
COPY internal/tunnel ./internal/tunnel
RUN CGO_ENABLED=0 go test -mod=readonly ./cmd/relay-server ./internal/tunnel
ARG TARGETOS TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -mod=readonly -trimpath -ldflags="-s -w" -o /relay-server ./cmd/relay-server
FROM scratch
COPY --from=build /relay-server /
USER 65532:65532
ENTRYPOINT ["/relay-server"]
