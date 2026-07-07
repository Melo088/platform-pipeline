# Multi-stage build shared by both services; select with --build-arg SERVICE=gateway|quotes.
FROM golang:1.26 AS build
ARG SERVICE
ARG VERSION=dev
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X main.version=${VERSION}" \
    -o /out/service ./cmd/${SERVICE}

# Distroless static: no shell, no package manager, near-zero CVE surface for Trivy.
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/service /service
USER nonroot
ENTRYPOINT ["/service"]
