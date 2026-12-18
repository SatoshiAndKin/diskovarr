# syntax=docker/dockerfile:1.7

# ──────────────────────────────────────────────────────────────────────────────
# Stage 1 — build the React frontend with Vite
# ──────────────────────────────────────────────────────────────────────────────
FROM node:26.15.1-trixie-slim@sha256:733cc443cf6497f7bbaa3e522c0367f36a806b53713eae68cbc28bfbc5e8849b AS frontend
WORKDIR /build

# Install frontend deps (incl. devDeps — vite is a devDep)
COPY package.json package-lock.json ./
RUN npm ci

# Copy only the files needed for the Vite build
COPY vite.config.js index.html ./
COPY src ./src
COPY public ./public

# Produce ./dist
RUN npm run build

# ──────────────────────────────────────────────────────────────────────────────
# Stage 2 — Express server runtime
#
# The server reads:
#   __dirname (= /app)            -> server.js, services, routes, etc.
#   path.join(__dirname, 'data')  -> /app/data  (persistent volume)
#   path.join(__dirname, '../dist') -> /dist    (React build, served statically)
# These paths are preserved from the v1.x layout so existing
# `-v ./data:/app/data` Docker Compose volumes upgrade in place.
# ──────────────────────────────────────────────────────────────────────────────
FROM node:26.15.1-trixie-slim@sha256:733cc443cf6497f7bbaa3e522c0367f36a806b53713eae68cbc28bfbc5e8849b
WORKDIR /app

# Release version, passed by CI from the git tag (.git isn't in the image).
ARG APP_VERSION=""
ENV DISKOVARR_VERSION=${APP_VERSION}

# ffmpeg: yt-dlp needs it to merge 1080p video+audio streams.
# python3: keeps existing yt-dlp zipapps in persistent data usable.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates ffmpeg python3 \
    && rm -rf /var/lib/apt/lists/*

# Install server runtime deps only
COPY server/package.json server/package-lock.json* ./
RUN npm ci --omit=dev

# Server source
COPY server/. ./

# React build from stage 1 — placed at /dist so server.js's `../dist` resolves
COPY --from=frontend /build/dist /dist

# Tuberr companion service (YouTube series through Sonarr) — bundled and started
# by the entrypoint unless TUBERR_ENABLED=false. Its data lives under /app/data/tuberr
# inside the existing volume, so no new mounts are required.
COPY tuberr/package.json tuberr/package-lock.json* /tuberr/
RUN cd /tuberr && npm ci --omit=dev
COPY tuberr/. /tuberr/

# Persistent data dir (SQLite DBs live here)
RUN mkdir -p /app/data
VOLUME ["/app/data"]

COPY docker-entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 3232 9832

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://localhost:3232/health').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["/entrypoint.sh"]
