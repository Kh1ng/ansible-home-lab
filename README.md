# FlamingoLab - Ansible Homelab Automation

An Ansible-based infrastructure automation system for managing a homelab environment with Proxmox VMs, LXC containers, and development workstations.

## Overview

This repository contains Ansible playbooks and roles for provisioning, securing, and managing a multi-host homelab infrastructure. The automation handles everything from initial user bootstrap to security hardening, environment configuration, and Docker container management.

## Infrastructure

### Host Types
- **Virtual Machines**: Ubuntu/Fedora-based VMs running various services
- **LXC Containers**: Lightweight containers for specific services
- **Workstations**: Development environments with full tooling
- **Proxmox Nodes**: Hypervisor infrastructure (managed separately)

### Key Services
- **GitLab**: Self-hosted Git repository and CI/CD
- **Jellyfin**: Media server with *arr stack (Sonarr, Radarr, Prowlarr, Jellyseerr)
- **AppFlowy**: Collaboration platform
- **Supabase**: Backend-as-a-Service platform

## Playbooks

### Core Playbooks

#### khing.yml
Bootstrap the admin user (configured via `admin_username`) with sudo access on all targets.
- Intelligent connection fallback (admin user -> root)
- Creates user with NOPASSWD sudo
- Validates SSH and sudo access

```bash
ansible-playbook playbooks/khing.yml
ansible-playbook playbooks/khing.yml --limit vms
ansible-playbook playbooks/khing.yml --limit <hostname>
```

#### security.yml
Apply STIG-inspired security baseline controls.
- SSH hardening (disable root login, strong crypto)
- UFW firewall configuration with ICMP
- fail2ban intrusion prevention
- Docker security hardening (for docker_hosts group)

```bash
ansible-playbook playbooks/security.yml --check  # Dry-run first
ansible-playbook playbooks/security.yml --limit vms
ansible-playbook playbooks/security.yml --tags firewall  # Specific controls
```

#### ssh_hardening.yml
Apply only the SSH role, one host at a time. It stops at the first failure.
```bash
ansible-playbook playbooks/ssh_hardening.yml --limit <host> --check --diff
```

#### environment.yml
Deploy consistent development environment with dotfiles.
- GNU Stow for dotfile management
- Neovim configuration
- oh-my-zsh with plugins (syntax-highlighting, autosuggestions)
- Development tools (git, ripgrep, fzf, fd-find)

```bash
ansible-playbook playbooks/environment.yml --limit workstations
ansible-playbook playbooks/environment.yml --tags dotfiles
```

#### docker_update.yml
Update Docker containers across docker_hosts.
- Pull latest images
- Recreate containers with new images
- Configurable update strategies

```bash
ansible-playbook playbooks/docker_update.yml
```

#### suricata_ips.yml
Enable Suricata IPS integration for Proxmox guests.
- Installs Suricata on `pve_nodes`
- Loads `nfnetlink_queue` now and persists it across reboots
- Configures `NFQUEUE` in `/etc/default/suricata`
- Writes `ips: 1` and `ips_queues` in `/etc/pve/firewall/<VMID>.fw`
- Fails loudly when no targets resolve or explicit target names are invalid

```bash
ansible-playbook playbooks/suricata_ips.yml
ansible-playbook playbooks/suricata_ips.yml -e 'suricata_ips_targets=["gitlab","SkyBlock"]'
ansible-playbook playbooks/suricata_ips.yml -e suricata_ips_queues=0
```

#### smtp_relay.yml
Configure outbound SMTP relay on managed hosts using Proton SMTP credentials.
- Installs and configures `msmtp` + `mailx`
- Uses Ansible vars + vaulted credentials (no secrets in git)
- Enables service-generated mail (fail2ban, reports, etc.)

```bash
ansible-playbook playbooks/smtp_relay.yml -e smtp_relay_enabled=true
```

Optional daily report email:
```bash
ansible-playbook playbooks/suricata_ips.yml \
    -e suricata_daily_report_enabled=true \
    -e suricata_daily_report_email_to=ops@example.com
```

Global contact vars (recommended in `inventory/group_vars/all.yml`):
```yaml
admin_username: "opsadmin"
admin_email: "ops@example.com"
alerts_email_from: "alerts@homelab.local"
```

Then Suricata reporting can reuse those defaults without extra `-e` values:
```bash
ansible-playbook playbooks/suricata_ips.yml -e suricata_daily_report_enabled=true
```

### Utility Playbooks

#### fix-khing-env.yml
Repair environment setup for the configured admin user (installs oh-my-zsh, plugins, tools).

## Inventory Structure

```
inventory/
├── hosts.ini              # Host definitions with IPs and VMIDs
└── group_vars/
    ├── all.yml            # Global connection settings
    └── all/
        ├── vault.yml      # Encrypted secrets (gitignored)
        └── khing.yml.example
```

### Host Groups
- `vms` - Standard VMs
- `lxc` - LXC containers
- `docker_hosts` - Hosts running Docker services
- `workstations` - Development machines
- `pve_nodes` - Proxmox VE hypervisors

## Security Features

### Authentication
- Key-only SSH, with host keys checked
- Real inventory and secrets live outside this repo
- Playbooks that still use Ansible Vault need `--vault-password-file .vault_pass`

### Hardening Controls
- **SSH**: [`roles/ssh_hardening`](roles/ssh_hardening/README.md). Key-only, no root, modern algorithms, and it undoes itself if the change locks you out
- **Firewall**: UFW with default deny incoming, allow SSH/essential services
- **IPS**: fail2ban with optional SMTP email notifications
- **Updates**: Automated security patching (configurable)

### STIG Compliance
Security controls adapted from Ubuntu 24.04 STIG:
- Reference: https://stigaview.com/products/ubuntu2404/v1r1/
- Disable insecure services (telnet, rsh)
- Lock accounts with blank passwords
- Strong SSH cryptography
- Firewall enforcement

## Configuration

### Prerequisites
1. ansible-core 2.17+, then `ansible-galaxy collection install -r requirements.yml`
2. SSH access to target hosts, with their host keys already in `known_hosts`

### Initial Setup

1. **Clone repository**
```bash
git clone https://github.com/yourusername/FlamingoLab.git
cd FlamingoLab
```

2. **Create vault password file** (only for playbooks that use Ansible Vault)
```bash
echo "your-vault-password" > .vault_pass
chmod 600 .vault_pass
```

3. **Configure inventory**
`inventory/hosts.ini` is an example. Copy it somewhere private, fill in your hosts and pass it with `-i`.

4. **Create encrypted vault**
```bash
cp inventory/group_vars/all/khing.yml.example inventory/group_vars/all/khing.yml
ansible-vault encrypt inventory/group_vars/all/khing.yml
```

5. **Bootstrap hosts**
```bash
ansible-playbook playbooks/khing.yml
ansible-playbook playbooks/security.yml
ansible-playbook playbooks/environment.yml
```

### Ansible Configuration

Key settings in `ansible.cfg`:
- Inventory: `inventory/hosts.ini`
- Remote tmp: `/tmp` (for broad compatibility)
- SSH: Pipelining enabled, host key checking enabled

## SMTP Configuration

Proton SMTP relay is configured via Ansible variables and vault secrets:
- **Host**: `smtp.protonmail.ch` (default, configurable)
- **Port**: `587` (default, configurable)
- **Authentication**: SMTP username + token in vault (`smtp_relay_token` preferred)
- **From address**: apps@coltonspurgin.tech

Services that can use SMTP notifications:
- GitLab
- AppFlowy (gotrue)
- fail2ban notifications
- *arr stack (Sonarr, Radarr, Prowlarr)
- Jellyseerr

### SMTP Secrets (Vault)

```bash
cp inventory/group_vars/all/smtp_vault.yml.example inventory/group_vars/all/smtp_vault.yml
ansible-vault encrypt inventory/group_vars/all/smtp_vault.yml
ansible-vault edit inventory/group_vars/all/smtp_vault.yml
```

Then enable and apply relay config:

```bash
ansible-playbook playbooks/smtp_relay.yml -e smtp_relay_enabled=true
```

## Development Workflow

### Testing Strategy
1. Test playbooks with `--check` (dry-run)
2. Test on single non-critical host with `--limit`
3. Roll out to groups incrementally
4. Test on VMs/LXC before Proxmox nodes

### Adding New Hosts
1. Add to `inventory/hosts.ini` with IP and VMID
2. Add to appropriate group(s)
3. Run khing bootstrap: `ansible-playbook playbooks/khing.yml --limit <new-host>`
4. Apply security: `ansible-playbook playbooks/security.yml --limit <new-host>`

### Creating New Roles
- Place tasks in `roles/tasks/`
- Handlers in `roles/handlers/main.yml`
- Templates in `roles/templates/`
- Use tags for selective execution

## Docker Management

The `docker_update.yml` playbook provides automated container updates:
- Identifies running containers
- Pulls latest images
- Recreates containers with new versions
- Minimal downtime strategy

Target all docker hosts or specific services:
```bash
ansible-playbook playbooks/docker_update.yml
ansible-playbook playbooks/docker_update.yml --limit gitlab
```

## Troubleshooting

### Common Issues

**Vault decryption errors**
- Verify `.vault_pass` contains correct password
- Check vault file exists: `inventory/group_vars/all/vault.yml`

**Host unreachable**
- Verify IP in `inventory/hosts.ini`
- Test connectivity: `ansible <host> -m ping`
- Check SSH service: `ssh <admin_username>@<host-ip>`

**Sudo failures**
- Ensure admin user exists: run `khing.yml` first
- Verify NOPASSWD sudo: `ssh <admin_username>@<host> sudo -n true`

**Dotfiles not applying**
- Check if oh-my-zsh installed: `ls ~/.oh-my-zsh`
- Run fix: `ansible-playbook playbooks/fix-khing-env.yml --limit <host>`

## Project Structure

```
.
├── ansible.cfg              # Ansible configuration
├── inventory/
│   ├── hosts.ini           # Host inventory
│   └── group_vars/         # Group variables
├── playbooks/              # Ansible playbooks
│   ├── khing.yml
│   ├── security.yml
│   ├── environment.yml
│   └── docker_update.yml
└── roles/
    ├── tasks/              # Reusable task files
    ├── handlers/           # Service handlers
    └── templates/          # Jinja2 templates
```

## License

This is a personal homelab configuration. Use at your own risk and adapt for your environment.

## Author

Colton Spurgin - Infrastructure automation and homelab management
