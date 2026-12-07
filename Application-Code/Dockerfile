# ---------- Stage 1: Build ----------
FROM node:20-alpine AS builder

WORKDIR /app

# Copy dependency files first (leverage Docker cache)
COPY package*.json yarn.lock ./

# Install dependencies with frozen lockfile for consistency
RUN yarn install --frozen-lockfile

# Copy application source
COPY . .

# Build with a placeholder — the real key is injected at runtime via entrypoint.sh.
ENV VITE_APP_TMDB_V3_API_KEY="__TMDB_V3_API_KEY__"
ENV VITE_APP_API_ENDPOINT_URL="https://api.themoviedb.org/3"

# Build optimized production bundle
RUN yarn build && yarn cache clean


# ---------- Stage 2: Wolfi Zero-CVE NGINX Runtime ----------
# Replaces nginx:stable-alpine with Chainguard Wolfi (matches infra/apko/wolfi-nginx.apko.yaml)
FROM cgr.dev/chainguard/wolfi-base:latest

RUN apk add --no-cache nginx-stable nginx-stable-config busybox

WORKDIR /usr/share/nginx/html

# Copy built SPA bundle and structured JSON NGINX config
COPY --from=builder /app/dist .
COPY nginx.conf /etc/nginx/nginx.conf

# Entrypoint: substitute __TMDB_V3_API_KEY__ placeholder with runtime env var,
# then start nginx in foreground.
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 80

ENTRYPOINT ["/entrypoint.sh"]
