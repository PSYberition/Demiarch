#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Checks hardware detection against saved machines, without touching this one.
#
#   core/tests/run-hardware-tests.sh            run every fixture
#   core/tests/run-hardware-tests.sh NAME...    run only those
#
# Each folder in fixtures/ is one machine:
#   root/            a fake sys/, proc/ and usr/lib/modules/ tree, read via DEMIARCH_SYSROOT
#   expect.conf      KEY="value" lines that the generated hardware.conf must contain exactly
#   virtualization   optional, the answer systemd-detect-virt would give (default: none)
#
# The same fixtures also feed "core/install.sh --dry-run" (see run-install-plan-tests.sh).
# ──────────────────────────────────────────────────────────────────────────────────────────────
set -euo pipefail
# Personal choices from the environment would change the results.
unset DEMIARCH_LIB32_DRIVERS DEMIARCH_LOCAL_CONF

tests_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
demiarch=$tests_directory/../bin/demiarch
fixtures_directory=$tests_directory/fixtures
work_directory=$(mktemp -d)
trap 'rm -rf "$work_directory"' EXIT

passed=0 failed=0
declare -a fixture_names=("$@")
if (( ${#fixture_names[@]} == 0 )); then
  for fixture in "$fixtures_directory"/*/; do [[ -f $fixture/expect.conf ]] && fixture_names+=("$(basename "$fixture")"); done
fi

for name in "${fixture_names[@]}"; do
  fixture=$fixtures_directory/$name
  if [[ ! -f $fixture/expect.conf ]]; then
    echo "FAIL $name: no fixture by that name"; failed=$(( failed + 1 )); continue
  fi
  virtualization=none
  [[ -f $fixture/virtualization ]] && virtualization=$(< "$fixture/virtualization")
  output=$work_directory/$name.conf

  if ! DEMIARCH_SYSROOT=$fixture/root DEMIARCH_VIRT=$virtualization \
    DEMIARCH_HARDWARE_FILE=$output NO_COLOR=1 \
    "$demiarch" hardware --write > "$work_directory/$name.log" 2>&1; then
    echo "FAIL $name: demiarch hardware --write failed"
    sed 's/^/    /' "$work_directory/$name.log"
    failed=$(( failed + 1 )); continue
  fi

  # The file must also be valid bash that sources cleanly.
  # shellcheck disable=SC1090  # the file was just generated
  if ! ( set +u; source "$output" ) 2>"$work_directory/$name.source"; then
    echo "FAIL $name: hardware.conf does not source cleanly"
    failed=$(( failed + 1 )); continue
  fi

  missing=0
  while IFS= read -r expected; do
    [[ -z $expected || $expected == '#'* ]] && continue
    if ! grep -qxF -- "$expected" "$output"; then
      (( missing )) || echo "FAIL $name"
      key=${expected%%=*}
      printf '    expected %s\n    got      %s\n' "$expected" \
        "$(grep -m1 "^$key=" "$output" || echo "(no $key line)")"
      missing=$(( missing + 1 ))
    fi
  done < "$fixture/expect.conf"
  if (( missing )); then failed=$(( failed + 1 ))
  else echo "ok   $name"; passed=$(( passed + 1 )); fi
done

# The environment overrides local.conf and the default: no 32-bit drivers on request.
if DEMIARCH_SYSROOT=$fixtures_directory/nvidia-desktop/root DEMIARCH_VIRT=none \
  DEMIARCH_LIB32_DRIVERS=no DEMIARCH_HARDWARE_FILE=$work_directory/lib32.conf NO_COLOR=1 \
  "$demiarch" hardware --write >/dev/null 2>&1 \
  && grep -qx 'LIB32_DRIVERS="no"' "$work_directory/lib32.conf"; then
  echo "ok   DEMIARCH_LIB32_DRIVERS=no turns the 32-bit drivers off"; passed=$(( passed + 1 ))
else
  echo "FAIL DEMIARCH_LIB32_DRIVERS=no did not turn the 32-bit drivers off"
  failed=$(( failed + 1 ))
fi

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
