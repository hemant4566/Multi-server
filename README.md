# WebLogic 15.1.1 on Oracle Linux — Podman Compose

Adapted from the WebLogic platform design in [hemant4566/Multi-server](https://github.com/hemant4566/Multi-server/tree/main/weblogic-platform). This is a separate implementation package, not a commit to that repository. It targets Oracle Linux with SELinux **Enforcing**, Podman and the standalone `podman-compose` provider. It preserves the original WLST domain creation, managed-domain pack/unpack, managed-server registration, Node Manager, TLS and per-server project architecture, while replacing automatic port slots with explicit ports.

**Validation status:** static YAML, Python and shell checks and offline configuration tests are included. Oracle WebLogic, Podman, WLST and actual SELinux behavior have not been exercised on a live Oracle Linux host. Test on a non-production machine first. This is a new-domain deployment, not an in-place conversion of an existing Docker domain volume.

## 1. Prerequisites

- Oracle Linux 9 (recommended), or compatible Oracle Linux with Podman, container-selinux, SELinux policy utilities, Python 3.9+, OpenSSL and a recent standalone `podman-compose` (1.3+ recommended). Obtain packages from your approved Oracle Linux repositories or approved package distribution channel. Do not weaken repository signatures or system security policies.
- Rootless Podman is the default deployment path. Your administrator must have configured subordinate UID/GID mappings, rootless networking and permitted container execution. If using rootful Podman instead, perform **all** commands under the same authorized root account and keep the project and secrets root-owned. Do not mix rootless and rootful commands.
- Oracle Container Registry account, accepted WebLogic image license, and Oracle Auth Token. Login interactively so the token is not in your command history:

```bash
podman login container-registry.oracle.com
podman pull container-registry.oracle.com/middleware/weblogic:15.1.1.0-generic-jdk21-ol9
getenforce
podman info
podman-compose --version
```

`getenforce` must report `Enforcing`. The launcher checks Podman's SELinux and seccomp status and refuses to continue if either is unavailable or disabled. It does not change SELinux, firewalld, crypto policies, FIPS, kernel sysctls, or system packages. Validate the exact Oracle Linux / Podman versions and the Oracle image under your organization's hardening and FIPS policies; this package is not FIPS-certified or validated against a specific benchmark.

## 2. Configure domain and ports

Edit `domain.properties` and `servers/*.env` before the first startup. Example defaults:

| Component | Port | Purpose | Single-mode exposure |
|---|---:|---|---|
| AdminServer | 7001 | Secure administration, HTTPS/T3S and Remote Console | Loopback only |
| AdminServer | 7002 | TLS listen port | Internal only |
| ms1 | 8001 | HTTPS application | Loopback only |
| ms1 | 9001 | Secure administration | Internal only |
| ms1 | 5556 | SSL Node Manager | Internal only |
| ms2 | 8002 | HTTPS application | Loopback only |
| ms2 | 9002 | Secure administration | Internal only |
| ms2 | 5557 | SSL Node Manager | Internal only |

`ADMIN_NAME`, `DOMAIN_NAME`, `CLUSTER_NAME`, and every managed-server name are configurable. `ADMIN_PORT` is the secured administration channel, not unencrypted HTTP. Set `ADMIN_BIND_IP` and `APP_BIND_IP` to an approved IPv4 interface if access outside the local host is required. The default is `127.0.0.1`. Certificates must cover the internal DNS names and any public DNS names/IPs used by clients. Use `ADMIN_PUBLIC_HOST` and `APP_PUBLIC_HOST` to specify these names. `0.0.0.0` exposes a port on every IPv4 interface; use only if explicitly approved. Do not open internal management and Node Manager ports to untrusted networks.

```bash
./wls-compose validate
./wls-compose add-server ms3 --port 8003 --admin-port 9003 --nm-port 5558
./wls-compose render ms3
```

The two supplied server configuration files already define ms1 and ms2. Rename or edit them before initializing, or remove the sample files if you want different servers. `add-server` writes a new file; it will not overwrite one. The wrapper validates names, memory and unique ports (1024–65535), and checks local bind availability before starting each fresh container. It cannot guarantee that another process will not bind a port between the check and startup. Ports, domain name, cluster and WebLogic listen addresses are fixed at domain/server creation; changing them afterward requires a controlled WebLogic reconfiguration or a new domain, not just editing a file. Never delete a production volume to change a port without a backup and approved migration plan.

## 3. Create private credentials and certificates

```bash
umask 077
mkdir -m 700 secrets
cp secrets.example/* secrets/
chmod 600 secrets/*
# Edit these locally with your approved editor or secret provisioning tool:
# secrets/admin.properties
# secrets/keystore_password
# secrets/app.env
```

Replace both password placeholders with unique strong passwords. `admin.properties` has exactly `username=` and `password=` lines; the launcher requires 12+ characters including a digit and special character. The keystore password must be at least 16 characters and include a digit and special character; use characters accepted by the validation rules (no whitespace, quotes or backslashes). `app.env` accepts literal `APP_...=value` entries, not executable shell syntax. This is intentionally more restrictive than the original repository; adapt application variable handling through an approved change if needed.

### Production (default)

Provide the following from your organization's PKI process, with mode 600:

- `secrets/ca.pem`: approved CA certificate bundle including required intermediate certificates.
- `secrets/trust.p12`: password-protected PKCS#12 containing the same approved trust anchors/CA chain.
- `secrets/identity-admin.p12`: Admin Server private key and full certificate chain, private key alias `wls-identity`.
- `secrets/identity-ms1.p12`, `secrets/identity-ms2.p12`, and identities for additional servers (use each exact configured server name in the filename).

All PKCS#12 identity/trust stores and their private key entries use the password in `secrets/keystore_password`. Certificates must permit server authentication and be appropriate for any required client-auth use. In single mode the internal DNS names are `<DOMAIN_NAME>-admin` and `<DOMAIN_NAME>-<server-name-lowercased-with-underscores-replaced-by-hyphens>`. For local clients also include `localhost` (DNS) and/or `127.0.0.1` (IP SAN) as appropriate. For multi mode use the assigned machine's DNS name. Configure the issuing chain correctly on each leaf identity. The launcher checks certificate chain, expiration and hostname against the PEM bundle, verifies the trust-store password and key entry, but does not replace an organization's certificate policy or confirm that independently supplied PEM and PKCS#12 bundles are identical.

### Local private CA (explicit lab option)

Only for an isolated non-production test environment, set `TLS_MODE=local-ca` in `domain.properties`. `init` generates a password-protected private CA, trust store and per-server RSA 3072-bit certificates, signed with SHA-256. The CA key remains in `secrets/ca.p12` on the provisioning host and is never mounted in server containers. Leaf keys are separate per server. Trust validation remains enabled. Import the CA's public certificate into your test client's approved trust store; do not bypass certificate warnings. Production defaults do not silently fall back to a test CA.

## 4. Start one Admin Server and two Managed Servers

```bash
./wls-compose init
./wls-compose start-all
```

Or launch individually:

```bash
./wls-compose start admin
./wls-compose start ms1
./wls-compose start ms2
./wls-compose status
```

The wrapper executes `podman-compose -p <domain>-<server> -f podman-compose.yml up -d` for each server, creates its isolated named data volume, stages only that server's required secret files and waits for its TLS-verified readiness check. Each server gets a separate container, Compose project and persistent domain volume. A DNS-enabled Podman bridge is shared by all servers within the domain. No Docker socket, Docker daemon, privileged container or Docker Compose-only `--wait`/`!reset` feature is used.

With the defaults, use `https://localhost:7001/rconsole` for the Remote Console (trust the configured CA) and `https://localhost:8001` / `https://localhost:8002` for applications after deployment. The browser may return an application 404 until an app is deployed. Managed Servers register with the admin using secured T3S and run via authenticated SSL Node Manager; the Remote Console can control them. The launcher waits up to `START_TIMEOUT` seconds per server and fails rather than bypassing TLS.

```bash
./wls-compose logs admin
./wls-compose logs ms1
./wls-compose stop ms1
./wls-compose start ms1
```

`start <name> --recreate` replaces the container but retains the external volume, allowing approved runtime changes such as memory or compatible certificate renewal. Changing the keystore password, credentials, names or domain/listen ports in an existing domain requires separate coordinated WebLogic changes; this wrapper does not perform password rotation or live port migration. For removal, stop the managed container on its host first, then on the admin host run `./wls-compose remove-server ms1 --confirm`. It deregisters the stopped server and archives its config; its volume/container and certificate are retained. Do not restart a retired container (it can self-register). Follow your approved data-retention/decommissioning process.

## 5. Multiple physical Oracle Linux hosts (optional)

The default and recommended configuration for one physical host is `MODE=single`. For multiple hosts, set `MODE=multi`, `ADMIN_HOST=<admin-machine-DNS>` and each `MS_HOST=<assigned-machine-DNS>`. The separate `podman-compose.multi.yml` uses host networking, which provides less network isolation than single mode. Keep host firewalls enabled; use approved source-restricted firewall rules to permit the admin/managed/Node Manager flows only between authorized hosts. Ensure forward and reverse DNS and the certificate SANs match. Do not use the single-mode loopback publish settings as a firewall in multi mode; host networking does not use published ports.

1. On admin host, configure all managed server files and obtain/issue their identities. Run `./wls-compose init`, then `./wls-compose start admin`.
2. Export the domain template with `./wls-compose export-template /approved/private/path/managed-domain.jar`. The template contains domain encryption material; restrict it to mode 600 and transfer over an approved encrypted channel (e.g. SSH/SCP).
3. Copy the same package/configuration to the designated managed host, plus the private admin credentials, keystore password, application variables, CA bundle, trust store and **only that host's managed-server identity**. Do not transfer the admin private identity or CA private key unnecessarily. Run `./wls-compose init --managed-only`, then `./wls-compose import-template /approved/private/path/managed-domain.jar` and `./wls-compose start ms1` (or its assigned name). Ensure input file permissions are 600.

All hosts must use the same Podman execution identity convention locally. The wrapper checks that the multi-mode listen host resolves to local bindable addresses before startup. Do not use `start-all` in multi mode.

## 6. Security controls and operational requirements

- SELinux Enforcing and Podman seccomp required; `:Z` on per-container read-only secret directories and `:z` on the shared scripts/export directories. SELinux is never disabled or set to permissive.
- No privileged mode; long-running WebLogic processes use the Oracle image's non-root account, drop all Linux capabilities and set no-new-privileges. A short-lived volume initializer runs as namespace root with only ownership-related capabilities; certificate helpers are isolated and network-disabled.
- Secured production mode, administration channel, TLS application listeners, SSL Node Manager with authentication, no plaintext listen port, no hostname verification bypass. curl requests verify the supplied CA and hostname. Java trust-store configuration is password-protected; no password in Compose environment variables or normal command-line arguments.
- Boot identity and Node Manager working configuration use a private-file-permission tmpfs (`/run/wls`, nosuid/nodev/noexec). Original secrets remain private on the host; runtime copies are group-readable only by the mapped Oracle group and mounted read-only. Protect the Podman account, runtime directory, host storage and backups. This is not an encrypted secret vault, and authorized host/container processes can read their necessary credentials. Use enterprise secrets provisioning and encrypted storage as required.
- The shared export directory and per-server volumes contain sensitive domain material. Backup and restore through approved encrypted storage. The wrapper never deletes named volumes automatically. The filesystem within the container is not mounted entirely read-only because WebLogic writes runtime and installation-related files.
- Network exposure is loopback-only by default in single mode. For remote administration consider approved SSH tunneling or a restricted TLS endpoint, and preserve SELinux/firewall enforcement. Runtime containers use a private domain bridge, not the host network, unless multi mode is selected.
- Rootless Podman restart policies are not a complete boot-time service management solution. For automatic startup after reboot, deploy approved systemd/Quadlet units or a controlled user service and validate it with your security team; this package does not enable lingering, alter systemd, or register a boot service.
- Pin an approved image digest, update to your approved Oracle CPU/PSU, scan images, review Oracle WebLogic security recommendations, and verify your organizational TLS/cipher/FIPS requirements before production rollout.

## 7. Runtime acceptance checklist (must be performed on target host)

- `getenforce` remains `Enforcing`; `podman info` shows SELinux and seccomp enabled.
- `./wls-compose validate` reports all ports unique; start Admin and both Managed Servers, then confirm healthy status and WebLogic Remote Console server states.
- Check the actual runtime configuration with `podman inspect production-domain-admin` and equivalent managed-server containers: non-root, no privileged mode, capabilities dropped, secret mounts read-only, network/port bindings as intended.
- Verify certificate chains and client hostname validation, e.g. `curl --cacert secrets/ca.pem https://localhost:7001/weblogic/ready`. Do not use insecure TLS options.
- Confirm an invalid CA or hostname fails. Confirm internal ports are not published in single mode and external admin access is restricted.
- Stop/start a Managed Server from Remote Console and from the launcher; confirm Node Manager and cluster membership. Validate crash/restart and backup/restore on a non-production domain.
- Check SELinux denials using your approved audit procedures. If policy blocks an operation, investigate the specific denial and fix labels/ownership or seek a reviewed narrow policy change. Do not disable SELinux or blanket-allow denials.

## References

- Original repository: https://github.com/hemant4566/Multi-server/tree/main/weblogic-platform
- Oracle WebLogic 15.1.1 secured production mode: https://docs.oracle.com/en/middleware/standalone/weblogic-server/15.1.1/secmg/using-secured-production-mode.html
- Oracle WebLogic 15.1.1 production hardening: https://docs.oracle.com/en/middleware/standalone/weblogic-server/15.1.1/lockd/secure.html
- Oracle WebLogic Node Manager: https://docs.oracle.com/en/middleware/standalone/weblogic-server/15.1.1/nodem/java_nodemgr.html
- Podman Compose project: https://github.com/containers/podman-compose
