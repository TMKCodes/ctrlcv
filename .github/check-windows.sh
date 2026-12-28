#!/usr/bin/env bash
# Starts the app like a user would, and waits until it has made its settings. That
# takes the plugins, the pairing certificate and the server for the phone.
set -u
settings="$(cygpath "$APPDATA")/io.github.ctrlcv/ctrlcv/ctrlcv.json"
"$1" > app.log 2>&1 &
app=$!
for _ in $(seq 60); do
  [ -s "$settings" ] && break
  sleep 1
done
sleep 5
cat app.log
kill -0 $app || { echo "::error::It ended by itself"; exit 1; }
kill $app
[ -s "$settings" ] || { echo "::error::It made no settings"; exit 1; }
