# Backend Dockerfile (build context: repo root)
FROM node:22.24.0-alpine AS builder
RUN corepack enable

WORKDIR /app

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY backend/package.json ./backend/
COPY frontend/package.json ./frontend/
COPY deployment/azure-frontend/package.json ./deployment/azure-frontend/
RUN pnpm install --frozen-lockfile --filter generatorlog-backend

COPY backend/ ./backend/
RUN pnpm --filter generatorlog-backend run build

# Reuse workspace resolutions for production, including advisory overrides.
RUN pnpm --filter generatorlog-backend deploy --prod --ignore-scripts --node-linker hoisted /tmp/prod

# Production image
FROM node:22.24.0-alpine AS runner
ENV NODE_ENV=production

RUN addgroup --system --gid 1001 nodejs && \
    adduser --system --uid 1001 fastify

WORKDIR /app

COPY --from=builder /app/backend/dist ./dist
COPY --from=builder /app/backend/drizzle ./drizzle
COPY --from=builder /tmp/prod/node_modules ./node_modules
COPY backend/package.json ./
COPY backend/docker-entrypoint.sh ./
RUN chmod +x docker-entrypoint.sh

USER fastify

EXPOSE 3000

CMD ["./docker-entrypoint.sh"]
