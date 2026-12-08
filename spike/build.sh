#!/bin/bash
# Builds spike/meet-spike and signs it ad hoc.
set -euo pipefail
cd "$(dirname "$0")"
swiftc -O -o meet-spike main.swift
codesign --force --sign - meet-spike
codesign -dv meet-spike 2>&1 | grep -E "Signature|Identifier"
