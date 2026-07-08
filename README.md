# ownCloud Desktop 6 Repair Helper

This repository contains a small helper script for Linux machines that must keep
using ownCloud Desktop Client 6.x with an ownCloud Server Classic / oc10 server.

ownCloud Desktop Client 7.x no longer supports ownCloud Server Classic. If a
machine still syncs with an old ownCloud Server, keep the desktop client on 6.x.

## Files

- `owncloud-client-6-repair.sh` - pins or locks the ownCloud desktop package so
  package updates do not move it to 7.x.

## Before You Run It

Use this only if your desktop client still needs to connect to ownCloud Server
Classic / oc10. If your account is on ownCloud Infinite Scale, Desktop Client
7.x may be the correct version instead.

The script changes package-manager configuration. Review it first and run
`--dry-run` on machines you have not tested yet.

## Usage

Prevent a not-yet-broken machine from upgrading to 7.x:

```bash
sudo ./owncloud-client-6-repair.sh
```

Repair a machine where 7.x already rewrote the client config:

```bash
sudo ./owncloud-client-6-repair.sh --restore-config
```

Use `--restore-config` only when the machine has an
`~/.config/ownCloud/owncloud.cfg.backup_*` file whose `clientVersion` starts
with `6.`. The script copies that backup over `owncloud.cfg` and preserves the
current config as `owncloud.cfg.before-restore-<timestamp>`.

If you run the script through `sudo`, config restore targets the original user's
home directory via `SUDO_USER`. If you run it from a root shell directly,
`--restore-config` targets root's home directory unless `SUDO_USER` is set.

Preview changes without writing files:

```bash
./owncloud-client-6-repair.sh --dry-run
```

## Supported Systems

The script supports these package managers:

- `apt`: pins `owncloud-client` to `6.*`; on Ubuntu, switches or adds the
  ownCloud `stable/6.0` repository.
- `pacman`: adds `IgnorePkg = owncloud-client`.
- `dnf`: uses `dnf versionlock` when the versionlock plugin is available.
- `zypper`: adds a package lock for `owncloud-client`.

The script is intentionally conservative. On apt and dnf it tries to pin major
version 6. On pacman and zypper it locks the whole package because those tools do
not provide the same simple version-pin behavior in the base workflow.

## What It Changes

- Creates or updates package-manager lock/pin rules for `owncloud-client`.
- On Ubuntu apt systems, writes `/etc/apt/preferences.d/owncloud-client-pin`.
- On Ubuntu apt systems, writes `/etc/apt/sources.list.d/owncloud-client.list`
  when the ownCloud repository is missing.
- On Ubuntu apt systems with the standard ownCloud source file, rewrites
  `stable/latest` to `stable/6.0`.
- With `--restore-config`, copies a 6.x ownCloud config backup back to
  `~/.config/ownCloud/owncloud.cfg`.

After running on apt systems, refresh metadata and inspect the candidate:

```bash
sudo apt update
apt-cache policy owncloud-client
```

## Limitations

- This is not an official ownCloud tool.
- It is a package-management helper, not a universal ownCloud installer.
- The automatic apt repository add path is Ubuntu-specific.
- It does not downgrade packages by itself. If a machine is already on 7.x, use
  your package manager to install a 6.x package, then use `--restore-config` if
  needed.
- Always keep the original `owncloud.cfg.backup_*` files until sync is confirmed
  working.
