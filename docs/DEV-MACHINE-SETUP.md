# Setting up a second machine

This gets a working Sure development environment on a new computer, so features
can be built and reviewed there and deployed from wherever the real instance lives.

The development machine gets **its own empty database**. Production data is not
copied, because the live database stores bank-sync tokens unencrypted
(`ActiveRecord::Encryption` is not configured) and those should exist in exactly
one place.

## What actually has to move

| Thing | How it travels |
|---|---|
| Application code | git — `github.com/hosamawad/sure-money`, branch `rocket-layer` |
| Secrets (`.env`) | **not** git. The bootstrap script generates fresh dev secrets. |
| Database | not copied. `bin/dev-bootstrap` creates an empty one. |
| Docker images | rebuilt locally from the `Dockerfile`. |
| `compose.yml` | gitignored. Seeded from the tracked `compose.dev.yml`. |

> **Don't start from `compose.example.yml`.** That upstream file pulls
> `ghcr.io/we-promise/sure:stable`, a prebuilt image that does not contain this
> fork's code — the app would come up looking fine while running none of your
> work. `compose.dev.yml` builds from the local `Dockerfile` instead, and
> `bin/dev-bootstrap` uses it automatically.

Nothing else is machine-specific. The one host path that used to be hardcoded
(the backup directory) now reads `BACKUP_DIR` from `.env`.

## First-time setup

**1. Install prerequisites**

```bash
xcode-select --install
```

Then install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and start it.

**2. Give the machine a GitHub identity**

Each machine needs its own SSH key. Generate one:

```bash
ssh-keygen -t ed25519 -C "hosamsjsu@gmail.com" -f ~/.ssh/id_ed25519 -N ""
```

Print the public half and add it at <https://github.com/settings/keys>:

```bash
cat ~/.ssh/id_ed25519.pub
```

Confirm it worked — this should greet you by username:

```bash
ssh -T git@github.com
```

**3. Clone and start**

```bash
git clone git@github.com:hosamawad/sure-money.git ~/sure
cd ~/sure
git checkout rocket-layer
bin/dev-bootstrap
```

The bootstrap generates `.env` with a fresh `SECRET_KEY_BASE` and database
password, builds the images, creates the schema, and starts the stack at
<http://localhost:3000>. Sign up there to create your local account.

## Daily use

```bash
docker compose logs -f web                # tail the app
docker compose exec web bin/rails console # rails console
bin/dev-bootstrap --reset                 # wipe the dev database, start fresh
```

**Code changes require a rebuild.** The containers do not bind-mount source, so
editing a file on the host has no effect until the image is rebuilt:

```bash
docker compose build web worker
docker compose up -d --force-recreate web worker
```

Rebuild both. `web` and `worker` are separate images, and a stale `worker` will
keep running old background-job code while `web` looks correct.

## Moving a feature between machines

```bash
git checkout -b feat/my-change     # branch
# ... work, rebuild, verify ...
git push -u origin feat/my-change
```

Then on the machine running the real instance:

```bash
git fetch && git checkout rocket-layer
git merge feat/my-change
docker compose build web worker
docker compose up -d --force-recreate web worker
```

## Optional: local AI categorisation

Transaction auto-categorisation runs against a local Ollama, so it costs nothing
and no financial data leaves the machine. Install Ollama, pull a model, then
uncomment the `LLM_*` / `OPENAI_*` block in `.env` and recreate the containers.
Leaving it commented out disables AI features cleanly; nothing else depends on them.

## If the dev machine ever does need real data

Don't copy the live database as-is. Take a backup, load it, then clear the sync
credentials and re-link the accounts on that machine.

This instance syncs through SimpleFIN, so that is the credential that matters:

```sql
UPDATE simplefin_items SET access_url = NULL;
```

The fork ships **21** provider tables (`plaid_items`, `akahu_items`, `mercury_items`,
`coinbase_items`, …). Only the ones actually in use hold anything, but list them
before assuming — a provider connected later will store its own token:

```sql
SELECT table_name, column_name
FROM information_schema.columns
WHERE table_schema = 'public'
  AND (column_name LIKE '%token%' OR column_name LIKE '%access_url%'
       OR column_name LIKE '%secret%' OR column_name LIKE '%credential%')
ORDER BY 1, 2;
```

Clear every column that comes back and holds a live value.
