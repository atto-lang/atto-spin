#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ORESLANG_COMPILER:?server adapter required}"
startup=${SPIN_GUEST_STARTUP_SECONDS:-30}
[[ $startup =~ ^[1-9][0-9]{0,3}$ ]] || exit 64
tmp=$(mktemp -d)
: >"$tmp/out"
"$ORESLANG_COMPILER" --platform=server --allow-net=127.0.0.1:0 examples/mixed.atto >"$tmp/out" 2>"$tmp/err" &
guest=$!
cleanup() {
  local status=$?
  kill "$guest" 2>/dev/null || true
  wait "$guest" 2>/dev/null || true
  if ((status)); then cat "$tmp/err" >&2; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
port=
for ((i=0;i<startup*10;i++)); do
  kill -0 "$guest"
  if read -r port <"$tmp/out"; then break; fi
  sleep 0.1
done
[[ $port =~ ^[1-9][0-9]{0,4}$ ]] && ((port <= 65535))
request() {
  local i=$1 mode=shared path=hello
  local -a args=()
  if ((i % 2)); then
    mode=isolated
    path='echo'
    printf 'request %s — café 😀\n' "$i" >"$tmp/$i.expected"
    args=(--data-binary "@$tmp/$i.expected")
  else
    printf 'hello from shared actor' >"$tmp/$i.expected"
  fi
  local code
  code=$(curl -q --noproxy '*' -sS --max-time 10 -D "$tmp/$i.headers" -o "$tmp/$i.body" \
    -w '%{http_code}' ${args[@]+"${args[@]}"} "http://127.0.0.1:$port/$path")
  [[ $code == 200 ]]
  tr -d '\r' <"$tmp/$i.headers" | grep -ix "X-Actor-Mode: $mode" >/dev/null
  cmp "$tmp/$i.expected" "$tmp/$i.body"
}
for ((batch=0;batch<16;batch+=4)); do
  pids=()
  for ((i=batch;i<batch+4;i++)); do
    request "$i" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do wait "$pid"; done
done
kill -0 "$guest"
echo 'SPIN_MIXED_GUEST_PASS shared=8 isolated=8'
