#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ORESLANG_COMPILER:?server adapter required}"
startup=${SPIN_GUEST_STARTUP_SECONDS:-30}
[[ $startup =~ ^[1-9][0-9]{0,3}$ ]] || exit 64
tmp=$(mktemp -d)
guest=
cleanup() {
  local status=$?
  if [[ -n "$guest" ]]; then
    kill "$guest" 2>/dev/null || true
    wait "$guest" 2>/dev/null || true
  fi
  if ((status)); then
    cat "$tmp/err" >&2
    for file in "$tmp"/*.headers; do
      if [[ -f "$file" ]]; then cat "$file" >&2; fi
    done
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

start() {
  local example=$1
  : >"$tmp/out"
  : >"$tmp/err"
  "$ORESLANG_COMPILER" --platform=server --allow-net=127.0.0.1:0 "examples/$example.atto" >"$tmp/out" 2>"$tmp/err" &
  guest=$!
  port=
  for ((i=0;i<startup*10;i++)); do
    kill -0 "$guest"
    if read -r port <"$tmp/out"; then break; fi
    sleep 0.1
  done
  [[ $port =~ ^[1-9][0-9]{0,4}$ ]]
  ((port <= 65535))
}

stop() {
  local reply
  reply=$(curl -q --noproxy '*' -fsS --max-time 10 "http://127.0.0.1:$port/__stop")
  [[ $reply == stop ]]
  for ((i=0;i<100;i++)); do
    if ! kill -0 "$guest" 2>/dev/null; then
      wait "$guest"
      guest=
      return
    fi
    sleep 0.1
  done
  echo "guest did not shut down" >&2
  return 1
}

header() {
  local file=$1 name=$2
  awk -F ': *' -v name="$name" '
    tolower($1) == tolower(name) {
      gsub(/\r$/, "", $2)
      print $2
      found++
    }
    END { if (found != 1) exit 1 }
  ' "$file"
}

request() {
  local route=$1 index=$2 prefix="$tmp/$1-$2" code
  printf 'request %s — café 😀\n' "$index" >"$prefix.expected"
  code=$(curl -q --noproxy '*' -sS --max-time 15 -D "$prefix.headers" \
    -o "$prefix.body" -w '%{http_code}' --data-binary "@$prefix.expected" \
    "http://127.0.0.1:$port/$route")
  [[ $code == 200 ]]
  cmp "$prefix.expected" "$prefix.body"
  [[ $(header "$prefix.headers" 'Content-Type') == 'text/plain; charset=utf-8' ]]
}

parallel_batch() {
  local route=$1 count=$2
  local -a pids=()
  for ((index=1;index<=count;index++)); do
    request "$route" "$index" &
    pids+=("$!")
  done
  local failed=0
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then failed=1; fi
  done
  ((failed == 0))
}

verify_receives() {
  local route=$1 count=$2 expected_peak=$3
  local sequence peak max_peak=0
  : >"$tmp/$route.sequences"
  for ((index=1;index<=count;index++)); do
    [[ $(header "$tmp/$route-$index.headers" 'X-Actor-Mode') == "$route" ]]
    sequence=$(header "$tmp/$route-$index.headers" 'X-Receive-Sequence')
    peak=$(header "$tmp/$route-$index.headers" 'X-Receive-Peak')
    [[ $sequence =~ ^[1-9][0-9]*$ ]]
    ((sequence <= count))
    [[ $peak =~ ^[1-9][0-9]*$ ]]
    ((peak <= count))
    if ((peak > max_peak)); then max_peak=$peak; fi
    printf '%s\n' "$sequence" >>"$tmp/$route.sequences"
  done
  # Both routes use a one-worker pool. Unique 1..N sequences prove that
  # independent fresh actors did not produce the apparent concurrency.
  sort -n "$tmp/$route.sequences" >"$tmp/$route.sorted"
  seq "$count" >"$tmp/expected"
  cmp "$tmp/expected" "$tmp/$route.sorted"
  if [[ $expected_peak == serial ]]; then
    ((max_peak == 1))
  else
    ((max_peak >= 2))
  fi
  echo "$route responses=$count receive_peak=$max_peak"
}

start unary_http
parallel_batch unary 8
stop

start serial_concurrent
parallel_batch serial 8
verify_receives serial 8 serial
parallel_batch concurrent 8
verify_receives concurrent 8 concurrent
stop

start pooled_http
: >"$tmp/workers"
for ((index=1;index<=16;index++)); do
  request pooled "$index"
  [[ $(header "$tmp/pooled-$index.headers" 'X-Actor-Mode') == pooled ]]
  identity=$(header "$tmp/pooled-$index.headers" 'X-Worker')
  sequence=$(header "$tmp/pooled-$index.headers" 'X-Receive-Sequence')
  [[ -n $identity && $sequence =~ ^[1-9][0-9]*$ ]]
  printf '%s %s\n' "$identity" "$sequence" >>"$tmp/workers"
done
# Each worker starts its own sequence at one and is reused. The pool must
# never create more than four current workers for these successful requests.
awk '
  {
    if ($2 != ++count[$1]) exit 1
  }
  END {
    workers = 0
    for (worker in count) {
      if (count[worker] < 2) exit 1
      workers++
    }
    if (workers != 4) exit 1
    print "pooled workers=" workers " responses=16"
  }
' "$tmp/workers"
stop
echo 'SPIN_ACTOR_PROFILES_GUEST_PASS unary=8 serial=8 concurrent=8 pooled=16'
