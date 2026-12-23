#!/bin/sh
# Install or tune the Wazuh agent inside one Debian/Ubuntu guest. Safe to run again.
# usage: wazuh-agent-guest.sh <manager> <agent-name> <version> <deb-path> <cpu-quota> [no-journal]
# no-journal keeps the system log on the guest, for guests whose logs hold private data.
# The enrollment password arrives on stdin, so it never shows up in a process list.
set -eu
umask 022
manager=$1 name=$2 version=$3 deb=$4 quota=$5 journal=${6:-journal}
password=$(cat)
export DEBIAN_FRONTEND=noninteractive
changed=no

current=$(dpkg-query -W -f '${db:Status-Status} ${Version}' wazuh-agent 2>/dev/null || true)
case $current in "installed "*) current=${current#installed } ;; *) current= ;; esac

# Never downgrade: an agent that is already newer is reported, not touched.
if [ -z "$current" ] || dpkg --compare-versions "$current" lt "$version"; then
  # A guest without internet access must fail here, not hang.
  timeout 90 apt-get update -qq || { echo "FAILED: apt-get update"; exit 1; }
  WAZUH_MANAGER=$manager WAZUH_AGENT_NAME=$name \
    apt-get install -y -qq --allow-change-held-packages -o Dpkg::Options::=--force-confold "$deb" >/dev/null
  changed=yes
fi
apt-mark hold wazuh-agent >/dev/null   # agents must not get ahead of the manager

# Scans may take longer, but can't slow down the services on this guest.
dropin=/etc/systemd/system/wazuh-agent.service.d/limits.conf
want="[Service]
Nice=15
CPUQuota=$quota
IOSchedulingClass=idle"
if [ "$(cat "$dropin" 2>/dev/null || true)" != "$want" ]; then
  mkdir -p "${dropin%/*}"
  printf '%s\n' "$want" > "$dropin"
  systemctl daemon-reload
  changed=yes
fi

conf=/var/ossec/etc/ossec.conf
if [ "$journal" = no-journal ] && grep -q '<location>journald</location>' "$conf"; then
  sed -i '/<localfile>/{:a;N;/<\/localfile>/!ba;/<location>journald<\/location>/d}' "$conf"
  ! grep -q '<location>journald</location>' "$conf" || { echo "FAILED: journald is still collected"; exit 1; }
  changed=yes
fi

enrolled() { [ -s /var/ossec/etc/client.keys ]; }
pass=/var/ossec/etc/authd.pass
if ! enrolled; then
  (umask 077; printf '%s' "$password" > "$pass")
  chown root:wazuh "$pass"; chmod 640 "$pass"
  trap 'rm -f "$pass"' EXIT
  changed=yes
fi
systemctl enable -q wazuh-agent
if [ "$changed" = yes ]; then systemctl restart wazuh-agent; fi
i=0
until enrolled; do
  i=$((i + 1)); [ "$i" -le 30 ] || { echo "FAILED: no enrollment after 60s"; exit 1; }
  sleep 2
done
systemctl is-active -q wazuh-agent || { echo "FAILED: agent is not running"; exit 1; }
if [ "$changed" = yes ]; then echo CHANGED; else echo OK; fi
