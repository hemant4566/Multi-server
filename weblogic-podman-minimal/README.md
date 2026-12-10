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

All eight ports should be distinct and available; use unprivileged ports (1024–65535) for rootless Podman unless your approved OS policy allows otherwise. Only the Admin ports and managed application ports are published to the host. Node Manager and managed administration ports remain on the Compose network. `BIND_IP=127.0.0.1` is the secure default; change it to an approved host interface only if remote access is required, and apply narrowly scoped firewall rules using your normal security process.

Server names and DNS hostnames are different settings. Set `ADMIN_HOST`, `MS1_HOST` and `MS2_HOST` to unique DNS names that your identity certificate covers. Keep names, addresses and ports stable after first creation; changes to an existing domain need WebLogic configuration changes, not just Compose edits.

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
chmod 700 secrets
chmod 600 secrets/*
```

Provide your existing `identity.jks` and `trust.jks`; do not generate or convert them. The identity must contain a private key and certificate chain under `KEY_ALIAS`. This simplified deployment assumes one identity valid for all three configured server DNS names and any client-facing DNS name/IP used for TLS access. The truststore must contain only trusted CA certificates. The identity key, identity store and trust store use the same password in this version. `wls_admin` contains `username=...` and `password=...` on separate lines. `app_env` is optional content (empty or APP_ variables only). Use strong credentials and avoid newline characters in passwords. No passwords belong in `domain.properties`.

## 4. One-time volume setup

Load the trusted local configuration into the current shell and pull the image:

```bash
set -a; . ./domain.properties; set +a
podman pull "$WLS_IMAGE"
```

Create and initialize the volumes. The helper containers use the image's root user only for volume ownership setup; WebLogic itself runs as `oracle` with capabilities dropped. No host directory containing certificates is mounted.

```bash
for v in admin-data ms1-data ms2-data export credentials; do
  podman volume create "$DOMAIN_NAME-$v" >/dev/null || exit 1
  podman run --rm --network none --user 0 \
    -v "$DOMAIN_NAME-$v:/data" --entrypoint /bin/bash "$WLS_IMAGE" \
    -ec 'chown oracle:$(id -gn oracle) /data; chmod 700 /data' || exit 1
done
```

Import the five secret files by streaming them into the credentials volume (not a host bind mount):

```bash
set -o pipefail
tar -C secrets -cf - identity.jks trust.jks wls_admin keystore_password app_env | \
  podman run --rm -i --network none --user 0 \
    -v "$DOMAIN_NAME-credentials:/data" --entrypoint /bin/bash "$WLS_IMAGE" \
    -ec 'umask 077; tar -xf - -C /data; chown oracle:$(id -gn oracle) /data/*; chmod 600 /data/*'
```

Stop if either command fails. Podman manages SELinux labels for named volumes; the only host bind mount is the read-only WLST code with a shared SELinux label. Do not disable labeling. The credentials volume holds private keys and passwords at rest: it is not encrypted by Podman. Protect the host storage with approved disk encryption and access controls. Each server mounts this volume read-only; the shared identity/private key is accessible to all three servers by design. Do not use this shared identity model if policy requires unique server keys.

## 5. Start WebLogic

```bash
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" up -d
```

The Admin Server creates the secured domain, packs its managed template and starts. Managed Servers wait for the template and verified Admin TLS readiness, register with the Admin Server using WLST, then start using SSL Node Manager. Allow time for first boot. See logs below if readiness fails.

```bash
podman ps --filter "name=$DOMAIN_NAME"
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" logs admin
```

Remote Console: `https://<certificate-covered-host>:7001/rconsole` (replace port if configured). Applications: HTTPS on 8001 and 8002 by default. Use a client hostname resolving to the published address that matches the certificate, and trust the issuing CA. Do not bypass hostname/certificate verification. If only loopback is bound, access is local or via an approved tunnel.

## 6. Daily commands

Run from the extracted folder; in a new shell first run `set -a; . ./domain.properties; set +a`.

```bash
# Status
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" ps
# Stop one server
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" stop ms1
# Start it again
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" up -d ms1
# Logs
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" logs ms1
# Stop/remove containers and network (external volumes remain)
podman-compose -f podman-compose.yml --env-file domain.properties -p "$DOMAIN_NAME" down
```

You can start/stop managed servers in Remote Console while their Node Manager containers remain running. Never delete a data or credentials volume unless intentionally decommissioning the domain. Back up all volumes securely and consistently while stopped, including the sensitive packed template. Certificate rotation: stop the domain, update local JKS files, repeat the import command, and restart. Password changes also require updating WebLogic configuration; replacing the file alone is not sufficient.

## Storage layout

| Named volume (prefix: DOMAIN_NAME-) | Container path | Access |
|---|---|---|
| admin-data | /u01/oracle/user_projects | Admin only, RW |
| ms1-data | /u01/oracle/user_projects | MS1 only, RW |
| ms2-data | /u01/oracle/user_projects | MS2 only, RW |
| credentials | /run/secrets | All three, RO |
| export | /export | Admin RW, managed RO |

Inspect with `podman volume ls` or `podman volume inspect "$DOMAIN_NAME-credentials"`. Do not print secret contents. Boot credentials, Node Manager settings and extracted CA PEM are prepared in container tmpfs.

## Additional domains and servers

For another domain, extract into another directory and choose unique domain name, DNS names and published ports. Repeat setup. For a third Managed Server, duplicate the `ms2` service in the Compose file, replace its service name, host/name/port/memory variable references and data volume, declare and initialize the new external data volume, and add corresponding properties. Include its hostname in the identity certificate. The shared WLST script registers the new server. This minimal version does not include a dynamic add/remove launcher or multi-host orchestration; remove server definitions through WebLogic Remote Console after stopping the server, then remove its Compose service. Do not delete persisted data automatically.

## Validation and troubleshooting

Offline YAML parsing, embedded Bash syntax and WLST Python syntax were checked. Actual Podman Compose interpolation, Oracle image execution, WLST MBeans, Node Manager startup, JKS compatibility with your Oracle Linux crypto/FIPS policy, and Remote Console operation still need a live test. No security policy is weakened to work around errors. Check `podman logs <container-name>`, `podman inspect <container-name>` and approved SELinux audit logs for failures. Confirm hostnames match certificate SANs, JKS passwords and alias are correct, ports are free and the image's Oracle runtime user exists. If the image rejects JKS under a mandated crypto policy, consult your security team; do not disable the policy.
