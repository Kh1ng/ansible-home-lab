# ssh_hardening

Key-only SSH with modern algorithms for Debian and Ubuntu, built so a bad policy can't lock you out.

1. It refuses to start if the policy would reject the account Ansible is logged in as.
2. It turns password logins off only if the admin account exists and has a key sshd will accept. Otherwise it
   leaves them as they are and says why. It never turns them back on.
3. It writes one drop-in, `/etc/ssh/sshd_config.d/00-ssh-hardening.conf`, and leaves `sshd_config` alone.
4. Before reloading sshd it arms a timer on the host that restores the previous policy.
5. It drops its connection and logs in again. Only a successful login cancels the timer.
6. It reads back the settings sshd really uses, to catch another file overriding the policy.

```yaml
- hosts: all
  roles:
    - role: ssh_hardening
      vars:
        ssh_hardening_allow_users: [admin]
```

| Variable | Default | Use |
|---|---|---|
| `ssh_hardening_allow_users` | `[]` | Required. Accounts that may log in |
| `ssh_hardening_admin_user` | first allowed user | The account that needs a working key before passwords go off |
| `ssh_hardening_permit_root_login` | `"no"` | `prohibit-password` on Proxmox nodes, which log in to each other as root |
| `ssh_hardening_allow_tcp_forwarding` | `"no"` | `"yes"` on a jump host |
| `ssh_hardening_rollback_seconds` | `180` | Time before the host undoes the change itself. Minimum 60 |

The algorithm lists are in `defaults/main.yml`. Entries the host's OpenSSH doesn't support are skipped.

Many settings follow the Ubuntu 24.04 STIG, but this role is not a compliance check.

A key counts only if it is ed25519 or RSA, has no options such as `command=` in front, and passes sshd's
ownership and permission rules. Anything unclear leaves passwords alone.

## Test

These need Docker, and run the role over real SSH against a systemd container:

- `tests/ssh_hardening/run.sh debian:13 policy`: when passwords go off, and that a second run changes nothing
- `tests/ssh_hardening/run.sh debian:13 lockout`: locks itself out on purpose to prove the rollback works
