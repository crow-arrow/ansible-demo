# ansible-demo

Ansible playbooks for a small VPS and a homelab: base setup, Node.js, Nginx, TLS, AmneziaWG, and a monitoring agent.

Real hostnames, addresses, and secrets are not in git. Copy the example files, then fill them in locally.

## Setup

```bash
cp inventories/hosts.example.yml inventories/hosts.yml
cp inventories/dev/group_vars/all.example.yml inventories/dev/group_vars/all.yml
cp inventories/prod/group_vars/all.example.yml inventories/prod/group_vars/all.yml
cp inventories/prod/group_vars/vpn.example.yml inventories/prod/group_vars/vpn.yml
cp inventories/homelab/group_vars/vpn.example.yml inventories/homelab/group_vars/vpn.yml
cp inventories/homelab/group_vars/monitoring.example.yml inventories/homelab/group_vars/monitoring.yml
cp inventories/homelab/group_vars/vault.example.yml inventories/homelab/group_vars/vault.yml
```

Put a real password and monitoring token into the vault file, then encrypt it:

```bash
ansible-vault encrypt inventories/homelab/group_vars/vault.yml
```

Those copies are listed in `.gitignore`.

## Playbooks

```bash
ansible-playbook server.yml
ansible-playbook vpn.yml --ask-vault-pass
ansible-playbook monitoring.yml --ask-vault-pass
```

`server.yml` installs the base host, Node.js, Nginx, and certificates. `vpn.yml` installs Docker, UFW, and AmneziaWG. `monitoring.yml` builds the monitoring binaries on the controller and installs the proxy and agent with systemd.

Set `wg_h1`–`wg_h4` in your private VPN vars before deploying AmneziaWG. The numbers in `roles/wireguard/defaults/main.yml` are placeholders.

## Roles

| Role | What it does |
|---|---|
| `base` | User, SSH, packages, fail2ban, unattended upgrades |
| `runtime_node` | Node.js and PM2 |
| `nginx` | Site configs and a health check |
| `ssl` | Certbot certificates |
| `docker` | Docker engine |
| `ufw` | Firewall rules from `ufw_rules` |
| `wireguard` | AmneziaWG (`wg-easy`) |
| `monitoring` | Proxy, static page, and host agent |
| `deploy_user` | App directories (optional) |
| `observability` | journald limits and node exporter (optional) |
