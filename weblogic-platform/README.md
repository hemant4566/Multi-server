# WebLogic 15.1.1 Platform on Docker: many domains, any number of managed servers

- **Many domains per machine:** for example, 10 domains on one physical server, each with its own
  Admin Server.
- **Any number of managed servers per domain (1–29):** each has a **custom name**, and you can add or
  remove servers while the domain runs.
- **Single machine or several machines:** single-machine mode works on Docker Desktop (Windows/macOS)
  too; multi-machine mode needs Linux with host networking.
- **Same security as before:** secured production mode, SSL/TLS everywhere, secrets passed as Docker
  secrets (never in a volume, image or `docker inspect`), boot login and Node Manager settings in RAM only.
- **Console start/stop:** every managed server runs under Node Manager, so you can stop and start it
  from the console. The browser console is at `https://<admin>:<ADMIN_PORT>/rconsole`.

```
/opt/wls/                       one folder per domain, same files in each
  orders/   domain.properties   secrets/   servers/*.env   export/
  billing/  domain.properties   secrets/   servers/*.env   export/
```

---

## Commands (run inside a domain's folder)

| What | Command |
|---|---|
| Prepare the domain (once) | `docker compose --env-file domain.properties run --rm init` |
| Add a managed server | `docker compose --env-file domain.properties run --rm add-server <name> [<machine-dns-name>]` |
| Start / create the Admin Server | `docker compose --env-file domain.properties up -d --wait admin` |
| Start a managed server | `docker compose --env-file domain.properties --env-file servers/<name>.env up -d --wait ms` |
| Stop a managed server (container) | `docker compose --env-file domain.properties --env-file servers/<name>.env stop ms` |
| Remove a managed server from the domain | `docker compose --env-file domain.properties --env-file servers/<name>.env run --rm remove-server` |
| Status of all domains / one domain | `docker ps --filter label=wls.domain` / `docker ps --filter label=wls.domain=orders` |

`<machine-dns-name>` is only needed in **multi** mode: it's the machine the server runs on.

---

## How it works

- **The domain starts empty.** The admin's first start creates it with just the Admin Server, an empty
  cluster and the browser console. It also writes `export/managed-domain.jar`, a managed-server copy
  of the domain made with Oracle's `pack` tool.
- **Managed servers register themselves.** On its first start, a managed server unpacks that copy,
  waits for the admin, and **adds itself to the domain** through WLST: its server definition, SSL
  settings, machine/Node Manager entry and cluster membership. It then starts through Node Manager.
  Later starts skip the registration.
- **Port block per domain (`DOMAIN_SLOT`).** Every domain gets the ports `20000 + 100 × slot` …
  `+99`. `init` and `add-server` calculate them, so you never pick ports by hand:

  | Port | Value | Example, slot 1 |
  |---|---|---|
  | Admin console / administration port | block + 2 | 20102 |
  | Admin SSL listen port (internal) | block + 3 | 20103 |
  | Managed server *i*: application port (HTTPS) | block + 10 + *i* | 20111, 20112, … |
  | Managed server *i*: administration port | block + 40 + *i* | 20141, … |
  | Managed server *i*: Node Manager | block + 70 + *i* | 20171, … |

  Give every domain its **own slot** (1–99). Then any number of domains can share a machine without
  port clashes, which was tested with two domains on each of two machines.
- **One Docker Compose project per server.** For example `orders-admin` or `orders-node-1`, each
  with its own volume. Containers are named `<domain>-admin` and `<domain>-<server>`, and labelled
  `wls.domain=<domain>`.
- **Two modes**, chosen in `domain.properties`:
  - **`MODE=single`:** all servers of the domain on this machine. Each domain gets its own private
    Docker network (`<domain>-net`), so domains can't see each other. The admin console is published
    on `127.0.0.1` only, and application ports on all interfaces.
  - **`MODE=multi`:** servers spread over **Linux** machines using host networking. Each server
    listens on its machine's DNS name.

---

## Setup

### Prerequisites (every machine)

1. **Docker:** Docker Engine with the Compose plugin **v2.23 or newer**, or Docker Desktop for single mode.
2. **Oracle image:** sign in at https://container-registry.oracle.com, accept the license under
   **Middleware → weblogic**, then create an **Auth Token** (your email → Auth Token). Then:
   ```bash
   docker login container-registry.oracle.com      # user = Oracle email, password = the Auth Token
   docker pull container-registry.oracle.com/middleware/weblogic:15.1.1.0-generic-jdk21-ol9
   ```
3. **Multi mode only:**
   - **DNS:** every machine resolves every machine's DNS name, and **reverse** DNS returns the same
     names.
   - **Firewall:** the ports of each domain's block are open between the machines (see the Ports
     table below).

### Step 1: Create the domain folder

Unzip this project into one folder per domain, for example `/opt/wls/orders`. Then:
```bash
cp domain.properties.example domain.properties
mkdir -p secrets && cp secrets.example/* secrets/
```

### Step 2: Edit `domain.properties`

| Setting | Meaning |
|---|---|
| `DOMAIN_NAME` | Lowercase letters, digits, hyphens (e.g. `orders`). Also used in container and host names. |
| `CLUSTER_NAME` | Cluster of the domain's managed servers |
| `DOMAIN_SLOT` | 1–99, **different for every domain** that can share a machine |
| `MODE` | `single` or `multi` |
| `ADMIN_HOST` | **multi only:** DNS name of the machine that runs the Admin Server |
| `ADMIN_MEM_ARGS`, `ADMIN_MEM_LIMIT` | Admin Java memory and container memory limit (keep the limit ~0.5 GB above `-Xmx`) |

### Step 3: Edit the secrets in `secrets/`

| File | Contents |
|---|---|
| `admin.properties` | `username=` / `password=` of this domain's administrator (8+ characters with a digit or special character, no spaces or quotes) |
| `keystore_password` | Password of the private keys (certificates) |
| `app.env` | Your application environment variables, `KEY=VALUE` per line |

**Linux:** `chmod 644 secrets/*` so the container user can read them.

### Step 4: Run `init`

```bash
docker compose --env-file domain.properties run --rm init
```
- **Checks your settings** and appends a generated block to `domain.properties` with the domain's
  ports and network.
- **If you have no certificates yet,** creates a **test CA** for this domain (`secrets/ca.p12`,
  `secrets/trust.p12`) and the admin's certificate (`secrets/identity-admin.p12`).
  - For production, put your own files there **before** `init`. See [Certificates](#certificates).
- **Re-run `init`** whenever you change `domain.properties`.

### Step 5: Add managed servers

```bash
docker compose --env-file domain.properties run --rm add-server node-1                      # single mode
docker compose --env-file domain.properties run --rm add-server node-1 wls-host2.example.com # multi mode
```
- **Server file:** writes `servers/node-1.env` with the server's name, index and ports. Edit
  `MS_MEM_ARGS` / `MS_MEM_LIMIT` there for that server's memory.
- **Certificate:** with the test CA, also issues `secrets/identity-node-1.p12`.

### Step 6: Start

```bash
docker compose --env-file domain.properties up -d --wait admin
docker compose --env-file domain.properties --env-file servers/node-1.env up -d --wait ms
docker compose --env-file domain.properties --env-file servers/node-2.env up -d --wait ms
```

- **Multi mode,** on the machines that run managed servers: copy the domain folder from the admin's
  machine (`docker-compose.yml`, `domain.properties`, `secrets/`, `servers/<name>.env` and
  `export/managed-domain.jar`), then run that server's command there:
  ```bash
  scp -r /opt/wls/orders  wls-host2.example.com:/opt/wls/      # once, and again for new servers
  ```
  `export/managed-domain.jar` is **secret**: it holds the domain's encryption key. Copy it only with
  `scp`.
- **Start order doesn't matter.** A managed server waits for its admin ("Waiting for the Admin
  Server…").

### Step 7: Check

- **Containers:** `docker ps --filter label=wls.domain=<domain>` shows all of them `(healthy)`.
- **Console:**
  - single mode: `https://127.0.0.1:<ADMIN_PORT>/rconsole`
  - multi mode: `https://<ADMIN_HOST>:<ADMIN_PORT>/rconsole`
  - Log in with `secrets/admin.properties`.
- **Applications:** `https://<host>:<MS_PORT>` (404 until you deploy an app).

---

## Ports and firewall (multi mode)

Per domain with slot *s* (block *B* = 20000 + 100 × *s*):

| Port | Open to | Why |
|---|---|---|
| B+2 on the admin's machine | the domain's managed-server machines, admins | registration, management, console |
| B+40+i, B+70+i on server *i*'s machine | the admin's machine | admin manages server *i*; Node Manager (console start/stop) |
| B+10+i on server *i*'s machine | other servers of the cluster, load balancer / clients | cluster traffic, applications |

---

## Start and stop from the console

The console is the WebLogic Remote Console, either in the browser (`/rconsole`) or the desktop app.
Servers are listed under **Environment → Servers**, with **Start** and **Shutdown** on the server-control
page.

| You do | What happens (tested) |
|---|---|
| **Shutdown** in the console | The server stops. Its container **keeps running** and shows `unhealthy` after ~45 s. Other servers aren't affected, including other domains on the same machine. |
| **Start** in the console | Node Manager starts it with its memory and `app.env` settings, and it rejoins the cluster. |
| The server crashes | Node Manager restarts it automatically. |
| `… stop ms` / `… up -d --wait ms` | Clean shutdown / start. After a container start, the server is started again even if it had been stopped in the console. |

The same actions are available by script, through the API the console uses:
```bash
curl -sk -u USER:PASS -X POST -H 'X-Requested-By: me' -H 'Content-Type: application/json' -d '{}' \
  https://<admin>:<ADMIN_PORT>/management/weblogic/latest/domainRuntime/serverLifeCycleRuntimes/<server>/shutdown
```
Use `/start` in place of `/shutdown` to start the server again.

---

## Adding and removing servers later

- **Add** a server to a running domain: run Steps 5 and 6 for it. It registers itself and joins the
  cluster, with no restart of the other servers (tested).
- **Remove** a server:
  ```bash
  docker compose --env-file domain.properties --env-file servers/node-3.env run --rm remove-server   # stops it, deletes it from the domain
  docker compose --env-file domain.properties --env-file servers/node-3.env down -v                  # removes its container and volume
  rm servers/node-3.env secrets/identity-node-3.p12
  ```
  The index (and so the ports) of a removed server is reused by the next `add-server`.

## Changing things later

| Change | What to do |
|---|---|
| A server's memory (`servers/<name>.env`), `app.env`, certificates | Edit the file, then `… up -d --wait --force-recreate ms` (or `admin`) for the affected servers. A plain `up` doesn't notice changed secret files. |
| Admin password | Change it in WebLogic first (console: Security Realms → myrealm → Users), then update `secrets/admin.properties` everywhere and `--force-recreate` the admin and all servers. |
| `DOMAIN_NAME`, `DOMAIN_SLOT`, `MODE`, `ADMIN_HOST`, a server's host | They're fixed when the domain or the server is created. Recreate the domain: run `down -v` for the admin and every server (**deletes the domain**), delete `export/managed-domain.jar`, re-run `init`, then start again. |

---

## Certificates

Each server presents its own certificate, `secrets/identity-<name>.p12` (the admin's is
`secrets/identity-admin.p12`). All of them use alias `wls-identity` and the password in
`keystore_password`. `secrets/trust.p12` contains the CA certificate(s) **without a password**.

**Test:** `init` creates a test CA **per domain**, and `add-server` issues each server's certificate
from it. Because the CAs differ, one domain doesn't trust another domain's certificates (tested).

**Production:** before `init`, put your CA certificate in `trust.p12` and an `identity-<name>.p12` per
server (and `identity-admin.p12`). Each certificate must contain that server's host name:
- single mode: `<domain>-<name>` and `<domain>-<name>.<domain>-net` (admin: `<domain>-admin`, …);
- multi mode: the machine's DNS name.

Commands:
```bash
openssl pkcs12 -export -inkey server.key -in server.crt -certfile ca.crt -name wls-identity -out secrets/identity-node-1.p12
keytool -J-Dkeystore.pkcs12.certProtectionAlgorithm=NONE -J-Dkeystore.pkcs12.macAlgorithm=NONE -importcert -noprompt -alias ca -file ca.crt -keystore secrets/trust.p12 -storetype PKCS12 -storepass changeit
```

## Memory and sizing

- **Per process, roughly:** admin `-Xmx1g` ≈ 1.5 GB, managed server `-Xmx2g` ≈ 2.5 GB, Node Manager
  ≈ 150 MB.
- **Example:** 10 domains × (1 admin + 2 managed servers) ≈ 65 GB across your machines.
- **Limits:** every container gets a memory limit (`ADMIN_MEM_LIMIT`, `MS_MEM_LIMIT`), so one domain
  can't starve the others.

## Security notes

- **Docker secrets:** `secrets/*` and `export/managed-domain.jar` are mounted **read-only** as Docker
  secrets. They're not in any volume, image or `docker inspect`.
- **Admin login:** copied into RAM (`/run/wls`) at every start, where WebLogic encrypts it.
- **Node Manager:** its settings are also in RAM, with passphrases encrypted (`{AES256}`). It listens
  with SSL only and accepts only the domain's admin login.
- **Domain volumes:** they contain only WebLogic's encrypted or hashed values. This was tested: no
  plaintext passwords.
- **Domain isolation:** per-domain admin login (another domain's login gets 401), per-domain CA, and
  in single mode a per-domain network (another domain's servers can't even be resolved).
- **Keep private:** keep `secrets/`, `servers/` and `export/` private; they're in `.gitignore`.

## What was tested (2026-11-27, Docker Desktop on Windows, image 15.1.1.0-generic-jdk21-ol9)

**Single mode, 3 domains side by side** (alpha: slot 1, 3 servers; beta: slot 2, 1 server; gamma:
slot 3, 2 servers). These all worked:
- The commands above, and self-registration.
- Adding a 3rd server to a **running** domain (cluster 2 → 3).
- Isolation: clusters, logins, networks and CAs.
- From the console: stop, then start.
- Crash recovery, and `docker stop`/`start`.
- `remove-server` (cluster 3 → 2).
- Secrets: none in volumes, `docker inspect` or command lines.

**Multi mode, simulated:** 2 domains (delta: slot 4, epsilon: slot 5) across 2 "machines", with
**both domains' servers on each machine** sharing one network, as host networking would. Every
server bound its ports with no clashes, and both clusters spanned the machines. Stopping one domain's
server from the console didn't affect the other domain on the same machine.

**Not tested:**
- **Real Linux servers with host networking:** check DNS, reverse DNS and the firewall there.
- **Browser clicks:** the console was tested through the REST API it uses, and its sign-in page loads.

## Expected log messages (not errors)

- `SEVERE … getServerTemplateStagingMode` / `WARNING … TargetingModel` during pack and unpack: Oracle
  tool noise.
- `start request for <name>: HTTP 400` followed by `HTTP 200`: the admin needs a few seconds after a
  container restart. The container retries.
- `BEA-000123 Conflict start` right after a server **crashed**: clears by itself.
- `BEA-101418 … GOAWAY frame failed`: an HTTP/2 client closed its connection. Harmless.
- `BEA-091033` (secure-mode advice), `BEA-090960` / `BEA-090924` (managed servers at startup).
- Right after a restart, the admin can list a server twice in the cluster for ~20 seconds.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `ERROR: ADMIN_PORT missing` | Run `init` first. |
| `ERROR: add --env-file servers/<name>.env` | The `ms` command needs the server's file (create it with `add-server`). |
| `secret … file not found` | A file is missing: `secrets/identity-<name>.p12`, `secrets/trust.p12` or `export/managed-domain.jar` (multi mode: copy it from the admin's machine). |
| Server stuck at "Waiting for the Admin Server" | The admin isn't running or not reachable (multi mode: DNS / firewall for port B+2). |
| `BEA-090504` hostname verification | The certificate is missing the host name that reverse DNS returns. |
| `BEA-150018` (independence mode) | TLS to the admin failed. Check that `trust.p12` matches the certificates, then `--force-recreate` the server. |
| Console Start fails / `BEA-300048` | The admin can't reach that server's Node Manager (port B+70+i). Check that the container is running and the firewall. |
| `port is already allocated` / address in use | Two domains share a `DOMAIN_SLOT` on the same machine. Give each domain its own slot. |
| `docker login` / `pull` unauthorized | Use the Auth Token, and accept the license on the registry page. |
