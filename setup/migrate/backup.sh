#!/bin/bash
# Snapshot the few things that don't come back from this repo before wiping the
# OS disk: blender prefs, claude prefs/memory, ssh key, yubikey u2f registration,
# and the extra fstab mounts. Lands on /mnt/shared, which lives on the other disk.
#   backup.sh [--dry-run] [dest_dir]
set -euo pipefail

dry_run=false
if [[ "${1:-}" == "--dry-run" ]]; then
  dry_run=true
  shift
fi
dest="${1:-/mnt/shared/migration-$(date +%F)}"
archive="$dest/backup.tar.zst"

# paths are relative to / so restore.sh can split home and etc back apart
rel_home="${HOME#/}"
paths=(
  "$rel_home/.config/blender"
  "$rel_home/.claude/settings.json"
  "$rel_home/.claude/plans"
  "$rel_home/.ssh"
  "$rel_home/.config/Yubico/u2f_keys"
  etc/fstab
  etc/samba/credentials
)
for mem in "$HOME"/.claude/projects/*/memory; do
  [[ -d "$mem" ]] && paths+=("${mem#/}")
done

missing=0
for p in "${paths[@]}"; do
  if test -e "/$p"; then
    echo "  + /$p"
  else
    echo "  ! missing: /$p"
    missing=1
  fi
done
[[ $missing == 1 ]] && echo "some paths are missing - continuing without them"

if $dry_run; then
  echo "dry run: would write $archive"
  exit 0
fi

existing=()
for p in "${paths[@]}"; do
  test -e "/$p" && existing+=("$p")
done

mkdir -p "$dest"
# sudo for /etc/samba/credentials; -p keeps modes so ssh/u2f perms survive
sudo tar --zstd -cpf "$archive" -C / "${existing[@]}"
sudo chown "$(id -u):$(id -g)" "$archive"
chmod 600 "$archive"

contents=$(tar --zstd -tf "$archive")
ok=true
for must in userpref.blend .ssh/id_ed25519 u2f_keys; do
  if grep -q "$must" <<<"$contents"; then
    echo "verified: $must"
  else
    echo "NOT FOUND in archive: $must"
    ok=false
  fi
done
$ok || exit 1
# the repo isn't cloned yet when restoring (no ssh key), so ship the restore script too
cp "$(dirname "$0")/restore.sh" "$dest/"
echo "backup written to $archive ($(du -h "$archive" | cut -f1))"
