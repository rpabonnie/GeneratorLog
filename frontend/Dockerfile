# Frontend Dockerfile (build context: repo root)
FROM node:22.24.0-alpine AS builder
RUN corepack enable

WORKDIR /app

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY backend/package.json ./backend/
COPY frontend/package.json ./frontend/
COPY deployment/azure-frontend/package.json ./deployment/azure-frontend/
RUN pnpm install --frozen-lockfile --filter frontend

COPY frontend/ ./frontend/
RUN pnpm --filter frontend run build

# Production image - serve with lightweight HTTP server
FROM nginx:alpine AS runner

COPY --from=builder /app/frontend/dist /usr/share/nginx/html
COPY frontend/nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
