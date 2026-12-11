# WebLogic 15.1.1 on Oracle Linux — Podman Compose

One Admin Server, two Managed Servers, one cluster. All names and ports are in `domain.properties`. No custom launcher. No host certificate-directory mount. SELinux, firewalld, seccomp and system crypto policies remain enabled.

## 1. Prepare Oracle Linux

Use the same Linux account for all Podman commands (rootless is recommended). Install Podman and a current standalone `podman-compose` provider from approved repositories. Verify:

```bash
getenforce                       # must report Enforcing
podman --version
podman-compose --version
podman login container-registry.oracle.com
```

Accept the Oracle WebLogic image license on the registry website and use your Oracle authentication token. Run all remaining commands from this extracted directory. Do not use `sudo` for some Podman commands and not others.

## 2. Configure names and ports

Edit `domain.properties`. Example defaults:

| Server | Administration (HTTPS) | Application SSL (HTTPS) | Node Manager (SSL, internal) |
|---|---:|---:|---:|
| AdminServer | 7001 | 7002 | — |
| ManagedServer1 | 9001 | 8001 | 5556 |
| ManagedServer2 | 9002 | 8002 | 5557 |

All eight ports should be distinct and available; use unprivileged ports (1024–65535) for rootless Podman unless your approved OS policy allows otherwise. Only the dedicated Admin administration port and managed application ports are published to the host. The regular Admin SSL port remains enabled internally. Node Manager and managed administration ports remain on the Compose network. `BIND_IP=0.0.0.0` publishes these three ports on all IPv4 host interfaces for remote access. Keep firewalld enabled and restrict administration ports to authorized management networks; restrict application ports to approved clients. Do not expose administration ports directly to the public internet. You may set `BIND_IP` to a specific host interface address if required by policy.

Server names and DNS hostnames are different settings. Set `ADMIN_NAME`, `MS1_NAME`, and `MS2_NAME` to the exact WebLogic names you want. Container names are `<DOMAIN_NAME>-<configured server name>`. The Compose service keys `admin`, `ms1`, and `ms2` remain fixed for commands only. Replace the example `.test` hostnames in `ADMIN_HOST`, `MS1_HOST`, and `MS2_HOST` with distinct DNS names covered by your JKS certificate. Podman registers these as private network aliases; the managed servers connect to `t3s://ADMIN_HOST:ADMIN_PORT`, not a pod name. The Admin hostname must also resolve to the physical server from external console clients (using your DNS or approved hosts configuration). Inside the private network it resolves to the Admin container. Use DNS-enabled Podman bridge networking. Keep names, addresses and ports stable after first creation; changes to an existing domain need WebLogic configuration changes, not just Compose edits.

Set the Compose project explicitly in each new terminal (do not source the properties file):

```bash
PROJECT=$(sed -n 's/^DOMAIN_NAME=//p' domain.properties | tr -d '\r')
```

Use a lowercase domain name with letters, digits and hyphens. Keep server names simple and distinct, without spaces or slashes. The project, network and all five volumes are domain-specific. JVM memory limits remain configured, but container `mem_limit` directives were removed for compatibility with the reported resource-limit error. Plan total physical memory accordingly.

## 3. Put JKS files and credentials in secrets/

```text
secrets/
  identity.jks
  trust.jks
  wls_admin
  keystore_password
  app_env
```

Copy the example password files to the actual filenames, and edit them privately:

```bash
umask 077
cp secrets/wls_admin.example secrets/wls_admin
cp secrets/keystore_password.example secrets/keystore_password
vi secrets/wls_admin
vi secrets/keystore_password
chmod 700 secrets
chmod 600 secrets/*
```

Provide your existing `identity.jks` and `trust.jks`; do not generate or convert them. The identity must contain a private key and certificate chain under `KEY_ALIAS`. This simplified deployment assumes one identity valid for all three configured server DNS names and any client-facing DNS name/IP used for TLS access. The truststore must contain only trusted CA certificates. The identity key, identity store and trust store use the same password in this version. `wls_admin` contains `username=...` and `password=...` on separate lines. `app_env` is optional content (empty or APP_ variables only). Use strong credentials and avoid newline characters in passwords. No passwords belong in `domain.properties`.

## 4. Initialize (one command)

From the project directory, using Bash, run:

```bash
(set -o pipefail; tar -C secrets -cf - identity.jks trust.jks wls_admin keystore_password app_env | podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" --profile setup run --rm -T init)
```

This creates the five named volumes, prepares their permissions and imports your JKS files and credentials through standard input. No host secrets directory is mounted. Stop if the command fails. The helper is isolated from networking and uses only the capabilities required for volume ownership setup. Runtime servers remain non-root. The setup profile prevents the helper from starting during ordinary `up`.

Run this once per domain, or again while the domain is stopped when rotating certificates. The credentials volume is not encrypted automatically; use approved host storage encryption and restrict access. The three servers share the identity key in this design.

## 5. Start WebLogic

```bash
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" up -d
```

The Admin Server creates the secured domain, packs its managed template and starts. Managed Servers wait for the template and verified Admin TLS readiness, register with the Admin Server using WLST, enroll their local domain with Node Manager, then start using SSL Node Manager. Allow time for first boot. See logs below if readiness fails.

```bash
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" ps
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" logs admin
```

Remote Console: `https://<certificate-covered-host>:7001/rconsole` (replace port if configured). Applications: HTTPS on 8001 and 8002 by default. Use a client hostname resolving to the published address that matches the certificate, and trust the issuing CA. Do not bypass hostname/certificate verification. Remote access is available through the Oracle Linux host address, subject to existing firewall rules.

## 6. Daily commands

Run from the same extracted folder.

```bash
# Status
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" ps
# Stop one server
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" stop ms1
# Start it again
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" up -d ms1
# Logs
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" logs ms1
# Stop/remove containers and network (named volumes remain; never use down -v)
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" down
```

You can start/stop managed servers in Remote Console while their Node Manager containers remain running. Never delete a data or credentials volume unless intentionally decommissioning the domain. Back up all volumes securely and consistently while stopped, including the sensitive packed template. Certificate rotation: stop the domain, update local JKS files, repeat Step 4, and restart. Password changes also require updating WebLogic configuration; replacing the file alone is not sufficient.

## Storage layout

| Named volume (prefix: DOMAIN_NAME-) | Container path | Access |
|---|---|---|
| admin-data | /u01/oracle/user_projects | Admin only, RW |
| ms1-data | /u01/oracle/user_projects | MS1 only, RW |
| ms2-data | /u01/oracle/user_projects | MS2 only, RW |
| credentials | /run/secrets | All three, RO |
| export | /export | Admin RW, managed RO |

Inspect with `podman volume ls` or `podman volume inspect production-domain-credentials (replace the domain prefix)`. Do not print secret contents. Boot credentials, Node Manager settings and extracted CA PEM are prepared in container tmpfs.

## Additional domains and servers

For another domain, extract into another directory, change `DOMAIN_NAME`, DNS names and all published ports, supply matching JKS files, set `PROJECT` from that folder and repeat setup. Example: domain `billing` uses ports 7101/7102, 8101/8102, 9101/9102 and 5656/5657. Domain `orders` can retain the original ports. Each gets its own `<DOMAIN_NAME>-net`, five volumes and distinct container names. No shared writable domain data. Do not run `down` for the wrong project. A single wildcard certificate may cover several DNS names only if its actual SANs match them; never bypass verification.

For an existing deployment, stop it using its original Compose file and project before replacing files. Back up the five volumes. Keep the existing domain name, WebLogic server names, ports and certificate-covered hostnames when migrating. Persisted WebLogic settings are not automatically rewritten; changes to an existing server name or listen address require a WebLogic configuration migration. A new domain name creates a separate deployment, not a rename. Do not delete volumes to resolve connectivity. For a third Managed Server, duplicate the `ms2` service in the Compose file, replace its service name, host/name/port/memory variable references and data volume, declare the new named data volume and add it to the init service, and add corresponding properties. Include its hostname in the identity certificate. The shared WLST script registers the new server. This minimal version does not include a dynamic add/remove launcher or multi-host orchestration; remove server definitions through WebLogic Remote Console after stopping the server, then remove its Compose service. Do not delete persisted data automatically.

## Check Managed Server connectivity

```bash
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" ps
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" logs ms1
podman network inspect "$PROJECT-net"
podman-compose -f podman-compose.yml --env-file domain.properties -p "$PROJECT" exec ms1 getent hosts admin.example.test
```

Replace `admin.example.test` with your configured `ADMIN_HOST`. Check that the private DNS alias resolves, the Admin TLS certificate matches it, and the logs show registration/enrollment and a successful start request. Inspect the earliest error, not just the restart loop. Do not weaken SSL verification or SELinux.

## Validation and troubleshooting

Offline YAML parsing, embedded Bash syntax and WLST Python syntax were checked. The init service requires a provider supporting profiles and non-TTY stdin forwarding with run -T; verify on your installed podman-compose version. Actual Podman Compose interpolation, Oracle image execution, WLST MBeans, Node Manager startup, JKS compatibility with your Oracle Linux crypto/FIPS policy, and Remote Console operation still need a live test. No security policy is weakened to work around errors. Check `podman logs <container-name>`, `podman inspect <container-name>` and approved SELinux audit logs for failures. Confirm hostnames match certificate SANs, JKS passwords and alias are correct, ports are free and the image's Oracle runtime user exists. If the image rejects JKS under a mandated crypto policy, consult your security team; do not disable the policy.
