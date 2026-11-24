#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Checks the plan "core/install.sh --dry-run" prints for each saved machine in fixtures/. A dry
# run stops before the erase confirmation, and with DEMIARCH_SYSROOT set the installer refuses
# to do anything but a dry run, so this never touches a disk.
#
#   core/tests/run-install-plan-tests.sh            run every fixture with an install-expect.txt
#   core/tests/run-install-plan-tests.sh NAME...    run only those
#
# Per fixture:
#   install-expect.txt   text that must appear in the output, one piece per line; a line
#                        starting with ! is text that must not appear
#   install-env          optional KEY=value lines: DEMIARCH_DISKS, DEMIARCH_LAYOUT, and
#                        expect=failure when the installer must refuse this machine
# Without DEMIARCH_DISKS the first disk of the fixture is used.
# ──────────────────────────────────────────────────────────────────────────────────────────────
set -euo pipefail
# Personal choices from the environment would change the results.
unset DEMIARCH_LIB32_DRIVERS DEMIARCH_LOCAL_CONF

tests_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
installer=$tests_directory/../install.sh
fixtures_directory=$tests_directory/fixtures
work_directory=$(mktemp -d)
trap 'rm -rf "$work_directory"' EXIT

passed=0 failed=0
declare -a fixture_names=("$@")
if (( ${#fixture_names[@]} == 0 )); then
  for fixture in "$fixtures_directory"/*/; do
    [[ -f $fixture/install-expect.txt ]] && fixture_names+=("$(basename "$fixture")")
  done
fi

for name in "${fixture_names[@]}"; do
  fixture=$fixtures_directory/$name
  [[ -f $fixture/install-expect.txt ]] || { echo "FAIL $name: no install-expect.txt"
    failed=$(( failed + 1 )); continue; }
  DEMIARCH_DISKS='' DEMIARCH_LAYOUT='' expect=success
  if [[ -f $fixture/install-env ]]; then
    # shellcheck disable=SC1091
    source "$fixture/install-env"
  fi
  if [[ -z $DEMIARCH_DISKS ]]; then
    first=$(find "$fixture/root/sys/block" -mindepth 1 -maxdepth 1 | sort | head -n1)
    DEMIARCH_DISKS=/dev/${first##*/}
  fi
  virtualization=none
  [[ -f $fixture/virtualization ]] && virtualization=$(< "$fixture/virtualization")
  output=$work_directory/$name.out

  status=0
  env DEMIARCH_SYSROOT="$fixture/root" DEMIARCH_VIRT="$virtualization" \
    DEMIARCH_DISKS="$DEMIARCH_DISKS" DEMIARCH_LAYOUT="$DEMIARCH_LAYOUT" \
    DEMIARCH_HOSTNAME=test-machine DEMIARCH_USER=tester DEMIARCH_TIMEZONE=UTC \
    DEMIARCH_LOCALE=en_US.UTF-8 DEMIARCH_KEYMAP=us \
    bash "$installer" --dry-run < /dev/null > "$output" 2>&1 || status=$?
  sed -i 's/\x1b\[[0-9;]*m//g' "$output"

  problems=()
  if [[ $expect == failure ]]; then
    (( status != 0 )) || problems+=("expected the installer to refuse, it exited 0")
  else
    (( status == 0 )) || problems+=("install.sh --dry-run exited $status")
  fi
  while IFS= read -r piece; do
    [[ -z $piece ]] && continue
    if [[ $piece == !* ]]; then
      ! grep -qF -- "${piece#!}" "$output" || problems+=("should not appear: ${piece#!}")
    else
      grep -qF -- "$piece" "$output" || problems+=("missing: $piece")
    fi
  done < "$fixture/install-expect.txt"

  if (( ${#problems[@]} )); then
    echo "FAIL $name"; printf '    %s\n' "${problems[@]}"
    sed 's/^/    | /' "$output" | tail -n 15
    failed=$(( failed + 1 ))
  else
    echo "ok   $name"; passed=$(( passed + 1 ))
  fi
done

# Safety: a preset drive that is not a whole, writable candidate disk must be refused, even in a
# dry run, so a typo in DEMIARCH_DISKS can never reach a partition or the wrong device.
# USB and removable drives are hidden for now: refused when preset, and left out of the list.
# Each case is "fixture|DEMIARCH_DISKS|text the refusal must contain" (an extended regex).
refusals=(
  'amd-desktop|/dev/nvme0n1p1|is not a drive that can be installed onto'
  'amd-desktop|/dev/sdz|is not a drive that can be installed onto'
  'amd-desktop|/dev/nvme0n1 /dev/nvme0n1|a drive is listed twice'
  'amd-laptop|/dev/sdb|is a USB or removable drive'
  'amd-laptop|/dev/sdz|from this list: /dev/nvme0n1$'
  'nvidia-hybrid-laptop|/dev/mmcblk0|is a USB or removable drive'
)
for refusal in "${refusals[@]}"; do
  IFS='|' read -r fixture_name wrong_disks reason <<< "$refusal"
  status=0
  env DEMIARCH_SYSROOT="$fixtures_directory/$fixture_name/root" DEMIARCH_VIRT=none \
    DEMIARCH_DISKS="$wrong_disks" DEMIARCH_HOSTNAME=test-machine DEMIARCH_USER=tester \
    DEMIARCH_TIMEZONE=UTC DEMIARCH_LOCALE=en_US.UTF-8 DEMIARCH_KEYMAP=us \
    bash "$installer" --dry-run < /dev/null > "$work_directory/wrong.out" 2>&1 || status=$?
  sed -i 's/\x1b\[[0-9;]*m//g' "$work_directory/wrong.out"
  if (( status != 0 )) && grep -qE -- "$reason" "$work_directory/wrong.out" \
    && grep -q "Nothing on your drives was changed" "$work_directory/wrong.out"
  then
    echo "ok   $fixture_name refuses DEMIARCH_DISKS=\"$wrong_disks\""; passed=$(( passed + 1 ))
  else
    echo "FAIL $fixture_name: DEMIARCH_DISKS=\"$wrong_disks\" was not refused with: $reason"
    sed 's/^/    | /' "$work_directory/wrong.out" | tail -n 5
    failed=$(( failed + 1 ))
  fi
done

# Multilib: switched on from Arch's stock pacman.conf, only [multilib] itself, and running it
# twice changes nothing.
pacman_conf=$work_directory/pacman.conf
cp "$fixtures_directory/pacman-default.conf" "$pacman_conf"
if ( DEMIARCH_ROOT=$tests_directory/.. HOME=$work_directory
     # shellcheck source=core/lib/packages.sh
     source "$tests_directory/../lib/packages.sh"
     pacman_conf_enable_multilib "$pacman_conf"; pacman_conf_enable_multilib "$pacman_conf" ) \
  && [[ $(grep -c '^\[multilib\]$' "$pacman_conf") == 1 ]] \
  && grep -A1 '^\[multilib\]$' "$pacman_conf" | grep -qx 'Include = /etc/pacman.d/mirrorlist' \
  && grep -qx '#\[multilib-testing\]' "$pacman_conf"; then
  echo "ok   pacman_conf_enable_multilib switches on multilib only"; passed=$(( passed + 1 ))
else
  echo "FAIL pacman_conf_enable_multilib"; failed=$(( failed + 1 ))
fi

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
