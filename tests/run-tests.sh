#!/bin/bash
# Tests for dell-fan-service against a fake /sys/class/hwmon tree.
# Run from the repository root: bash tests/run-tests.sh
# shellcheck disable=SC2015  # "cond && ok || fail" is intended: ok never fails

set -u
cd "$(dirname "$0")/.." || exit 1
BIN="$PWD/src/dell-fan-service"

FAILS=0
PASSES=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

ok()   { PASSES=$((PASSES + 1)); echo "ok   - $1"; }
fail() { FAILS=$((FAILS + 1));   echo "FAIL - $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/       /'; }

# fresh fake hardware: hwmon0 = coretemp, hwmon1 = dell_smm
setup() {
    rm -rf "$TMP/hw" "$TMP/run"
    mkdir -p "$TMP/hw/hwmon0" "$TMP/hw/hwmon1" "$TMP/run"
    echo coretemp > "$TMP/hw/hwmon0/name"
    echo 40000    > "$TMP/hw/hwmon0/temp1_input"
    echo dell_smm > "$TMP/hw/hwmon1/name"
    echo 2        > "$TMP/hw/hwmon1/pwm1_enable"
    : > "$TMP/hw/hwmon1/pwm1"
    echo 1000     > "$TMP/hw/hwmon1/fan1_input"
    : > "$TMP/conf"
}

conf() { printf '%s\n' "$@" > "$TMP/conf"; }

run() {
    DFS_HWMON_ROOT="$TMP/hw" DFS_STATE_DIR="$TMP/run" DFS_CONFIG="$TMP/conf" \
        bash "$BIN" "$@" 2>&1
}

run_temps() {
    local temps="$1"; shift
    DFS_TEST_TEMPS="$temps" run run
}

zones_of() { grep -o 'zone [0-9] ([^)]*)' <<<"$1" | sed 's/.*, //; s/)//' | tr '\n' ' ' | sed 's/ $//'; }

# --- zone transitions with hysteresis ----------------------------------------
setup
out="$(run_temps "40 75 85 76 70 65 60")"
got="$(zones_of "$out")"
exp="low bios high bios low"
[ "$got" = "$exp" ] && ok "zone sequence with hysteresis" \
                    || fail "zone sequence with hysteresis" "expected: $exp"$'\n'"got:      $got"$'\n'"$out"

[ "$(cat "$TMP/hw/hwmon1/pwm1_enable")" = 2 ] && ok "BIOS control restored on exit" \
                                              || fail "BIOS control restored on exit"
[ ! -e "$TMP/run/state" ] && ok "state file removed on exit" || fail "state file removed on exit"

# --- low state writes manual mode + pwm 128 ----------------------------------
setup
run_temps "40" >/dev/null
[ "$(cat "$TMP/hw/hwmon1/pwm1")" = 128 ] && ok "low zone writes pwm1=128" \
    || fail "low zone writes pwm1=128" "pwm1=$(cat "$TMP/hw/hwmon1/pwm1")"

setup
run_temps "85" >/dev/null
[ "$(cat "$TMP/hw/hwmon1/pwm1")" = 255 ] && ok "high zone writes pwm1=255" \
    || fail "high zone writes pwm1=255" "pwm1=$(cat "$TMP/hw/hwmon1/pwm1")"

# --- BIOS overriding the low state is corrected ------------------------------
setup
echo 2100 > "$TMP/hw/hwmon1/fan1_input"
out="$(run_temps "40 40")"
grep -q 're-applying low' <<<"$out" && ok "low state re-applied when BIOS overrides it" \
                                   || fail "low state re-applied when BIOS overrides it" "$out"

setup
echo 2100 > "$TMP/hw/hwmon1/fan1_input"
conf 'LOW_MAX_RPM=0'
out="$(run_temps "40 40")"
! grep -q 're-applying low' <<<"$out" && ok "LOW_MAX_RPM=0 disables the check" \
                                     || fail "LOW_MAX_RPM=0 disables the check" "$out"

# --- custom zones from config ------------------------------------------------
setup
conf '# comment' 'ZONES = "0:low 65:high"   # inline comment' 'HYST=5'
out="$(run_temps "50 66 62 60")"
got="$(zones_of "$out")"
[ "$got" = "low high low" ] && ok "custom zones and hysteresis from config" \
                            || fail "custom zones and hysteresis from config" "got: $got"$'\n'"$out"

# --- config validation -------------------------------------------------------
for bad in 'ZONES="0:low 70:off"' 'ZONES="0:low 70:0"' 'ZONES="0:low 80:bios 70:high"' \
           'ZONES="0:low 70:fast"' 'ZONES="0:300"' 'ZONES="0:1"' 'ZONES="0:63"' 'ZONES=""' 'INTERVAL=0' 'HYST=-1'; do
    setup
    conf "$bad"
    out="$(run check)"; rc=$?
    [ "$rc" = 3 ] && ok "rejects $bad" || fail "rejects $bad" "rc=$rc"$'\n'"$out"
done

setup
conf 'ZONES="0:low 60:200 75:bios"'
out="$(run check)"; rc=$?
[ "$rc" = 0 ] && ok "accepts numeric pwm zone" || fail "accepts numeric pwm zone" "$out"

setup
conf 'FOO=1'
out="$(run check)"
grep -q 'unknown key FOO' <<<"$out" && ok "warns about unknown keys" || fail "warns about unknown keys" "$out"

# --- unsupported hardware ----------------------------------------------------
setup
rm "$TMP/hw/hwmon1/pwm1_enable"
out="$(run_temps "40")"; rc=$?
[ "$rc" = 3 ] && grep -q 'pwm1_enable is missing' <<<"$out" \
    && ok "exits 3 without pwm1_enable" || fail "exits 3 without pwm1_enable" "rc=$rc"$'\n'"$out"

setup
rm -rf "$TMP/hw/hwmon1"
out="$(run_temps "40")"; rc=$?
[ "$rc" = 3 ] && ok "exits 3 without dell_smm" || fail "exits 3 without dell_smm" "rc=$rc"

# --- restore -----------------------------------------------------------------
setup
echo 1 > "$TMP/hw/hwmon1/pwm1_enable"
run restore >/dev/null; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$TMP/hw/hwmon1/pwm1_enable")" = 2 ] \
    && ok "restore sets pwm1_enable=2" || fail "restore sets pwm1_enable=2"

setup
rm -rf "$TMP/hw/hwmon1"
run restore >/dev/null; rc=$?
[ "$rc" = 0 ] && ok "restore is a no-op without dell_smm" || fail "restore is a no-op without dell_smm"

# --- status / check / version ------------------------------------------------
setup
out="$(run status)"
grep -q 'cpu temp:    40C' <<<"$out" && grep -q 'fan:         1000 rpm' <<<"$out" \
    && ok "status shows temperature and rpm" || fail "status shows temperature and rpm" "$out"

setup
out="$(run check)"; rc=$?
[ "$rc" = 0 ] && grep -q 'config:      OK' <<<"$out" && ok "check passes on default config" \
              || fail "check passes on default config" "$out"

out="$(run version)"
grep -q '^dell-fan-service [0-9]' <<<"$out" && ok "version" || fail "version" "$out"

run bogus >/dev/null; rc=$?
[ "$rc" = 2 ] && ok "unknown command exits 2" || fail "unknown command exits 2"

# --- real loop: SIGTERM restores BIOS, SIGHUP reloads ------------------------
setup
conf 'INTERVAL=1'
DFS_HWMON_ROOT="$TMP/hw" DFS_STATE_DIR="$TMP/run" DFS_CONFIG="$TMP/conf" \
    bash "$BIN" run > "$TMP/loop.log" 2>&1 &
pid=$!
sleep 1.5
[ "$(cat "$TMP/hw/hwmon1/pwm1_enable")" = 1 ] && ok "daemon takes manual control" \
                                              || fail "daemon takes manual control" "$(cat "$TMP/loop.log")"
grep -q '^mode=low$' "$TMP/run/state" 2>/dev/null && ok "state file written while running" \
                                                  || fail "state file written while running"
conf 'INTERVAL=1' 'ZONES="0:high"'
kill -HUP "$pid"
sleep 2.5
[ "$(cat "$TMP/hw/hwmon1/pwm1")" = 255 ] && grep -q 'config reloaded' "$TMP/loop.log" \
    && ok "SIGHUP reloads config" || fail "SIGHUP reloads config" "$(cat "$TMP/loop.log")"
kill -TERM "$pid"
wait "$pid"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$TMP/hw/hwmon1/pwm1_enable")" = 2 ] \
    && ok "SIGTERM restores BIOS and exits 0" || fail "SIGTERM restores BIOS and exits 0" "rc=$rc"

# temperature read failure hands control to BIOS
setup
conf 'INTERVAL=1'
DFS_HWMON_ROOT="$TMP/hw" DFS_STATE_DIR="$TMP/run" DFS_CONFIG="$TMP/conf" \
    bash "$BIN" run > "$TMP/loop.log" 2>&1 &
pid=$!
sleep 1.5
echo garbage > "$TMP/hw/hwmon0/temp1_input"
sleep 1.5
[ "$(cat "$TMP/hw/hwmon1/pwm1_enable")" = 2 ] && grep -q 'cannot read temperature' "$TMP/loop.log" \
    && ok "bad temperature reading gives control to BIOS" \
    || fail "bad temperature reading gives control to BIOS" "$(cat "$TMP/loop.log")"
echo 40000 > "$TMP/hw/hwmon0/temp1_input"
sleep 1.5
[ "$(cat "$TMP/hw/hwmon1/pwm1_enable")" = 1 ] && ok "resumes after sensor recovers" \
                                              || fail "resumes after sensor recovers" "$(cat "$TMP/loop.log")"
kill -TERM "$pid"; wait "$pid"

echo
echo "passed: $PASSES, failed: $FAILS"
[ "$FAILS" = 0 ]
