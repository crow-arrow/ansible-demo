# Admin UIs reach the overlay through systemd-socket-proxyd

The admin opens every admin UI over Netbird; an SSH tunnel is only the fallback for a host
whose overlay does not work yet. The Beszel hub already listens on the overlay address.
Backrest did not: it listened on `127.0.0.1:9898`, and the orchestrator run reaches its API
through the same address (`backrest_orchestrator_api_url`).

Backrest therefore stays on `127.0.0.1:9898`, the address for automation. A systemd socket
listens on the overlay address, the address for people, and starts
`systemd-socket-proxyd`, which passes each connection to `127.0.0.1:9898`. The role
`admin_ui_proxy` installs one socket and one service per entry of `admin_ui_proxy_uis`, so
the optional AmneziaWG UI uses the same units.

- **No new package.** `systemd-socket-proxyd` comes with systemd on Ubuntu 26.04.
- **`FreeBind=yes`.** The socket binds to the overlay address even when the Netbird
  interface is not up yet at boot, so the boot order does not matter.
- **Hardened service.** `DynamicUser`, `NoNewPrivileges`, a read-only system. No
  `PrivateNetwork`: the proxy must reach the host's loopback.
- **ufw** opens the port only on the Netbird interface and for the overlay address
  (`interface`, `to_ip`), so a LAN neighbour cannot route to it through the host. The Netbird access policy
  admits only the admin's devices. Backrest keeps its own login.

## Considered Options

- **Bind Backrest to the overlay address.** Backrest listens on one address, so the
  orchestrator run would reach its API through Netbird: the weekly-c backup would fail
  when Netbird is down, and Backrest could fail at boot when it starts before the Netbird
  interface.
- **Listen on `0.0.0.0` and open the port in ufw only on `wt0`.** The firewall would be the
  only guard; one wrong rule would expose the UI on the LAN or the internet.
- **DNAT from the overlay address to localhost in nftables.** Needs
  `net.ipv4.conf.*.route_localnet=1`, which weakens the kernel's protection of the
  loopback range, and rules that are easy to break on an update of ufw or Docker.
- **Caddy as a reverse proxy.** A new service and package for one or two UIs.

## Consequences

- No HTTPS on the admin UIs: WireGuard already encrypts the overlay traffic.
- One socket and one service per UI. A UI removed from `admin_ui_proxy_uis` keeps its
  units until they are removed by hand.
- When the overlay address changes (a rebuilt host), the next playbook run writes the new
  address into the socket and restarts it. The ufw rule for the old address stays until
  it is deleted by hand (`ufw status numbered`, `ufw delete <n>`).
- With more UIs, or a need for certificates, move to a reverse proxy such as Caddy.
