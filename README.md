# bb-docker

A self-hosted [bb](https://github.com/get-bb/bb) server in one container, with:

- **Agents:** Codex and Claude Code, updatable from bb
- **Rust:** any channel, with clippy, rustfmt, rust-src and rust-analyzer, plus a C toolchain, CMake and OpenSSL headers
- **Git:** git, git-lfs, GitHub CLI and SSH

bb has no official image; this one installs the published npm packages on Debian.

## Start

Needs Docker 25 or newer with Compose 2.24 or newer.

```bash
cp .env.example .env        # optional settings
docker compose pull
docker compose up -d --wait
docker compose exec bb bb access pair --url http://localhost:38886
```

To build the image yourself instead, skip `pull` and use
`docker compose up -d --build --wait`.

The first start downloads the agents and Rust, which takes a minute or two and
needs internet access; `--wait` returns when bb is ready, and
`docker compose logs -f` shows progress. If a download
fails, bb starts without that tool and tries again on the next start.

Open the printed link to sign your browser in. It works once, for 10 minutes; run
the command again for each new device. Use the address you actually open bb at
in `--url`.

## Log the agents in

```bash
docker compose exec bb claude                       # then /login
docker compose exec bb codex login --device-auth
docker compose exec bb gh auth login                # GitHub, also used by git push
```

Logins are kept in the `home` volume. For Claude Code and GitHub you can set
tokens in `.env` instead (`claude setup-token` creates the Claude one). For a
Codex API key: `printenv OPENAI_API_KEY | docker compose exec -T bb codex login --with-api-key`.

## Add a repository

```bash
docker compose exec bb gh repo clone owner/repo     # goes to /projects/repo
```

Then add `/projects/repo` as a project in bb.

## Reaching it from other devices

By default the port is published on `127.0.0.1` only. bb can run any command and
holds your agent and GitHub credentials, so treat access to it like SSH access.

- **LAN or VPN:** set `BB_BIND=0.0.0.0` in `.env`. Traffic is plain HTTP.
- **Domain name:** put an HTTPS reverse proxy (with WebSocket support) in front and
  set `BB_APP_URL=https://bb.example.com`. bb rejects host names it doesn't know.

bb itself ships with sign-in off. On its first run this image turns **Require
sign-in** on before the port opens, and stops if that fails. Later changes in
Settings → Devices are left alone.

## Permission mode: use Full Access

Pick **Full Access** when you start a thread. The app remembers it per project;
`bb thread spawn` needs `--permission-mode full` each time. bb's default mode wraps
commands in a sandbox that Docker's security profile blocks: Codex commands fail,
and Claude Code runs without the sandbox.

With Full Access the container is the boundary. An agent can't touch the host, but
it can read and change everything in both volumes, including the logins of the
other tools. The container runs as an unprivileged user that can't gain privileges.

## Rust channel

Set `RUST_CHANNEL` in `.env` to `stable`, `beta`, `nightly` or a version such as
`1.95.0`, then run `docker compose up -d`. Without it you start on stable and can
switch with `docker compose exec bb rustup default nightly`. A project's
`rust-toolchain.toml` works as usual.

Restarts never upgrade a toolchain. To do that: `docker compose exec bb rustup update`.

## Updates

| What | How |
| --- | --- |
| Codex, Claude Code | in bb, or `docker compose exec bb bb machine provider-cli install bb codex --action update` (or `claude-code`) |
| Rust | `docker compose exec bb rustup update` |
| bb | `docker compose pull && docker compose up -d` |
| git, gh, system packages | come with each new bb image |

Agents and toolchains live in the `home` volume, so updates survive restarts and
new images. bb's own in-app update is off; the image decides its version. To stay on
one bb version, set `BB_IMAGE_TAG=0.52.0` in `.env`.

Extra Debian packages: set `EXTRA_APT_PACKAGES` in `.env` and rebuild.

## Published images

[A workflow](.github/workflows/publish.yml) checks npm every 6 hours and publishes
`ghcr.io/saimon51/bb-docker:<bb version>` for each new stable bb release, plus
`latest`. An image is published only after it starts, installs the agents and Rust,
and enforces sign-in in a test run. The workflow then commits the new version to the
`Dockerfile`, so local builds match.

Images are for x86-64. Changing the `Dockerfile` or entrypoint on `main` rebuilds the
current version; to rebuild any version by hand, use **Actions → Publish image → Run
workflow**.

## Data

| Volume | Path | Contents |
| --- | --- | --- |
| `home` | `/home/bb` | bb database and worktrees, agents and their logins, Rust toolchains, git, gh and SSH config |
| `projects` | `/projects` | your repositories |

`docker compose down` keeps both. `docker compose down -v` **deletes** them.
Logs are in `/home/bb/.bb/logs`.
