#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tests/guest-port.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Advance the readiness loop without wall-clock sleeps or network requests.
unset SPIN_GUEST_STARTUP_SECONDS
polls=0
sleep() {
  [[ $1 == 0.1 ]] || exit 1
  polls=$((polls + 1))
}

reject() {
  local expected=$1
  if wait_for_guest_port "$$" "$tmp/out" >"$tmp/port" 2>"$tmp/err"; then
    echo 'accepted an invalid port announcement' >&2
    exit 1
  fi
  [[ ! -s "$tmp/port" ]]
  grep -Fq "$expected" "$tmp/err"
}

for invalid in '' 0 0123 65536 123456 ' 123' '123 ' '123/route'; do
  printf '%s\n' "$invalid" >"$tmp/out"
  reject 'invalid guest port'
done
[[ $polls == 0 ]]
for incomplete in '' 123; do
  polls=0
  printf '%s' "$incomplete" >"$tmp/out"
  reject '300 readiness polls'
  [[ $polls == 300 ]]
done
polls=0
SPIN_GUEST_STARTUP_SECONDS=2 reject '20 readiness polls'
[[ $polls == 20 ]]
for bad in 0 02 10000 '2+1'; do
  SPIN_GUEST_STARTUP_SECONDS=$bad reject 'invalid guest startup deadline'
done
[[ $polls == 20 ]]
for valid in 1 65535; do
  printf '%s\nother output\n' "$valid" >"$tmp/out"
  [[ $(wait_for_guest_port "$$" "$tmp/out") == "$valid" ]]
done

# A split write must never expose a shorter, otherwise valid port.
printf '12' >"$tmp/out"
sleep() { printf '345\n' >>"$tmp/out"; }
[[ $(wait_for_guest_port "$$" "$tmp/out") == 12345 ]]
echo 'SPIN_GUEST_PORT_CHECKS_PASS'
