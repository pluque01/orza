#!/usr/bin/env bash

fail() {
  printf 'orza installer: %s\n' "$*" >&2
  exit 1
}

stable_tag() {
  local pattern='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
  [[ $1 =~ $pattern ]]
}

# Compare decimal components by length first to avoid integer overflow.
version_is_older() {
  local left right i
  local IFS=.
  read -r -a left <<< "${1#v}"
  read -r -a right <<< "${2#v}"
  for i in 0 1 2; do
    if (( ${#left[i]} != ${#right[i]} )); then
      (( ${#left[i]} < ${#right[i]} ))
      return
    fi
    if [[ ${left[i]} != "${right[i]}" ]]; then
      [[ ${left[i]} < ${right[i]} ]]
      return
    fi
  done
  return 1
}

binary_tag() {
  local output tag
  output=$("$1" --version </dev/null) || return 1
  [[ $output == 'orza '* ]] || return 1
  tag=${output#orza }
  tag=v${tag#v}
  stable_tag "$tag" || return 1
  printf '%s\n' "$tag"
}

https() {
  curl --disable --proto '=https' --proto-redir '=https' --fail --silent --show-error "$@"
}

sha256() {
  local digest
  digest=$("${checksum[@]}" <"$1") || return 1
  printf '%s\n' "${digest%% *}"
}

fingerprint() {
  local entry inode digest
  entry=$(ls -di -- "$1") || return 1
  read -r inode _ <<< "$entry"
  digest=$(sha256 "$1") || return 1
  printf '%s %s\n' "$inode" "$digest"
}

show_path() {
  printf 'Orza executable: %s\n' "$1"
  if [[ $(command -v orza) != "$1" ]]; then
    printf 'To use this installation, add its directory to PATH in your shell startup file:\n'
    # shellcheck disable=SC2016
    printf '  export PATH=%q:"$PATH"\n' "${1%/*}"
  fi
}

main() (
  set -euo pipefail
  export LC_ALL=C

  tag=
  allow_downgrade=false
  while [ "$#" -gt 0 ]; do
    case $1 in
      --version)
        if [ "$#" -lt 2 ] || [ -n "$tag" ] || ! stable_tag "$2"; then
          fail 'use --version vMAJOR.MINOR.PATCH'
        fi
        tag=$2
        shift 2
        ;;
      --allow-downgrade) allow_downgrade=true; shift ;;
      -h|--help)
        printf 'Usage: install.sh [--version vMAJOR.MINOR.PATCH [--allow-downgrade]]\n'
        return
        ;;
      *) fail "unknown option '$1'; use --help for usage" ;;
    esac
  done
  if $allow_downgrade && [ -z "$tag" ]; then
    fail '--allow-downgrade requires an explicit --version'
  fi

  system=$(uname -s) || fail 'could not detect operating system'
  architecture=$(uname -m) || fail 'could not detect architecture'
  case $system in
    Linux) os=linux ;;
    Darwin) os=darwin ;;
    *) fail "unsupported platform: $system $architecture (expected Linux or macOS)" ;;
  esac
  case $architecture in
    x86_64|amd64) arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) fail "unsupported platform: $system $architecture (expected amd64 or arm64)" ;;
  esac

  case ${HOME:-} in
    /*) install_dir=${HOME%/}/.local/opt/orza/bin ;;
    *) fail 'HOME must be an absolute path to your home directory' ;;
  esac
  binary=$install_dir/orza
  receipt=$install_dir/.install-receipt

  mkdir -p -- "$install_dir" && [ -w "$install_dir" ] || fail "cannot write to $install_dir"
  lock=$install_dir/.install.lock
  mkdir -- "$lock" || fail "cannot lock $install_dir; see the installation guide if an earlier run was interrupted"
  stage=
  trap '[ -z "$stage" ] || rm -rf -- "$stage"; rmdir -- "$lock"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM

  if command -v sha256sum >/dev/null; then
    checksum=(sha256sum)
  elif command -v shasum >/dev/null; then
    checksum=(shasum -a 256)
  else
    fail 'sha256sum or shasum is required to verify Orza'
  fi

  if [ -L "$receipt" ] || { [ -e "$receipt" ] && [ ! -f "$receipt" ]; }; then
    fail "cannot use installer receipt at $receipt; expected a regular file"
  fi

  installed=
  previous=
  if [ -e "$binary" ] || [ -L "$binary" ]; then
    if [ -L "$binary" ] || [ ! -f "$binary" ] || [ ! -x "$binary" ] || [ ! -f "$receipt" ]; then
      fail "cannot replace $binary; it is not an installer-managed executable"
    fi
    previous=$(fingerprint "$binary") || fail "could not identify the executable at $binary"
    grep -Fxq -- "$previous" "$receipt" || fail "cannot replace $binary; it is not an installer-managed executable"
    installed=$(binary_tag "$binary") || fail "could not read the installed Orza version at $binary"
  fi

  releases=https://github.com/pluque01/orza/releases
  if [ -z "$tag" ]; then
    command -v curl >/dev/null || fail 'curl is required to resolve the latest stable Orza release'
    latest=$(https --output /dev/null --write-out '%{redirect_url}' "$releases/latest") ||
      fail 'could not resolve the latest stable Orza release'
    tag=${latest#"$releases/tag/"}
    if [ "$tag" = "$latest" ] || ! stable_tag "$tag"; then
      fail 'could not resolve the latest stable Orza release'
    fi
    if [ -n "$installed" ] && ! version_is_older "$installed" "$tag"; then
      printf 'Orza %s is already up to date (latest stable release is %s).\n' "$installed" "$tag"
      show_path "$binary"
      return
    fi
  elif [ "$installed" = "$tag" ]; then
    printf 'Orza %s is already installed.\n' "$tag"
    show_path "$binary"
    return
  elif [ -n "$installed" ] && version_is_older "$tag" "$installed" && ! $allow_downgrade; then
    fail "downgrade from $installed to $tag requires --allow-downgrade"
  fi

  command -v curl >/dev/null || fail 'curl is required to download Orza releases'

  stage=$(mktemp -d "$install_dir/.install.XXXXXX") || fail "cannot create a temporary directory in $install_dir"
  archive=orza_${tag}_${os}_${arch}.tar.gz
  manifest=orza_${tag}_checksums.txt
  release=$releases/download/$tag
  https --location --output "$stage/$manifest" "$release/$manifest" ||
    fail "could not download $manifest; verify that release $tag is available"
  expected=$(awk -v archive="$archive" '
    $2 == archive {
      matches++
      if (length($1) == 64 && $1 !~ /[^0-9a-f]/ && $0 == $1 "  " archive) digest = $1
    }
    END { if (matches != 1 || digest == "") exit 1; print digest }
  ' "$stage/$manifest") || fail "missing, malformed, or duplicate checksum for $archive in $manifest"

  https --location --output "$stage/$archive" "$release/$archive" || fail "could not download $archive"
  actual=$(sha256 "$stage/$archive") || fail "could not compute SHA-256 for $archive"
  [ "$actual" = "$expected" ] || fail "SHA-256 checksum mismatch for $archive"

  members=$(tar -tzf "$stage/$archive") && [ "$members" = orza ] || fail "unexpected contents in $archive"
  if ! tar -xOzf "$stage/$archive" orza >"$stage/orza" || [ ! -s "$stage/orza" ] || ! chmod 0755 "$stage/orza"; then
    fail "could not extract the executable from $archive"
  fi
  candidate=$(binary_tag "$stage/orza") && [ "$candidate" = "$tag" ] ||
    fail "the executable in $archive did not report version $tag"

  # Record both identities so an interruption before or after the binary rename
  # leaves the executable at the destination recognized on the next run.
  next=$(fingerprint "$stage/orza") || fail "could not identify the executable from $archive"
  if ! printf '%s\n' "$previous" "$next" >"$stage/receipt" || ! mv -f -- "$stage/receipt" "$receipt"; then
    fail "could not record the installer receipt at $receipt"
  fi
  mv -f -- "$stage/orza" "$binary" || fail "could not install $binary"
  printf 'Installed Orza %s.\n' "$tag"
  show_path "$binary"
)

# Wait for the complete invocation before doing any work when piped into Bash.
{
  main "$@"
}
