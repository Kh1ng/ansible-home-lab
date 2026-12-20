#!/bin/bash
# Runs the role over real SSH against a systemd container.
#   tests/ssh_hardening/run.sh debian:13 policy    when passwords go off, and that a second run changes nothing
#   tests/ssh_hardening/run.sh debian:13 lockout   a policy that locks Ansible out is undone by the host
set -euo pipefail
image=${1:?usage: run.sh <image> <policy|lockout>}; scenario=${2:?policy or lockout}
[[ $scenario =~ ^(policy|lockout)$ ]] || { echo "unknown scenario: $scenario"; exit 1; }
cd "$(dirname "$0")/../.."
name=ssh-hardening-${image//[:.]/-}-$scenario; tmp=$(mktemp -d)
trap 'docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
step() { echo "[$image $scenario] $*"; }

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

users() { printf '{"ssh_hardening_allow_users":[%s]}' "$1"; }
offers() { ssh "${ssh_opts[@]}" -o BatchMode=yes -o PubkeyAuthentication=no -p "$port" tester@127.0.0.1 true 2>&1 || true; }
passwords() {  # on|off
  local got; got=$(offers)
  case $1 in on) [[ $got == *password* ]];; off) [[ $got == *'(publickey)'* ]];; esac || { step "FAIL: wanted passwords $1, server said: $got"; exit 1; }
}
in_box() { docker exec -i "$name" sh -c "$1"; }

policy() {
  # 'admin' is the account that must have a working key; Ansible itself logs in as 'tester'.
  both=$(users '"admin","tester"')
  must play -e "$both"; passwords on; must grep -q 'account admin does not exist' "$tmp/log"
  step "ok: passwords stay on without the admin account"
  in_box 'useradd -m admin'
  must play -e "$both"; passwords on; must grep -q 'admin has no usable key' "$tmp/log"
  step "ok: passwords stay on without an admin key"
  in_box 'install -d -m700 -o admin -g admin ~admin/.ssh; (printf "command=\"/bin/true\" "; cat) > ~admin/.ssh/authorized_keys; chown admin: ~admin/.ssh/authorized_keys' < "$tmp/key.pub"
  must play -e "$both"; passwords on
  step "ok: a command-only key does not count"
  in_box 'cat > ~admin/.ssh/authorized_keys; chmod 666 ~admin/.ssh/authorized_keys' < "$tmp/key.pub"
  must play -e "$both"; passwords on; must grep -q 'sshd would ignore' "$tmp/log"
  step "ok: a key sshd would ignore does not count"
  in_box 'chmod 600 ~admin/.ssh/authorized_keys'
  must play -e "$both"; passwords off
  step "ok: passwords off once the admin key works"
  must play -e "$both"; must grep -qE 'changed=0 .*failed=0' "$tmp/log"
  step "ok: second run changes nothing"
  in_box 'rm ~admin/.ssh/authorized_keys'
  must play -e "$both"; passwords off
  step "ok: passwords never turned back on"
}

lockout() {
  must play -e "$(users '"tester"')"; passwords off
  # Lie to the safety check so the policy really does lock this login out.
  before=$(in_box 'sha256sum /etc/ssh/sshd_config.d/00-ssh-hardening.conf')
  if play -e "$(users '"nobody-here"')" -e ssh_hardening_login_user=nobody-here -e ssh_hardening_rollback_seconds=60; then
    step "FAIL: lockout run should not succeed"; exit 1
  fi
  if login; then step "FAIL: lockout never happened, so this proves nothing"; exit 1; fi
  for _ in $(seq 45); do login && break; sleep 1; done
  must login
  [ "$before" = "$(in_box 'sha256sum /etc/ssh/sshd_config.d/00-ssh-hardening.conf')" ] || { step "FAIL: old policy not restored"; exit 1; }
  step "ok: lockout undone by the host"
}

"$scenario"
