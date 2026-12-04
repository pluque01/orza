#!/usr/bin/env bash
set -euo pipefail

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=scripts/testlib.sh
# shellcheck disable=SC1091
. "$script_dir/testlib.sh"
testlib_init

export HOME="$TEST_TMPDIR/home with spaces"
export FIXTURES="$TEST_TMPDIR/releases"
export REQUESTS="$TEST_TMPDIR/requests"
export RELEASES=https://github.com/pluque01/orza/releases
export MOCK_SYSTEM=Linux MOCK_ARCH=x86_64 MOCK_LATEST=v1.9.0
export MOCK_FAILED_ASSET='' MOCK_FAILED_RENAME=''
ORIGINAL_MV=$(command -v mv)
ORIGINAL_READLINK=$(command -v readlink)
export ORIGINAL_MV ORIGINAL_READLINK
binary="$HOME/.local/opt/orza/bin/orza"
payload="$HOME/.local/opt/orza/libexec/orza"

stub_command uname <<'EOF'
case $1 in
  -s) printf '%s\n' "$MOCK_SYSTEM" ;;
  -m) printf '%s\n' "$MOCK_ARCH" ;;
  *) exit 2 ;;
esac
EOF

stub_command curl <<'EOF'
url=${!#}
printf '%s\n' "$url" >>"$REQUESTS"
if [ "$url" = "$RELEASES/latest" ]; then
  printf '%s/tag/%s' "$RELEASES" "$MOCK_LATEST"
  exit
fi

[[ $url == "$RELEASES/download/"* ]] || exit 2
asset=${url#"$RELEASES/download/"}
[ "${asset##*/}" != "$MOCK_FAILED_ASSET" ] || exit 22
while [ "$#" -gt 1 ]; do
  if [ "$1" = --output ]; then
    cp "$FIXTURES/$asset" "$2"
    exit
  fi
  shift
done
exit 2
EOF

stub_command mv <<'EOF'
[ "${!#}" != "$MOCK_FAILED_RENAME" ] || exit 1
exec "$ORIGINAL_MV" "$@"
EOF

# Apple's readlink adds a newline only when the target has no final newline.
stub_command readlink <<'EOF'
if [ "$1" = -n ]; then
  exec "$ORIGINAL_READLINK" "$@"
fi
target=$("$ORIGINAL_READLINK" -n "$1" && printf /)
target=${target%/}
case $target in
  *$'\n') printf '%s' "$target" ;;
  *) printf '%s\n' "$target" ;;
esac
EOF

publish() {
  local tag=$1 target=$2 archive fixture="$FIXTURES/$1"
  mkdir -p "$fixture"
  printf '#!%s\nprintf "orza %s\\n"\n' "$BASH" "${tag#v}" >"$TEST_TMPDIR/executable"
  archive=$(bash "$script_dir/package-release.sh" --tag "$tag" --target "$target" \
    --binary "$TEST_TMPDIR/executable" --output "$fixture")
  (cd "$fixture" && sha256sum -- "$archive") >>"$fixture/orza_${tag}_checksums.txt"
}

run_installer() {
  : >"$REQUESTS"
  output=$(bash -s -- "$@" <"$script_dir/install.sh" 2>&1) || fail "installer failed: $output"
}

expect_failure() {
  local message=$1
  shift
  : >"$REQUESTS"
  if output=$(bash -s -- "$@" <"$script_dir/install.sh" 2>&1); then
    fail "installer unexpectedly succeeded: $output"
  fi
  assert_contains "$output" "$message"
}

assert_preserved() {
  cmp -s "$snapshot" "$payload" || fail 'installed executable bytes changed'
  [[ $snapshot -ef $payload ]] || fail 'installed executable was replaced'
  assert_eq "$link_snapshot" "$(ls -di -- "$binary")"
  assert_eq "orza $1" "$("$binary" --version)"
}

publish v1.9.0 linux-amd64
publish v1.10.0 linux-amd64
publish v1.11.0 linux-amd64

mkdir -p "$HOME/.local/bin"
printf 'manual executable\n' >"$HOME/.local/bin/orza"
chmod +x "$HOME/.local/bin/orza"
export PATH="$HOME/.local/bin:$PATH"

run_installer
assert_eq 'orza 1.9.0' "$("$binary" --version)"
assert_contains "$output" "$binary"
assert_contains "$output" 'export PATH='
assert_eq 'manual executable' "$(cat "$HOME/.local/bin/orza")"
assert_contains "$(cat "$REQUESTS")" "$RELEASES/download/v1.9.0/orza_v1.9.0_linux_amd64.tar.gz"

MOCK_LATEST=v1.10.0
run_installer
assert_eq 'orza 1.10.0' "$("$binary" --version)"
snapshot="$TEST_TMPDIR/original"
ln "$payload" "$snapshot"
link_snapshot=$(ls -di -- "$binary")
assert_eq '../libexec/orza' "$(readlink "$binary")"

run_installer
assert_contains "$output" 'already up to date'
assert_eq "$RELEASES/latest" "$(cat "$REQUESTS")"
assert_preserved 1.10.0

MOCK_LATEST=v1.9.0
run_installer
assert_contains "$output" 'already up to date'
assert_eq "$RELEASES/latest" "$(cat "$REQUESTS")"
assert_preserved 1.10.0

run_installer --version v1.10.0
assert_contains "$output" 'already installed'
assert_eq '' "$(cat "$REQUESTS")"
assert_preserved 1.10.0

expect_failure 'requires --allow-downgrade' --version v1.9.0
assert_eq '' "$(cat "$REQUESTS")"
assert_preserved 1.10.0

expect_failure 'verify that release v1.12.0 is available' --version v1.12.0
assert_preserved 1.10.0

MOCK_FAILED_RENAME=$payload
expect_failure 'could not install' --version v1.11.0
assert_preserved 1.10.0
MOCK_FAILED_RENAME=
run_installer --version v1.10.0
assert_contains "$output" 'already installed'
assert_eq '' "$(cat "$REQUESTS")"
assert_preserved 1.10.0

MOCK_FAILED_ASSET=orza_v1.11.0_linux_amd64.tar.gz
expect_failure 'could not download orza_v1.11.0_linux_amd64.tar.gz' --version v1.11.0
assert_preserved 1.10.0
MOCK_FAILED_ASSET=

archive="$FIXTURES/v1.11.0/orza_v1.11.0_linux_amd64.tar.gz"
manifest="$FIXTURES/v1.11.0/orza_v1.11.0_checksums.txt"
cp "$manifest" "$TEST_TMPDIR/manifest"
sed 's/\.tar\.gz$/.tar.gz.extra/' "$TEST_TMPDIR/manifest" >"$manifest"
expect_failure 'missing, malformed, or duplicate checksum' --version v1.11.0
assert_preserved 1.10.0

cat "$TEST_TMPDIR/manifest" "$TEST_TMPDIR/manifest" >"$manifest"
expect_failure 'missing, malformed, or duplicate checksum' --version v1.11.0
assert_preserved 1.10.0

cp "$TEST_TMPDIR/manifest" "$manifest"
printf 'corrupt download\n' >"$archive"
expect_failure 'SHA-256 checksum mismatch' --version v1.11.0
assert_preserved 1.10.0

run_installer --version v1.9.0 --allow-downgrade
assert_eq 'orza 1.9.0' "$("$binary" --version)"

manual_source="$TEST_TMPDIR/manual-binary"
cp -p "$payload" "$manual_source"
rm -- "$payload" "$binary"
cp -p "$manual_source" "$binary"
manual_snapshot="$TEST_TMPDIR/manual-snapshot"
ln "$binary" "$manual_snapshot"
MOCK_LATEST=v1.10.0
expect_failure 'it is not an installer-managed executable link'
assert_eq '' "$(cat "$REQUESTS")"
[ ! -L "$binary" ] && [[ $manual_snapshot -ef $binary ]] || fail 'manual executable was replaced'
cmp -s "$manual_source" "$binary" || fail 'manual executable bytes changed'
assert_eq 'orza 1.9.0' "$("$binary" --version)"

rm -- "$binary"
ln -s -- "$manual_source" "$binary"
expect_failure 'it is not an installer-managed executable link'
assert_eq '' "$(cat "$REQUESTS")"
assert_eq "$manual_source" "$(readlink "$binary")"

rm -- "$binary"
newline_target=$'../libexec/orza\n'
ln -s -- "$newline_target" "$binary"
expect_failure 'it is not an installer-managed executable link'
assert_eq '' "$(cat "$REQUESTS")"
assert_eq "$newline_target/" "$(readlink -n "$binary" && printf /)"

rm -- "$binary"
cp -p "$manual_source" "$payload"
expect_failure 'it is not an installer-managed executable'
assert_eq '' "$(cat "$REQUESTS")"
cmp -s "$manual_source" "$payload" || fail 'unexpected payload bytes changed'
rm -- "$payload"

MOCK_FAILED_RENAME=$payload
expect_failure 'could not install' --version v1.10.0
[ ! -e "$binary" ] && [ ! -L "$binary" ] || fail 'failed first installation left a link'
MOCK_FAILED_RENAME=
ln -s -- ../libexec/orza "$binary"
run_installer --version v1.10.0
assert_eq 'orza 1.10.0' "$("$binary" --version)"

MOCK_SYSTEM=FreeBSD
expect_failure 'unsupported platform: FreeBSD x86_64' --version v1.9.0
assert_eq '' "$(cat "$REQUESTS")"
MOCK_SYSTEM=Linux MOCK_ARCH=i686
expect_failure 'unsupported platform: Linux i686' --version v1.9.0
assert_eq '' "$(cat "$REQUESTS")"

for target in linux-arm64 darwin-amd64 darwin-arm64; do
  HOME="$TEST_TMPDIR/$target"
  case $target in
    linux-arm64) MOCK_SYSTEM=Linux MOCK_ARCH=aarch64 ;;
    darwin-amd64) MOCK_SYSTEM=Darwin MOCK_ARCH=x86_64 ;;
    darwin-arm64) MOCK_SYSTEM=Darwin MOCK_ARCH=arm64 ;;
  esac
  publish v1.13.0 "$target"
  run_installer --version v1.13.0
  assert_eq 'orza 1.13.0' "$("$HOME/.local/opt/orza/bin/orza" --version)"
  assert_contains "$(cat "$REQUESTS")" \
    "$RELEASES/download/v1.13.0/orza_v1.13.0_${target/-/_}.tar.gz"
done

HOME="$TEST_TMPDIR/truncated"
: >"$REQUESTS"
sed '$d' "$script_dir/install.sh" >"$TEST_TMPDIR/truncated-install.sh"
if bash -s -- --version v1.13.0 <"$TEST_TMPDIR/truncated-install.sh" >"$TEST_TMPDIR/output" 2>&1; then
  fail 'a truncated invocation unexpectedly succeeded'
fi
assert_eq '' "$(cat "$REQUESTS")"
[ ! -e "$HOME" ] || fail 'a truncated invocation changed the filesystem'

printf 'PASS: installer platform selection, version changes, checksum verification, and failure preservation\n'
