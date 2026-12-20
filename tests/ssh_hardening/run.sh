#!/bin/bash
# Runs the role over real SSH against a systemd container.   tests/ssh_hardening/run.sh debian:13
# Checks: it applies, a second run changes nothing, passwords are refused, and a policy that
# locks Ansible out is undone by the host itself.
set -euo pipefail
image=${1:?usage: run.sh <image>}
cd "$(dirname "$0")/../.."
name=ssh-hardening-${image//[:.]/-}; tmp=$(mktemp -d)
trap 'docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
step() { echo "[$image] $*"; }

docker build -q --build-arg IMAGE="$image" -t "$name" tests/ssh_hardening >/dev/null
docker run -d --name "$name" --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
  --tmpfs /run --tmpfs /tmp -p 127.0.0.1::22 "$name" >/dev/null
port=$(docker port "$name" 22/tcp | head -1 | sed 's/.*://')
ssh-keygen -q -t ed25519 -N '' -f "$tmp/key"
docker exec -i "$name" sh -c 'install -d -m700 -o tester -g tester ~tester/.ssh && cat > ~tester/.ssh/authorized_keys && chown tester: ~tester/.ssh/authorized_keys' < "$tmp/key.pub"

ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=3)
login() { ssh "${ssh_opts[@]}" -o BatchMode=yes -i "$tmp/key" -p "$port" tester@127.0.0.1 true 2>/dev/null; }
for _ in $(seq 40); do login && break; sleep 0.5; done
login || { step "FAIL: container never accepted SSH"; docker logs "$name" | tail; exit 1; }

echo "target ansible_host=127.0.0.1 ansible_port=$port ansible_user=tester ansible_ssh_private_key_file=$tmp/key ansible_ssh_common_args='${ssh_opts[*]}'" > "$tmp/hosts"
export ANSIBLE_CONFIG=$PWD/ansible.cfg ANSIBLE_ROLES_PATH=$PWD/roles ANSIBLE_HOST_KEY_CHECKING=False
play() { ansible-playbook -i "$tmp/hosts" playbooks/ssh_hardening.yml "$@" > "$tmp/log" 2>&1; }
must() { "$@" || { cat "$tmp/log"; step "FAIL: $*"; exit 1; }; }

must play -e '{"ssh_hardening_allow_users":["tester"]}'
step "ok: applied"
must play -e '{"ssh_hardening_allow_users":["tester"]}'
must grep -qE 'changed=0 .*failed=0' "$tmp/log"
step "ok: second run changes nothing"

methods=$(ssh "${ssh_opts[@]}" -o BatchMode=yes -o PubkeyAuthentication=no -p "$port" tester@127.0.0.1 true 2>&1 || true)
[[ $methods == *'(publickey)'* ]] || { step "FAIL: server offers more than keys: $methods"; exit 1; }
step "ok: passwords refused"

# Lie to the safety check so the policy really does lock this login out.
before=$(docker exec "$name" sha256sum /etc/ssh/sshd_config.d/00-ssh-hardening.conf)
if play -e '{"ssh_hardening_allow_users":["nobody-here"],"ssh_hardening_login_user":"nobody-here","ssh_hardening_rollback_seconds":60}'; then
  step "FAIL: lockout run should not succeed"; exit 1
fi
if login; then step "FAIL: lockout never happened, so this proves nothing"; exit 1; fi
for _ in $(seq 45); do login && break; sleep 1; done
must login
[ "$before" = "$(docker exec "$name" sha256sum /etc/ssh/sshd_config.d/00-ssh-hardening.conf)" ] || { step "FAIL: old policy not restored"; exit 1; }
step "ok: lockout undone by the host"
