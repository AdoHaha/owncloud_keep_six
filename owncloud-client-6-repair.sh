#!/usr/bin/env bash
set -euo pipefail

package_name="owncloud-client"
repo_minor="6.0"
pin_version_pattern="6.*"
restore_config=0
dry_run=0

usage() {
  cat <<'EOF'
Usage: sudo ./owncloud-client-6-repair.sh [options]

Pins ownCloud Desktop Client so Linux package updates do not move it to 7.x.
On Ubuntu apt systems, switches an existing ownCloud repository from
stable/latest to stable/6.0 or adds the stable/6.0 repository when missing.

Options:
  --restore-config   Restore the newest ~/.config/ownCloud/owncloud.cfg backup
                     whose clientVersion starts with 6.
  --dry-run          Show what would be changed without writing files.
  -h, --help         Show this help.

Supported package managers:
  apt, pacman, dnf with versionlock, zypper

Notes:
  apt and dnf rules target 6.*. pacman and zypper locks are package-level
  because those package managers do not provide the same simple version pin.
EOF
}

for arg in "$@"; do
  case "$arg" in
    --restore-config) restore_config=1 ;;
    --dry-run) dry_run=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

run() {
  if (( dry_run )); then
    printf '[dry-run] %q' "$1"
    shift
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

write_file() {
  local path="$1"
  local content="$2"

  if (( dry_run )); then
    printf '[dry-run] write %s:\n%s\n' "$path" "$content"
    return
  fi

  install -d -m 0755 "$(dirname "$path")"
  printf '%s\n' "$content" > "$path"
}

require_root_for_system_changes() {
  if (( dry_run )); then
    return
  fi

  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    exec sudo -- "$0" "$@"
  fi
}

configure_apt() {
  local source_file="/etc/apt/sources.list.d/owncloud-client.list"
  local pin_file="/etc/apt/preferences.d/owncloud-client-pin"
  local key_file="/etc/apt/keyrings/owncloud-client.asc"
  local source_url
  local pin_content

  # shellcheck disable=SC1091
  [[ -r /etc/os-release ]] && . /etc/os-release

  pin_content=$(cat <<EOF
Package: ${package_name}
Pin: version ${pin_version_pattern}
Pin-Priority: 1001
EOF
)

  echo "Configuring apt pin for ${package_name} ${pin_version_pattern}"
  write_file "$pin_file" "$pin_content"

  if [[ -f "$source_file" ]]; then
    echo "Switching ownCloud apt repository to stable/${repo_minor}"
    if (( dry_run )); then
      sed 's#stable/latest/#stable/6.0/#g' "$source_file"
    else
      cp -a "$source_file" "/root/$(basename "$source_file").before-6-pin"
      sed -i 's#stable/latest/#stable/6.0/#g' "$source_file"
    fi
  elif [[ "${ID:-}" == "ubuntu" && -n "${VERSION_ID:-}" ]]; then
    if ! command -v curl >/dev/null 2>&1; then
      echo "curl is required to add the ownCloud apt repository key." >&2
      echo "Install curl or add ${source_file} manually, then rerun this script." >&2
      return 1
    fi

    source_url="https://download.owncloud.com/desktop/ownCloud/stable/${repo_minor}/linux/Ubuntu_${VERSION_ID}/"
    echo "Adding ownCloud apt repository: ${source_url}"
    if (( dry_run )); then
      echo "[dry-run] would install key to ${key_file}"
      echo "[dry-run] would write ${source_file}"
    else
      install -d -m 0755 /etc/apt/keyrings
      curl -fsSL "${source_url}Release.key" > "$key_file"
      chmod 0644 "$key_file"
      printf 'deb [signed-by=%s] %s /\n' "$key_file" "$source_url" > "$source_file"
    fi
  else
    echo "No ${source_file}; leaving repository configuration unchanged for this non-Ubuntu or unrecognized apt system."
  fi

  run apt-mark hold "$package_name"
  echo "Run: sudo apt update && apt-cache policy ${package_name}"
}

configure_pacman() {
  local conf="/etc/pacman.conf"

  echo "Configuring pacman IgnorePkg for ${package_name}"
  if grep -Eq '^[[:space:]]*IgnorePkg[[:space:]]*=.*(^|[[:space:]])owncloud-client($|[[:space:]])' "$conf"; then
    echo "pacman already ignores ${package_name}"
    return
  fi

  if (( dry_run )); then
    echo "[dry-run] would add 'IgnorePkg = ${package_name}' under [options] in ${conf}"
    return
  fi

  cp -a "$conf" "${conf}.before-owncloud-pin"
  awk -v pkg="$package_name" '
    BEGIN { inserted = 0 }
    /^\[options\][[:space:]]*$/ {
      print
      if (!inserted) {
        print "IgnorePkg = " pkg
        inserted = 1
      }
      next
    }
    { print }
    END {
      if (!inserted) {
        print ""
        print "[options]"
        print "IgnorePkg = " pkg
      }
    }
  ' "$conf" > "${conf}.tmp-owncloud-pin"
  mv "${conf}.tmp-owncloud-pin" "$conf"
}

configure_dnf() {
  echo "Configuring dnf versionlock for ${package_name}"
  if ! dnf versionlock list >/dev/null 2>&1; then
    echo "dnf versionlock is unavailable. Install the versionlock plugin, then run:" >&2
    echo "  sudo dnf versionlock add '${package_name}-6.*'" >&2
    return
  fi

  run dnf -y versionlock add "${package_name}-6.*"
}

configure_zypper() {
  echo "Configuring zypper package lock for ${package_name}"
  run zypper --non-interactive addlock "$package_name"
}

restore_owncloud_config() {
  local owner_home owner_name config_dir backup live stamp

  owner_name="${SUDO_USER:-$(id -un)}"
  owner_home="$(getent passwd "$owner_name" | cut -d: -f6)"
  config_dir="${owner_home}/.config/ownCloud"
  live="${config_dir}/owncloud.cfg"

  if [[ ! -d "$config_dir" ]]; then
    echo "No ownCloud config directory found at ${config_dir}" >&2
    return 1
  fi

  backup="$(
    grep -l '^clientVersion=6\.' "${config_dir}"/owncloud.cfg.backup_* 2>/dev/null \
      | xargs -r ls -t \
      | head -n 1
  )"

  if [[ -z "$backup" ]]; then
    echo "No 6.x owncloud.cfg.backup_* file found in ${config_dir}" >&2
    return 1
  fi

  stamp="$(date +%Y%m%d_%H%M%S)"
  echo "Restoring config backup: ${backup}"
  if (( dry_run )); then
    echo "[dry-run] would copy ${live} to ${live}.before-restore-${stamp}"
    echo "[dry-run] would copy ${backup} to ${live}"
    return
  fi

  [[ -f "$live" ]] && cp -a "$live" "${live}.before-restore-${stamp}"
  cp -a "$backup" "$live"
  chown "$owner_name:$owner_name" "$live"
}

main() {
  require_root_for_system_changes "$@"

  if command -v apt-mark >/dev/null 2>&1; then
    configure_apt
  elif command -v pacman >/dev/null 2>&1; then
    configure_pacman
  elif command -v dnf >/dev/null 2>&1; then
    configure_dnf
  elif command -v zypper >/dev/null 2>&1; then
    configure_zypper
  else
    echo "No supported package manager found." >&2
    exit 1
  fi

  if (( restore_config )); then
    restore_owncloud_config
  fi
}

main "$@"
