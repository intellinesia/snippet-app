#!/usr/bin/env bash
set -u -o pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: $0 command [argument ...]" >&2
  exit 2
fi

output_file="$(mktemp)"
cleanup() {
  rm -f "$output_file"
}
trap cleanup EXIT

run_command() {
  "$@" 2>&1 | tee "$output_file"
  local pipe_status=("${PIPESTATUS[@]}")
  if [ "${pipe_status[0]}" -ne 0 ]; then
    return "${pipe_status[0]}"
  fi
  return "${pipe_status[1]}"
}

run_command "$@"
status=$?

if [ "$status" -ne 0 ] && grep -F -q 'Hash of downloaded file libsqlite3' "$output_file"; then
  echo "sqlite native asset checksum mismatch; retrying command once."
  run_command "$@"
  status=$?
fi

exit "$status"
