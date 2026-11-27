#!/usr/bin/env bash
# Unit tests for the parts of DoppId that run without a device: the value
# formats, both shapes of the settings file, the record file and the backup.
#
# The ABX fixture is written to the layout ssaid.sh reads, so a change to the
# parser and a change to the format have to be made together. A device run with
# ./probe.sh is still what proves the hooks.

set -uo pipefail
export LC_ALL=C

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/doppid.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

. "$ROOT/module/values.sh"
. "$ROOT/module/files.sh"
. "$ROOT/module/ssaid.sh"

die() {
  echo "die: $*" >&2
  exit 1
}

DOPP_DIR="$TMP/doppid"
SSAID_USERS_DIR="$TMP/users"
mkdir -p "$DOPP_DIR" "$SSAID_USERS_DIR/0" "$SSAID_USERS_DIR/1"

pass=0
fail=0

ok() {
  pass=$((pass + 1))
}

no() {
  fail=$((fail + 1))
  echo "not ok: $*" >&2
}

eq() { # eq <name> <actual> <expected>
  if [ "$2" = "$3" ]; then ok; else no "$1: expected '$3', got '$2'"; fi
}

yes() {
  if "$@"; then ok; else no "$*"; fi
}

not() {
  if "$@"; then no "$*"; else ok; fi
}

# ---------------------------------------------------------------------------------------------
# Values
# ---------------------------------------------------------------------------------------------

for _ in $(seq 1 32); do
  uuid=$(dopp_random_uuid)
  if ! dopp_is_uuid "$uuid"; then
    no "uuid: $uuid"
    continue
  fi
  if [ "${uuid:14:1}" != 4 ]; then
    no "uuid version: $uuid"
    continue
  fi
  case ${uuid:19:1} in
    8 | 9 | a | b) ok ;;
    *) no "uuid variant: $uuid" ;;
  esac
done

android_id=$(dopp_generate android_id)
if [ ${#android_id} -eq 16 ] && dopp_is_hex "$android_id"; then ok; else no "android_id: $android_id"; fi

widevine_id=$(dopp_generate widevine_id)
if [ ${#widevine_id} -eq 64 ] && dopp_is_hex "$widevine_id"; then ok; else no "widevine_id: $widevine_id"; fi

yes dopp_is_uuid 01234567-89ab-4cde-8f01-234567890123
not dopp_is_uuid 01234567-89AB-4cde-8f01-234567890123
not dopp_is_uuid 01234567-89ab-4cde-8f01-23456789012g
not dopp_is_uuid 0123456789ab4cde8f01234567890123
yes dopp_is_hex16 0123456789abcdef
not dopp_is_hex16 0123456789abcde
not dopp_is_hex16 0123456789ABCDEF
not dopp_is_hex16 ''

# ---------------------------------------------------------------------------------------------
# key=value files
# ---------------------------------------------------------------------------------------------

kv="$TMP/kv"
file_set "$kv" alpha 1
eq "file get" "$(file_get "$kv" alpha)" 1
file_set "$kv" beta 2
eq "file get beta" "$(file_get "$kv" beta)" 2
file_set "$kv" alpha 3
eq "file replaced" "$(file_get "$kv" alpha)" 3
eq "file lines" "$(wc -l < "$kv" | tr -d ' ')" 2
file_drop "$kv" alpha
eq "file dropped" "$(file_get "$kv" alpha)" ''
eq "file lines after drop" "$(wc -l < "$kv" | tr -d ' ')" 1
file_drop "$kv" absent
eq "file unchanged" "$(file_get "$kv" beta)" 2
if [ -z "$(ls "$kv".tmp.* 2>/dev/null)" ]; then ok; else no "a temporary file was left behind"; fi

# ---------------------------------------------------------------------------------------------
# ABX settings file
# ---------------------------------------------------------------------------------------------

abx_entry() { # abx_entry <app id> <16 hex> <package>
  _ae_length=$(printf '%02x' "${#3}")
  printf '\x2f\x00\x01\x00\x05%s' "$1"
  printf '\x2f\x00\x02\x00\x10%s' "$2"
  printf "\x2f\x00\x03\x00\x${_ae_length}%s" "$3"
  printf '\x2f\x00\x04\x00\x10%s' "$2"
}

abx="$SSAID_USERS_DIR/0/settings_ssaid.xml"
{
  printf 'ABX\x00'
  abx_entry 10001 0123456789abcdef com.test.one
  abx_entry 10002 fedcba9876543210 com.test.two
} > "$abx"

eq "abx format" "$(dopp_ssaid_format "$abx")" abx
yes dopp_entry_offsets "$abx" 10001
eq "abx value" "$(dopp_text "$abx" "$DOPP_VALUE_OFFSET" 16)" 0123456789abcdef
eq "abx disk value" "$(dopp_ssaid_disk_value 0 10001)" 0123456789abcdef
not dopp_entry_offsets "$abx" 99999

size_before=$(wc -c < "$abx" | tr -d ' ')
yes dopp_ssaid_swap 0 10001 aaaaaaaaaaaaaaaa
eq "abx swapped value" "$(dopp_text "$abx" "$DOPP_VALUE_OFFSET" 16)" aaaaaaaaaaaaaaaa
eq "abx swapped default" "$(dopp_text "$abx" "$DOPP_DEFAULT_OFFSET" 16)" aaaaaaaaaaaaaaaa
eq "abx size" "$(wc -c < "$abx" | tr -d ' ')" "$size_before"
eq "abx other entry" "$(dopp_ssaid_disk_value 0 10002)" fedcba9876543210
not dopp_ssaid_swap 0 99999 aaaaaaaaaaaaaaaa

eq "abx backup path" "$(ls "$DOPP_DIR/backup" 2>/dev/null)" 0-settings_ssaid.xml
if dopp_entry_offsets "$DOPP_DIR/backup/0-settings_ssaid.xml" 10001; then
  eq "abx backup value" "$(dopp_text "$DOPP_DIR/backup/0-settings_ssaid.xml" "$DOPP_VALUE_OFFSET" 16)" 0123456789abcdef
else
  no "abx backup cannot be read"
fi

# ---------------------------------------------------------------------------------------------
# Plain XML settings file
# ---------------------------------------------------------------------------------------------

xml="$SSAID_USERS_DIR/1/settings_ssaid.xml"
cat > "$xml" <<'EOF'
<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<settings version="-1">
  <setting id="0" name="10001" value="0123456789abcdef" package="com.test.one" defaultValue="0123456789abcdef" />
  <setting id="1" name="10002" value="fedcba9876543210" package="com.test.two" defaultValue="fedcba9876543210" />
</settings>
EOF

eq "xml format" "$(dopp_ssaid_format "$xml")" xml
yes dopp_entry_offsets "$xml" 10001
eq "xml value" "$(dopp_text "$xml" "$DOPP_VALUE_OFFSET" 16)" 0123456789abcdef
eq "xml disk value" "$(dopp_ssaid_disk_value 1 10001)" 0123456789abcdef
not dopp_entry_offsets "$xml" 99999

size_before=$(wc -c < "$xml" | tr -d ' ')
yes dopp_ssaid_swap 1 10001 bbbbbbbbbbbbbbbb
eq "xml swapped value" "$(dopp_text "$xml" "$DOPP_VALUE_OFFSET" 16)" bbbbbbbbbbbbbbbb
eq "xml swapped default" "$(dopp_text "$xml" "$DOPP_DEFAULT_OFFSET" 16)" bbbbbbbbbbbbbbbb
eq "xml size" "$(wc -c < "$xml" | tr -d ' ')" "$size_before"
eq "xml other entry" "$(dopp_ssaid_disk_value 1 10002)" fedcba9876543210

# ---------------------------------------------------------------------------------------------
# Records and restore
# ---------------------------------------------------------------------------------------------

dopp_record_put 0 10001 com.test.one 0123456789abcdef
eq "record" "$(dopp_record_get 0 10001)" 0123456789abcdef
dopp_record_put 0 10001 com.test.one fedcba9876543210
eq "record replaced" "$(dopp_record_get 0 10001)" fedcba9876543210
eq "record lines" "$(wc -l < "$DOPP_DIR/ssaid_orig" | tr -d ' ')" 1

dopp_record_put 0 10001 com.test.one 0123456789abcdef
dopp_record_put 1 10001 com.test.one 0123456789abcdef
dopp_ssaid_restore com.test.one >/dev/null
eq "restored abx value" "$(dopp_ssaid_disk_value 0 10001)" 0123456789abcdef
eq "restored xml value" "$(dopp_ssaid_disk_value 1 10001)" 0123456789abcdef
eq "restored record" "$(dopp_record_get 0 10001)" ''
eq "restored record file" "$(wc -c < "$DOPP_DIR/ssaid_orig" | tr -d ' ')" 0

# ---------------------------------------------------------------------------------------------

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
