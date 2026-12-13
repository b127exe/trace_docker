# Trace ERP — Deployment Guide (Development & Production)

End-to-end, copy-paste instructions to set up **Trace ERP** on a fresh machine, a new dev box, or a
hosting server. Every command below was executed and verified on the reference machine.

> **Rules first:** read **[`../traceerp/AGENTS.md`](../traceerp/AGENTS.md)** before you start — it defines
> the brand names (`trace` / Trace ERP), the git remotes (only `pers:` forks, never `frappe/*`), the
> docker workflow (image `trace:develop`, compose project `trace`), and credential policies used here.

## Architecture at a glance

| Piece | Value |
|---|---|
| Source repo | `traceerp` (branch `develop`) — ERPNext fork, all branding lives here |
| Deployment repo | `trace_docker` (branch `main`) — images, compose, dev container |
| Runtime image | `trace:develop` (apps baked in, built from `images/custom/Containerfile.erpnext-local`) |
| Dev image | `trace-dev:develop` (= `trace:develop` + build toolchain, from `images/custom/Containerfile.dev`) |
| Frappe framework | `https://github.com/b127exe/trace.git`, branch `develop` (public HTTPS clone) |
| Dev site | `trace.localhost` at `http://localhost:8000`, `developer_mode=1` |
| Prod site | `trace` at `http://<host>:8080` (host header `trace`) |
| Login | `Administrator` / `admin` |
| MariaDB root password | `123` (dev compose and prod default `DB_PASSWORD`) |

## Prerequisites (any machine)

- **Docker** + **Docker Compose v2** (Docker Desktop on Windows/macOS; give Docker ≥ 4 GB RAM)
- **git**
- An **SSH key** registered on your GitHub account, with this alias in `~/.ssh/config`:

  ```
  Host pers
    Hostname github.com
    User git
    IdentityFile ~/.ssh/personal_key
    IdentitiesOnly yes
  ```

  The key is passphrase-protected: load it once per boot
  (`eval $(ssh-agent) && ssh-add ~/.ssh/personal_key`) or keep an agent running.
- **Windows + WSL:** Docker Desktop → *Settings → Resources → WSL Integration* → enable your distro,
  otherwise `docker` will not work inside WSL.

### Clone (layout from AGENTS.md)

```sh
mkdir -p ~/Documents/Personal/workspace && cd ~/Documents/Personal/workspace
git clone pers:b127exe/traceerp.git
git clone pers:b127exe/trace_docker.git
```

---

# Part A — Development setup (live editing)

## A1. Snapshot the source into the image context

`apps.json` installs ERPNext from a **local path inside the image build**, so the source is rsync'd
into `local-apps/erpnext` first (rule: keep the working tree clean before a snapshot — AGENTS.md).

```sh
cd ~/Documents/Personal/workspace/trace_docker
mkdir -p local-apps/erpnext
# first time only: init a repo on the `develop` branch (apps.json clones --branch develop!)
[ -d local-apps/erpnext/.git ] || git -C local-apps/erpnext init -q -b develop
rsync -a --exclude='.git' ../traceerp/ local-apps/erpnext/
git -C local-apps/erpnext add -A
git -C local-apps/erpnext -c user.email=docker@local -c user.name=docker commit -qm sync || true
```

> ⚠️ **Pitfall:** if `local-apps/erpnext` has no `develop` branch, the image build fails with
> `Could not find remote branch develop to clone`.

## A2. Build the images

```sh
cd ~/Documents/Personal/workspace/trace_docker
docker build --build-arg=FRAPPE_BRANCH=develop \
  --build-arg=FRAPPE_PATH=https://github.com/b127exe/trace.git \
  --secret=id=apps_json,src=apps.json \
  --tag=trace:develop --file=images/custom/Containerfile.erpnext-local .
docker build --tag=trace-dev:develop --file=images/custom/Containerfile.dev .
```

First build takes ~15–30 min (frappe clone + pip + yarn); later builds hit the layer cache.

## A3. Dev container

```sh
cp -R devcontainer-example .devcontainer
```

Edit `.devcontainer/docker-compose.yml` — the `frappe` service must become:

```yaml
  frappe:
    image: docker.io/trace-dev:develop
    command: sleep infinity
    environment:
      - SHELL=/bin/bash
      - FRAPPE_BIND_ADDR=0.0.0.0
    volumes:
      - ..:/workspace:cached
      - ../../traceerp:/workspace/development/frappe-bench/apps/erpnext:cached
    ports:
      - "127.0.0.1:8000:8000"
      - "127.0.0.1:9000:9000"
    working_dir: /workspace/development
```

- The **bind mount** makes `apps/erpnext` a live view of your `traceerp` checkout — edit Python/JS,
  save, refresh the browser (never replace it with a symlink — node/vite break on symlinks, AGENTS.md).
- Container name becomes `devcontainer-frappe-1` (project dir `.devcontainer`), which `dev.sh` expects.

## A4. Bench + site (first run)

```sh
cd ~/Documents/Personal/workspace/trace_docker
docker compose -f .devcontainer/docker-compose.yml up -d

# bench + framework (inside the container)
docker exec -w /workspace/development devcontainer-frappe-1 bash -c '
  bench init --skip-redis-config-generation \
    --frappe-branch develop \
    --frappe-path https://github.com/b127exe/trace.git frappe-bench
  cd frappe-bench
  bench set-config -g db_host mariadb
  bench set-config -g redis_cache redis://redis-cache:6379
  bench set-config -g redis_queue redis://redis-queue:6379
  bench set-config -g redis_socketio redis://redis-queue:6379
'

# register + install erpnext (WITH its dependencies — --no-deps breaks on `unidecode`)
docker exec -w /workspace/development/frappe-bench devcontainer-frappe-1 bash -c '
  grep -qx erpnext sites/apps.txt || printf "\n%s\n" erpnext >> sites/apps.txt
  ./env/bin/pip install -e apps/erpnext
  (cd apps/erpnext && yarn install)
  bench new-site trace.localhost --db-root-password 123 --admin-password admin --install-app erpnext
  bench use trace.localhost
  echo trace.localhost > sites/currentsite.txt
  bench --site trace.localhost set-config developer_mode 1
  bench --site trace.localhost clear-cache
  bench build
'
```

Open **http://localhost:8000** → `Administrator` / `admin`.

## A5. Daily commands

From `trace_docker/`:

| Command | What it does |
|---|---|
| `./dev.sh start` | compose up + start bench (web 8000, socketio 9000) |
| `./dev.sh stop` | stop containers, **data preserved** |
| `./dev.sh restart` | stop + start |
| `./dev.sh status` | container status |
| `./dev.sh shell` | shell inside the dev container |
| `./dev.sh build` | `bench build` (rebuild JS/CSS assets) |
| `./dev.sh migrate` | `bench --site trace.localhost migrate` + clear-cache (after doctype/JSON changes) |
| `./dev.sh logs` | follow `bench-start.log` |

Workflow: edit files in `traceerp/` → Python auto-reloads, `watch` (vite) rebuilds assets → refresh.

---

# Part B — Production setup

## B1. Snapshot + build the runtime image

Same as **A1** (rsync latest `traceerp` into `local-apps/erpnext`) and **A2** (first `docker build`
only — `trace:develop` is the production image; `trace-dev` is dev-only).

## B2. Generate `compose.custom.yaml`

`compose.custom.yaml` is a **local-only file** (gitignored) — regenerate it any time with this
verified command (merges base compose + MariaDB + Redis, pins your image, disables pulls, sets the
site host header):

```sh
cd ~/Documents/Personal/workspace/trace_docker
CUSTOM_IMAGE=trace CUSTOM_TAG=develop PULL_POLICY=never FRAPPE_SITE_NAME_HEADER=trace \
  docker compose -f compose.yaml \
                 -f overrides/compose.mariadb.yaml \
                 -f overrides/compose.redis.yaml \
                 config > compose.custom.yaml
docker compose -f compose.custom.yaml config --quiet   # sanity check
```

Resulting services: `configurator`, `backend`, `frontend` (nginx, port 8080), `websocket`,
`queue-long`, `queue-short`, `scheduler`, `db` (MariaDB), `redis-cache`, `redis-queue`.

## B3. Start the stack

```sh
docker compose -p trace -f compose.custom.yaml up -d
docker compose -p trace -f compose.custom.yaml ps
```

Containers/volumes are prefixed `trace-` / `trace_` (compose project `trace` — AGENTS.md).

## B4. Create the site (once)

```sh
docker compose -p trace -f compose.custom.yaml run --rm backend \
  bench new-site trace --mariadb-root-password 123 --admin-password admin --install-app erpnext
```

The `configurator` service has already written `db_host` / redis URLs into `common_site_config.json`.
Optionally enable dev features on staging: `... run --rm backend bench --site trace set-config developer_mode 1`.

## B5. Access & credentials

- URL: `http://<server>:8080` — nginx resolves the site from the **Host header `trace`**
  (`FRAPPE_SITE_NAME_HEADER=trace`). For a real domain later, either point DNS/a reverse proxy with
  `Host: trace`, or regenerate `compose.custom.yaml` with `FRAPPE_SITE_NAME_HEADER=<your-domain>`
  (see `overrides/compose.custom-domain.yaml`).
- Login: `Administrator` / `admin` — **never reuse these credentials outside local Docker** (AGENTS.md).

## B6. Day-2 operations

```sh
docker compose -p trace -f compose.custom.yaml logs -f backend   # logs
docker compose -p trace -f compose.custom.yaml down              # stop (data kept!)
# full wipe including data: add --volumes  (site must then be recreated, see B4)
```

Updating the app after code changes: redo **B1** (rsync + rebuild `trace:develop`) → `up -d` recreates
containers with the new image.

---

# Part C — Branding (logo & name)

All branding is **in the source**, so any machine that clones the repos gets it:

- **Name "Trace ERP"**: `traceerp/erpnext/hooks.py` (`app_title`, email footer, `website.favicon`,
  `add_to_apps_screen`), footer templates, onboarding/workspace JSONs, plus
  `System Settings.app_name` **in the database** (set once per site —
  `bench --site <site> execute frappe.db.set_value --kwargs '{"dt":"System Settings","dn":"System Settings","field":"app_name","val":"Trace ERP"}'`).
- **Logo files**: `traceerp/erpnext/public/images/` → `erpnext-logo.svg` (login/desk),
  `erpnext-favicon.svg` (tab), `erpnext-logo.png` / `erpnext-logo-blue.png`.
  Alternatively upload via UI: **Settings → Navbar Settings → App Logo** (stored per-site in the DB).
- Logo URLs carry a cache-bust tag (`?v=<content-hash>`). After replacing a logo file, bump the tag
  and run `./dev.sh build` — otherwise browsers serve the old image for up to **12 hours**
  (`Cache-Control: max-age=43200`); tab favicons are cached even more aggressively.

# Part D — Troubleshooting

| Symptom | Fix |
|---|---|
| 500 after restart: `Access denied for user '_…'@'172.18.x.x'` | The site's DB user was pinned to the old container IP. Grant it for any IP: `docker exec -i devcontainer-mariadb-1 mariadb -uroot -p123 -e "CREATE USER IF NOT EXISTS '<db_name>'@'%' IDENTIFIED BY '<db_password>'; GRANT ALL ON \`<db_name>\`.* TO '<db_name>'@'%'; FLUSH PRIVILEGES;"` (values from `sites/trace.localhost/site_config.json`) |
| 500 after `down -v` (volumes wiped) | The DB is gone but site files survive → delete `sites/trace.localhost` and re-run the `bench new-site …` block from **A4** (re-apply the `%` grant and `app_name` after) |
| `docker` not found in WSL | Docker Desktop → Settings → Resources → WSL Integration → enable distro |
| `Permission denied (publickey)` on clone | `eval $(ssh-agent) && ssh-add ~/.ssh/personal_key` (passphrase once per boot) |
| Logo looks old after change | Bump `?v=` tag on logo URLs + `./dev.sh build` + hard refresh (Ctrl+F5); favicon may need a tab restart |
| Port already allocated | Change the host side in `.devcontainer/docker-compose.yml` (`127.0.0.1:8100:8000` etc.) |
| Image build fails: `Could not find remote branch develop` | `git -C local-apps/erpnext branch -M develop` (see A1) |

# Related documents

- **[`../traceerp/AGENTS.md`](../traceerp/AGENTS.md)** — repository rules: brand names, git remotes,
  docker workflow, code conventions. Read before contributing.
- [`../traceerp/README.md`](../traceerp/README.md) — product overview.
- [`README.md`](README.md) — this repository's structure and demo setup.
- Upstream docs in [`docs/`](docs/) (frappe_docker lineage) for advanced overrides (SSL, proxies,
  multi-bench, backups).
