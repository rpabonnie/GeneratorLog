# GeneratorLog

A web service for tracking home power generator usage with automated maintenance reminders.

**Open Source** | **Self-Hostable** | **Cloud-Ready**

---

## 🚀 Quick Start

Choose your deployment method:

- **☁️ Cloud (Azure)**: [Cloud Deployment Guide](docs/deployment/cloud-deployment.md) - Current Azure deployment and release instructions
- **🏠 Local Server**: [Local Deployment Guide](docs/deployment/local-deployment.md) - Self-hosted with Docker
- **💻 Development**: See "Getting Started" section below

---

## Technology Stack

- **Backend**: TypeScript + Node.js 22 LTS + Fastify
- **Frontend**: React + TypeScript + Vite
- **Database**: PostgreSQL 16 (cloud or self-hosted)
- **ORM**: Drizzle ORM + Zod validation
- **Deployment**: Azure App Service ZIP deploys, or local Docker Compose

**Architecture Decisions**:
- [ADR 0001](docs/adr/0001-typescript-nodejs-react-stack.md) - Technology Stack
- [ADR 0002](docs/adr/0002-postgresql-database-choice.md) - PostgreSQL Database Choice

---

## Features

- ✅ API endpoint for starting/stopping generator tracking (API key authenticated)
- ✅ Manual iPhone Shortcut setup (see [iOS Shortcuts](#ios-shortcuts))
- ✅ Web dashboard for configuration and usage tracking
- ✅ Multi-user support (multiple users, each with their own generator)
- ✅ Automated email maintenance reminders
- ✅ Rate limiting (1 req/sec per API key/IP) - protects against brute force while allowing concurrent multi-user access
- ✅ Password-based web sign-in, database-backed sessions, and dependency auditing (not a compliance certification)
- ✅ Cloud deployment (Azure) or self-hosted options

---

## 🌐 Deployment Options

### Cloud Deployment (Azure)

**Current deployment**:
- Azure App Service F1 (Free tier)
- Neon PostgreSQL (Free tier)
- App Service F1, Neon, and Brevo have free tiers subject to limits. Azure Key Vault operations are metered; check Azure Cost Management for actual charges.
- [Full Cloud Deployment Guide →](docs/deployment/cloud-deployment.md)

**Production**:
- Azure App Service B1 or Container Instances
- PostgreSQL (Neon Free or Azure managed)
- Paid services are optional alternatives, not required for the current setup.
- [Full Cloud Deployment Guide →](docs/deployment/cloud-deployment.md)

### Local Server Deployment

Run on your own hardware with Docker:
- Single Docker container (backend)
- User-provided PostgreSQL database
- Nginx reverse proxy for HTTPS
- [Full Local Deployment Guide →](docs/deployment/local-deployment.md)

---

## Prerequisites

### For Development
- **Node.js and pnpm**: match the pins in [`.node-version`](.node-version) and [`package.json`](package.json).
- **Docker** and **docker-compose**
- **Git**

### For Cloud Deployment
- **Azure account** (free tier available)
- **Azure CLI** (for deployment)
- Optional: **Neon account** (free PostgreSQL)

### For Local Deployment
- **Docker** and **docker-compose**
- **PostgreSQL 16+** (or use included Docker PostgreSQL)

---

## Getting Started

### Using Docker (Recommended)

1. **Clone the repository**:
   ```bash
   git clone https://github.com/rpabonnie/GeneratorLog.git
   cd GeneratorLog
   ```

2. **Start all services**:
   ```bash
   docker-compose up
   ```

3. **Access the application**:
   - Frontend: http://localhost:5173
   - Backend API: http://localhost:3000
   - Health check: http://localhost:3000/health

### Local Development

From the repository root, with a disposable local PostgreSQL database running:

```bash
corepack enable
pnpm install --frozen-lockfile
cp backend/.env.example backend/.env
# Set DATABASE_URL and SESSION_SECRET in backend/.env before continuing.
pnpm --filter generatorlog-backend db:migrate
pnpm dev
```

Use `pnpm build` to build both packages. See [backend setup](backend/README.md) for migrations and testing.

## Testing & TDD

- Follow a TDD loop: write a failing test, implement the smallest change, then refactor with tests green.
- Backend unit tests (Vitest): `pnpm --filter generatorlog-backend test` (watch mode: `pnpm --filter generatorlog-backend test:watch`)
- Frontend end-to-end tests (Playwright): `pnpm --filter frontend test:e2e` (UI mode: `pnpm --filter frontend test:e2e:ui`)
- Install Playwright browsers once per machine: `pnpm --filter frontend exec playwright install chromium`

## Project Structure

```
GeneratorLog/
├── backend/                # Fastify TypeScript backend
│   ├── src/
│   │   ├── index.ts       # Main entry point
│   │   └── config.ts      # Configuration
│   ├── Dockerfile
│   ├── package.json
│   └── tsconfig.json
├── frontend/              # React TypeScript frontend
│   ├── src/
│   ├── Dockerfile
│   ├── nginx.conf
│   └── package.json
├── docs/
│   ├── adr/              # Architecture Decision Records
│   └── 00001-technology-stack-research.md
├── docker-compose.yml
└── README.md
```

## Development Guidelines

### Minimal Dependencies Philosophy

This project follows a **minimal dependencies** approach:

- Only add libraries when writing the code would take significant effort
- Prefer built-in features over third-party packages
- Generate custom code for simple tasks (rate limiting, validation)
- See [the backend manifest](backend/package.json) for current dependencies and the root lockfile for resolved versions.

### Code Quality Standards

- **Self-documenting code**: Strong typing, descriptive names, clear structure
- **Minimal comments**: Code should be obvious
- **Type safety first**: Strict TypeScript mode enabled
- **TDD by default**: write or update tests first, keep the suite green
- **KISS principle**: Simple solutions over clever abstractions

See [CLAUDE.md](CLAUDE.md) for detailed coding guidelines.

## Database

### PostgreSQL Configuration

GeneratorLog uses **PostgreSQL 16** as its database. See [ADR 0002](docs/adr/0002-postgresql-database-choice.md) for why PostgreSQL was chosen over SQLite.

#### Docker (Automatic Setup)

With Docker Compose, PostgreSQL is automatically configured:
```bash
docker compose up
```

#### Manual PostgreSQL Setup

For local development without Docker:

```bash
# Create database
createdb generatorlog

# Create user
psql postgres -c "CREATE USER generatorlog WITH ENCRYPTED PASSWORD 'password';"
psql postgres -c "GRANT ALL PRIVILEGES ON DATABASE generatorlog TO generatorlog;"
```

Update `backend/.env`:
```bash
DATABASE_URL=postgresql://generatorlog:password@localhost:5432/generatorlog
```

#### Cloud PostgreSQL

For production, use a managed PostgreSQL service:
- **Neon** (free tier): [console.neon.tech](https://console.neon.tech)
- **Azure Database for PostgreSQL**: See [Cloud Deployment Guide](docs/deployment/cloud-deployment.md)
- **AWS RDS**, **Google Cloud SQL**, **Supabase**, etc.

---

## API Documentation

### Generator Toggle

```bash
POST /api/generator/toggle
```

Start or stop generator tracking. Requires API key authentication and respects rate limiting (1 req/sec per API key/IP combination).

**Rate Limiting:**
- Applied per API key/IP combination (not globally)
- Protects against brute force attacks
- Allows multiple users to access the system concurrently
- Each unique API key + IP address gets its own rate limit quota

**Headers:**
- `x-api-key`: Your API key (required)

**Request Body:**
```json
{
  "generatorId": 1
}
```

**Response (Start):**
```json
{
  "status": "started",
  "isRunning": true,
  "startTime": "2026-02-13T16:00:00.000Z",
  "totalHours": 125.5
}
```

**Response (Stop):**
```json
{
  "status": "stopped",
  "isRunning": false,
  "durationHours": 2.5,
  "totalHours": 128.0
}
```

**Error Responses:**
- `401`: Missing or invalid API key
- `400`: Invalid request body
- `404`: Generator not found
- `429`: Rate limit exceeded (retry after X seconds)

### Health Check

```bash
GET /health
```

Returns server status and timestamp.

Response:
```json
{
  "status": "ok",
  "timestamp": "2026-02-08T21:22:00.000Z",
  "environment": "development"
}
```

For detailed API documentation, see [backend/README.md](backend/README.md).

---

## iOS Shortcuts

GeneratorLog does not generate or download Shortcut files. Shortcuts you already
configured can keep using the same endpoint and API key.

1. Sign in to GeneratorLog. Under **API Keys**, create a key if you don't already
   have one. Save it privately when it's shown; don't reset a working key just to
   see the instructions.
2. Select **Setup Instructions** next to your key and copy the timer URL.
3. In Apple's **Shortcuts** app, create a shortcut and add **Get Contents of URL**.
   Paste the timer URL, set **Method** to **POST**, and add the **x-api-key**
   header with your saved key.
4. Save and try the shortcut. The result's `status` is `started` or `stopped`,
   depending on the timer's previous state. It logs runtime and does not
   physically control the generator.

---

## Environment Variables

### Backend Configuration

Create `backend/.env` from `backend/.env.example`:

**Required**:
- `DATABASE_URL`: PostgreSQL connection string (recommended)
  - Format: `postgresql://user:password@host:5432/dbname?sslmode=prefer`
- `NODE_ENV`: Environment (`development` or `production`)
- `SESSION_SECRET`: Random secret for sessions (generate with `openssl rand -base64 32`)
- `API_RATE_LIMIT`: API rate limit in requests per second per client (default: `1`)
  - Rate limiting is applied per API key/IP combination to prevent brute force attacks
  - Allows multiple users to use the system concurrently without interference

**Optional**:
- `PORT`: Server port (default: `3000`)
- `HOST`: Server host (default: `0.0.0.0`)
- `LOG_LEVEL`: Logging level (`info`, `debug`, `error`)

**Individual Database Components** (alternative to DATABASE_URL):
- `DB_HOST`: PostgreSQL host
- `DB_PORT`: PostgreSQL port (default: `5432`)
- `DB_NAME`: Database name
- `DB_USER`: Database user
- `DB_PASSWORD`: Database password
- `DB_SSL`: Enable SSL (`true` or `false`)

**Email Configuration** (for maintenance reminders):
- `SMTP_HOST`: SMTP server hostname
- `SMTP_PORT`: SMTP server port
- `SMTP_USER`: SMTP username
- `SMTP_PASSWORD`: SMTP password
- `SMTP_FROM`: From address for emails

Web sign-in uses an app password plus a database-backed session. The timer API key is separate from the web session.

### Frontend Configuration

- `VITE_API_URL`: Backend API URL (default: `http://localhost:3000`)

See `backend/.env.example` for full configuration template.

---

## Docker Commands

```bash
# Start all services
docker compose up

# Start in background
docker compose up -d

# Stop all services
docker compose down

# Rebuild containers
docker compose up --build

# View logs
docker compose logs -f

# Remove volumes (WARNING: deletes data)
docker compose down -v
```

---

## Contributing

This is an open source project. **Contributions are welcome!**

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

See [CLAUDE.md](CLAUDE.md) for coding guidelines and philosophy.

---

## License

MIT - see [LICENSE](LICENSE) file for details

---

## Author

Ray Pabonnie

---

## Documentation

### Deployment Guides
- [☁️ Cloud Deployment (Azure)](docs/deployment/cloud-deployment.md)
- [🏠 Local Server Deployment](docs/deployment/local-deployment.md)

### Architecture Decision Records
- [ADR 0001: Technology Stack](docs/adr/0001-typescript-nodejs-react-stack.md)
- [ADR 0002: PostgreSQL Database Choice](docs/adr/0002-postgresql-database-choice.md)

### Research Documents
- [Technology Stack Research](docs/00001-technology-stack-research.md)
- [Embedded Database Research](docs/00002-embedded-database-research.md)
- [Azure Cloud Deployment Research](docs/00003-azure-cloud-deployment-research.md)

---

## Current behavior and agent integration

- Signing in opens the dashboard; new-user enrollment still opens Profile for setup.
- Run Log exposes Edit and Delete on narrow screens without horizontal scrolling. Delete still asks for confirmation.
- iPhone Shortcuts use manual setup only. The toggle records runtime; it cannot start or stop the physical generator.
- There is no shipped MCP server, agent connector, or delegated agent OAuth. [ADR 0008](docs/adr/0008-abandon-mcp-integration.md) explains the earlier, unmerged experiment. A future connector should use separate scoped status/start/stop and maintenance operations rather than handing an agent the existing toggle API key.

See the [changelog](CHANGELOG.md) for release changes and the [Azure runbook](docs/deployment/cloud-deployment.md) for publishing.
