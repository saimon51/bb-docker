# syntax=docker/dockerfile:1

# The image holds the system, git tooling, rustup and bb. Codex, Claude Code and
# the Rust toolchain are installed into the home volume by docker-entrypoint.sh,
# so bb can update them and they survive container replacement.

ARG NODE_VERSION=26
FROM node:${NODE_VERSION}-trixie-slim

ARG EXTRA_APT_PACKAGES=""
RUN <<'SH'
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
  -o /usr/share/keyrings/githubcli-archive-keyring.gpg
chmod 0644 /usr/share/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
  > /etc/apt/sources.list.d/github-cli.list
apt-get update
# rustup, a C toolchain for crates and native npm modules, git tooling, and the
# small utilities coding agents reach for.
apt-get install -y --no-install-recommends \
  git git-lfs gh openssh-client gnupg \
  rustup build-essential pkg-config libssl-dev cmake python3 \
  fd-find file jq less patch procps ripgrep tini unzip xz-utils \
  ${EXTRA_APT_PACKAGES}
ln -s /usr/bin/fdfind /usr/local/bin/fd
rm -rf /var/lib/apt/lists/*

git lfs install --system
git config --system init.defaultBranch main
# Uses GH_TOKEN or `gh auth login`, whichever is present, for github.com.
git config --system credential.https://github.com.helper '!/usr/bin/gh auth git-credential'

# The node image's uid 1000 user becomes "bb". Claude Code refuses Full Access
# as root, so everything runs unprivileged.
groupmod --new-name bb node
usermod --login bb --home /home/bb --move-home --shell /bin/bash node
install -d -o bb -g bb /projects
SH

ARG BB_VERSION=0.52.0
RUN npm install -g --no-audit --no-fund \
    --allow-scripts=better-sqlite3,node-pty,@parcel/watcher "bb-app@${BB_VERSION}" \
  && npm cache clean --force

COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

# npm's global prefix is in the home volume: bb updates Codex with `npm i -g`.
# Claude Code's background updater is off so that bb decides when it updates.
ENV PATH=/home/bb/.local/bin:/home/bb/.npm-global/bin:/home/bb/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    NPM_CONFIG_PREFIX=/home/bb/.npm-global \
    SHELL=/bin/bash \
    LANG=C.UTF-8 \
    DISABLE_AUTOUPDATER=1
# Debian's /etc/profile resets PATH for login shells; put ours back.
RUN echo "export PATH=\"$PATH\"" > /etc/profile.d/bb-path.sh

USER bb
WORKDIR /projects
VOLUME ["/home/bb", "/projects"]
EXPOSE 38886

# The first start downloads the agents and Rust, hence the long start period.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10m --start-interval=2s \
  CMD test ! -e /tmp/bb-setup && curl -fsS http://127.0.0.1:38886/health || exit 1

ENTRYPOINT ["tini", "--", "docker-entrypoint.sh"]
CMD ["bb-app"]
