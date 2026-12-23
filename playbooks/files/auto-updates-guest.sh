#!/bin/sh
# Turn on Debian's automatic updates inside one guest, and catch up when first enabled.
set -eu
umask 022
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1   # needrestart would restart this updater and deadlock
conf=/etc/apt/apt.conf.d/20auto-upgrades
want='APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";'
if dpkg-query -W -f '${db:Status-Status}' unattended-upgrades 2>/dev/null | grep -qx installed \
   && [ "$(cat "$conf" 2>/dev/null || true)" = "$want" ]; then
  echo OK; exit 0
fi
# A guest without internet access must fail here, not hang.
timeout 90 apt-get update -qq || { echo "FAILED: apt-get update"; exit 1; }
apt-get install -y -qq -o DPkg::Lock::Timeout=120 unattended-upgrades >/dev/null
printf '%s\n' "$want" > "$conf"
unattended-upgrade
apt-get update -qq
echo "CHANGED: $(apt list --upgradable 2>/dev/null | grep -c security || true) security updates left"
