#!/usr/bin/env bash
cd "$(dirname "$0")" || exit 1
if ! command -v node >/dev/null 2>&1; then
  echo "需要 Node.js 18+ ：https://nodejs.org"
  exit 1
fi
exec node server.js "${1:-2333}"
