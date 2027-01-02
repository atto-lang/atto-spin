#!/usr/bin/env bash
# Guests announce the ephemeral loopback port as the first complete stdout line.
wait_for_guest_port() {
  local pid=$1 output=$2 attempt line
  for ((attempt=0;attempt<300;attempt++)); do
    if ! kill -0 "$pid" 2>/dev/null; then
      echo 'guest exited before announcing its port' >&2
      return 1
    fi
    # read sets line even on EOF. Never use a partial announcement.
    if IFS= read -r line <"$output"; then
      if [[ $line =~ ^[1-9][0-9]{0,4}$ ]] && ((line <= 65535)); then
        printf '%s\n' "$line"
        return 0
      fi
      printf 'invalid guest port announcement: %q\n' "${line:0:80}" >&2
      return 1
    fi
    sleep 0.1
  done
  echo 'guest did not announce a complete port within 300 readiness polls' >&2
  return 1
}
