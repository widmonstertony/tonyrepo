#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -f "$scratch"/{cmd,web};rmdir "$scratch"' EXIT
inputs=(-module-cache-path build/saver/swiftcache app/Sources/Steam/SteamProto.swift app/Sources/Workshop/SteamItemCommand.swift)
swiftc "${inputs[@]}" tests/SteamItemCommandTests.swift -o "$scratch/cmd"
"$scratch/cmd"
swiftc "${inputs[@]}" app/Sources/Workshop/{WorkshopService,WorkshopSource,WorkshopQuery,WorkshopLink,ConnectionInterrupted}.swift tests/SteamWebActions.swift -o "$scratch/web"
"$scratch/web"
