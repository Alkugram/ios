#!/bin/bash
# Rebuilds TonSite.xcframework from go/ (needs go + gomobile: go install golang.org/x/mobile/cmd/gomobile@latest).
set -euo pipefail
cd "$(dirname "$0")/go"
export PATH="$PATH:$(go env GOPATH)/bin"
go get golang.org/x/mobile/bind >/dev/null
rm -rf ../TonSite.xcframework
gomobile bind -target=ios,iossimulator -iosversion=15.0 -trimpath -ldflags="-s -w" -o ../TonSite.xcframework .
go mod tidy >/dev/null 2>&1 || true
