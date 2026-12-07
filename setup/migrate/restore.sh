#!/bin/bash
# Counterpart to backup.sh, run on the fresh install before cloning this repo
# (the ssh key has to be back first). Copy it off /mnt/shared or curl it.
#   restore.sh /mnt/shared/migration-<date>/backup.tar.zst
set -euo pipefail

archive="${1:?usage: restore.sh path/to/backup.tar.zst}"
stage=$(mktemp -d)
trap 'sudo rm -rf "$stage"' EXIT

sudo tar --zstd -xpf "$archive" -C "$stage"

# the archive stores home as whatever $HOME was on the old box; take the one dir
old_home=$(find "$stage/home" -mindepth 1 -maxdepth 1 -type d | head -n1)
sudo chown -R "$(id -u):$(id -g)" "$old_home"
cp -a "$old_home/." "$HOME/"
chmod 700 "$HOME/.ssh"
chmod 600 "$HOME"/.ssh/id_* 2>/dev/null || true
echo "restored blender, claude, ssh and yubikey files into $HOME"

# only carry over the extra mounts - root/esp uuids are new on this install
if [[ -f "$stage/etc/fstab" ]]; then
  sudo apt install -y cifs-utils
  grep -E '^[^#].*(/mnt/shared|/mnt/saga)' "$stage/etc/fstab" | while read -r line; do
    mount_point=$(awk '{print $2}' <<<"$line")
    sudo mkdir -p "$mount_point"
    if grep -qF "$line" /etc/fstab; then
      echo "fstab already has $mount_point"
    else
      echo "$line" | sudo tee -a /etc/fstab >/dev/null
      echo "fstab += $mount_point"
    fi
  done
  sudo systemctl daemon-reload
fi

if [[ -f "$stage/etc/samba/credentials" ]]; then
  sudo install -D -m 600 -o root -g root "$stage/etc/samba/credentials" /etc/samba/credentials
  echo "restored /etc/samba/credentials"
fi

echo "done - run 'sudo mount -a' to check the mounts, then clone dotfiles and run setup/seterup.sh"
