# Cloud Deployment Guide (Azure)

This guide describes the existing two-app Azure setup, the routine GitHub release, and manual setup for new environments.

---

## Overview

**Deployment Architecture**:
- **Frontend**: Azure App Service (`generatorlog.azurewebsites.net`) — serves the React/Vite SPA using `serve` (npm)
- **Backend API**: Azure App Service (`generatorlog-api.azurewebsites.net`) — runs the Node.js/Fastify API
- **Database**: Neon PostgreSQL (free tier) or Azure Database for PostgreSQL
- **Secrets**: Azure Key Vault — all secrets stored here, referenced via Managed Identity

**Why two App Services?** The frontend (React/Vite) is a static build and the backend is a Node.js API. Separating them lets each be deployed and scaled independently. Both live under `*.azurewebsites.net` with clean, predictable URLs.

**Cross-origin cookies**: Because frontend and backend are on different subdomains, session cookies are set with `SameSite=None; Secure` in production. This is enforced in `backend/src/services/session.ts` and requires HTTPS on both sides (Azure provides this automatically).

**Cost Estimates**:
- **Current compute/database tiers:** App Service F1 can host both apps and Neon offers a free PostgreSQL tier, subject to each service’s limits. Key Vault operations are metered separately, and paid resources or excess usage can incur charges. Check actual spend in Azure Cost Management; the repository cannot verify a $0 bill.
- **Production (10-100 users)**: $9-30/month depending on tier

---

## Prerequisites

1. **Azure Account**: Create at [portal.azure.com](https://portal.azure.com)
2. **Azure CLI**: Install from [docs.microsoft.com/cli/azure/install-azure-cli](https://docs.microsoft.com/cli/azure/install-azure-cli)
3. **Node.js + pnpm**: Use the exact Node version in [`.node-version`](../../.node-version) and the pnpm pin in [`package.json`](../../package.json); Azure uses Node 22 LTS.
4. **Neon Account** (optional): Create at [neon.tech](https://neon.tech) for free PostgreSQL database

---

## Routine production releases

In GitHub **Actions → GeneratorLog Azure production → Run workflow**, select `main`. With **Publish to both production apps** off (the default), the workflow checks Azure access and readiness without deploying. Turn it on only for an intended release. The `azure-production` environment may require a GitHub reviewer. It authenticates to Azure using GitHub OIDC, without a publish-profile password; the deploy identity should have Website Contributor only on the two target apps.

The [workflow](../../.github/workflows/azure-production.yml) audits production dependencies and builds workspace-lockfile-pinned ZIPs. Its [release script](../../scripts/deploy-azure.sh) checks the target plan, verifies that the session-secret Key Vault reference resolves without reading its value, and captures both rollback archives before publishing. It deploys the API then the frontend, retries health probes for F1 cold starts, and attempts to restore the prior archives if verification fails. Check the GitHub run summary, [API health](https://generatorlog-api.azurewebsites.net/health), and the [live web app](https://generatorlog.azurewebsites.net/) after publishing. Ordinary commits, including docs-only changes, do not release to Azure. Changes to the production workflow file on `main` itself are an exception.

## Manual publishing (fallback or new installations)

Condensed checklist for routine re-deploys once infrastructure exists. Full details: backend in
[Step 4](#step-4-deploy-backend-to-generatorlog-api), frontend in [Step 5](#step-5-deploy-frontend-to-generatorlog).

Build both archives from the repository root, with the Node version in `.node-version` and
the pnpm version in `package.json`:

```bash
pnpm install --frozen-lockfile --ignore-scripts
VITE_API_URL=https://generatorlog-api.azurewebsites.net scripts/package-azure.sh /tmp/generatorlog-release
```

The packaging script does not contact Azure. It uses the workspace lockfile for the
backend and static frontend server rather than resolving a separate dependency tree.
Keep the previous verified archives available for rollback.

**Backend** (`generatorlog-api`): deploy `generatorlog-api.zip` using Step 4 and
verify `/health`.

**Frontend** (`generatorlog`): deploy `generatorlog-web.zip` using Step 5 and
verify that the login page and a direct SPA route load.

**Notes**:
- Deploy backend before frontend when an API change is involved.
- F1 tier has no Always-On: the first request after idle cold-starts (~10–30 s) — a slow first `curl` is normal.
- Use the GitHub workflow above for routine production releases; use manual ZIP deploy for new installations or a deliberate fallback.

---

## Option 1: App Service F1 Deployment

### Step 1: Create Neon PostgreSQL Database (Free)

1. Go to [console.neon.tech](https://console.neon.tech)
2. Sign up or log in
3. Click "Create Project"
4. Configure:
   - **Project name**: generatorlog
   - **Region**: Choose closest to your users (e.g., US East, EU West)
   - **PostgreSQL version**: 16 (matches local development)
5. Click "Create Project"
6. Copy the connection string (looks like `postgresql://user:password@host/dbname`)

**Connection String Format**:
```
postgresql://<user>:<password>@<host>/<database>?sslmode=require
```

### Step 2: Create Azure Infrastructure

#### Login to Azure
```bash
az login
```

#### Create Resource Group
```bash
az group create --name generatorlog-rg --location centralus
```

#### Create App Service Plan (Free tier, shared by both apps)
```bash
az appservice plan create \
  --name generatorlog-plan \
  --resource-group generatorlog-rg \
  --sku F1 \
  --is-linux \
  --location centralus
```

**Note**: F1 quota varies by region. If you get a quota error, try `centralus` (confirmed working) instead of `eastus`.

#### Create Backend App Service
```bash
az webapp create \
  --name generatorlog-api \
  --resource-group generatorlog-rg \
  --plan generatorlog-plan \
  --runtime "NODE:22-lts"
```

#### Create Frontend App Service
```bash
az webapp create \
  --name generatorlog \
  --resource-group generatorlog-rg \
  --plan generatorlog-plan \
  --runtime "NODE:22-lts"
```

**Note**: App names must be globally unique. If taken, try `generatorlog-api-yourname` / `generatorlog-yourname` or similar. The frontend serves at `https://generatorlog.azurewebsites.net` and the backend at `https://generatorlog-api.azurewebsites.net`.

---

### Step 3: Set Up Azure Key Vault

All secrets are stored in Azure Key Vault and referenced via Managed Identity — secrets never appear as plaintext in app settings.

#### Create Key Vault
```bash
az keyvault create \
  --name generatorlog-kv \
  --resource-group generatorlog-rg \
  --location centralus \
  --enable-rbac-authorization true
```

#### Grant Yourself Secrets Access (Required Before Storing Secrets)
```bash
MY_OID=$(az ad signed-in-user show --query id -o tsv)

KV_ID=$(az keyvault show \
  --name generatorlog-kv \
  --resource-group generatorlog-rg \
  --query id -o tsv)

az role assignment create \
  --role "Key Vault Secrets Officer" \
  --assignee $MY_OID \
  --scope $KV_ID
```

#### Store Secrets
```bash
# Assign connection string to a variable to avoid it appearing in shell history
DB_URL='postgresql://user:pass@host/db?sslmode=require'
az keyvault secret set \
  --vault-name generatorlog-kv \
  --name DatabaseURL \
  --value "$DB_URL"

az keyvault secret set \
  --vault-name generatorlog-kv \
  --name SessionSecret \
  --value "$(openssl rand -base64 48)"

# SMTP credentials (add these after you have Brevo/SMTP configured)
az keyvault secret set --vault-name generatorlog-kv --name SmtpUser --value "your-smtp-login"
az keyvault secret set --vault-name generatorlog-kv --name SmtpPassword --value "your-smtp-api-key"
```

---

### Step 4: Deploy Backend to `generatorlog-api`

#### Configure Non-Secret Environment Variables
```bash
az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --settings \
    NODE_ENV="production" \
    API_RATE_LIMIT="1" \
    CORS_ORIGIN="https://generatorlog.azurewebsites.net" \
    SMTP_HOST="smtp.brevo.com" \
    SMTP_PORT="587" \
    SMTP_FROM="GeneratorLog <noreply@generatorlog.com>" \
    SCM_DO_BUILD_DURING_DEPLOYMENT=false
```

#### Enable Managed Identity and Grant Key Vault Access
```bash
az webapp identity assign \
  --name generatorlog-api \
  --resource-group generatorlog-rg

PRINCIPAL_ID=$(az webapp identity show \
  --name generatorlog-api \
  --resource-group generatorlog-rg \
  --query principalId -o tsv)

KV_ID=$(az keyvault show \
  --name generatorlog-kv \
  --resource-group generatorlog-rg \
  --query id -o tsv)

az role assignment create \
  --role "Key Vault Secrets User" \
  --assignee $PRINCIPAL_ID \
  --scope $KV_ID
```

#### Reference Secrets from Key Vault
```bash
az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --settings \
    DATABASE_URL="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/DatabaseURL/)" \
    SESSION_SECRET="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/SessionSecret/)" \
    SMTP_USER="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/SmtpUser/)" \
    SMTP_PASSWORD="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/SmtpPassword/)"
```

#### Set Startup Command
```bash
az webapp config set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --startup-file "node dist/index.js"
```

#### Build and Deploy Backend Code (Zip Deploy)

App Service runs Node.js directly (not Docker). Build the archives as described in
[Publishing Sequence](#publishing-sequence-quick-reference). The archives contain
prebuilt files and flattened production dependencies; leave server-side builds disabled.

Only after release approval, deploy the backend archive:

```bash
az webapp deploy \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --src-path /tmp/generatorlog-release/generatorlog-api.zip \
  --type zip
```

#### Verify Backend Deployment

```bash
curl https://generatorlog-api.azurewebsites.net/health
# Expected: {"status":"ok","timestamp":"...","environment":"production"}
```

**Check logs**:
```bash
az webapp log tail \
  --name generatorlog-api \
  --resource-group generatorlog-rg
```

---

### Step 5: Deploy Frontend to `generatorlog`

The frontend is a React/Vite SPA deployed as static files served via the `serve` npm package on App Service.

#### Configure and Set Startup Command
```bash
az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog \
  --settings SCM_DO_BUILD_DURING_DEPLOYMENT=false

az webapp config set \
  --resource-group generatorlog-rg \
  --name generatorlog \
  --startup-file "node_modules/.bin/serve -s dist"
```

#### Package and Deploy Frontend

Use the frontend archive from [Publishing Sequence](#publishing-sequence-quick-reference).
`VITE_API_URL` is baked into the build; change it before packaging if the API host differs.

```bash
az webapp deploy \
  --resource-group generatorlog-rg \
  --name generatorlog \
  --src-path /tmp/generatorlog-release/generatorlog-web.zip \
  --type zip
```

**SPA routing**: The `serve -s` flag serves `index.html` for all unmatched routes — required for React Router's `BrowserRouter`.

#### Verify Frontend

```bash
curl -s -o /dev/null -w "%{http_code}" https://generatorlog.azurewebsites.net/
# Expected: 200
```

Visit `https://generatorlog.azurewebsites.net` in your browser — you should see the GeneratorLog login page.

---

## Option 2: Production Deployment (Container) - $9-30/month

### Step 1: Choose Database

**Option A: Neon PostgreSQL Free Tier** ($0/month)
- Follow Step 1 from "Beta Deployment" above
- Suitable for 10-100 users
- 0.5GB storage limit

**Option B: Azure Database for PostgreSQL** ($17/month)
- Always-on, no cold starts
- Automated backups
- Azure-native integration

#### Create Azure PostgreSQL (Option B)
```bash
az postgres flexible-server create \
  --name generatorlog-db \
  --resource-group generatorlog-rg \
  --location centralus\
  --admin-user generatorlog \
  --admin-password "YourSecurePassword123!" \
  --sku-name Standard_B1ms \
  --tier Burstable \
  --storage-size 32 \
  --version 16

# Allow Azure services to access database
az postgres flexible-server firewall-rule create \
  --resource-group generatorlog-rg \
  --name generatorlog-db \
  --rule-name AllowAzureServices \
  --start-ip-address 0.0.0.0 \
  --end-ip-address 0.0.0.0

# Get connection string
az postgres flexible-server show-connection-string \
  --name generatorlog-db \
  --admin-user generatorlog \
  --database-name generatorlog
```

### Step 2: Push Docker Image to Azure Container Registry

#### Create Azure Container Registry
```bash
az acr create \
  --resource-group generatorlog-rg \
  --name generatorlogcr \
  --sku Basic \
  --admin-enabled true
```

#### Build and Push Image
```bash
# Login to ACR
az acr login --name generatorlogcr

# Build image
docker build -t generatorlog:latest ./backend

# Tag for ACR
docker tag generatorlog:latest generatorlogcr.azurecr.io/generatorlog:latest

# Push to ACR
docker push generatorlogcr.azurecr.io/generatorlog:latest
```

### Step 3: Deploy Container to App Service

#### Create App Service for Containers
```bash
az appservice plan create \
  --name generatorlog-plan \
  --resource-group generatorlog-rg \
  --sku B1 \
  --is-linux

az webapp create \
  --resource-group generatorlog-rg \
  --plan generatorlog-plan \
  --name generatorlog-api \
  --deployment-container-image-name generatorlogcr.azurecr.io/generatorlog:latest

# Enable managed identity (required for ACR pull and Key Vault access)
az webapp identity assign \
  --name generatorlog-api \
  --resource-group generatorlog-rg

PRINCIPAL_ID=$(az webapp identity show \
  --name generatorlog-api \
  --resource-group generatorlog-rg \
  --query principalId -o tsv)

# Grant AcrPull role — no admin credentials needed
ACR_ID=$(az acr show --name generatorlogcr --resource-group generatorlog-rg --query id -o tsv)
az role assignment create \
  --role AcrPull \
  --assignee $PRINCIPAL_ID \
  --scope $ACR_ID

# Disable ACR admin account (admin credentials are not used)
az acr update --name generatorlogcr --admin-enabled false

# Configure container using managed identity for ACR (no password)
az webapp config container set \
  --name generatorlog-api \
  --resource-group generatorlog-rg \
  --docker-custom-image-name generatorlogcr.azurecr.io/generatorlog:latest \
  --docker-registry-server-url https://generatorlogcr.azurecr.io

# Enable managed identity for ACR pull
az resource update \
  --ids /subscriptions/$(az account show --query id -o tsv)/resourceGroups/generatorlog-rg/providers/Microsoft.Web/sites/generatorlog-api/config/web \
  --set properties.acrUseManagedIdentityCreds=true

# Set non-secret environment variables
az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --settings \
    NODE_ENV="production" \
    API_RATE_LIMIT="1" \
    CORS_ORIGIN="https://generatorlog.azurewebsites.net" \
    SMTP_HOST="smtp.brevo.com" \
    SMTP_PORT="587" \
    SMTP_FROM="GeneratorLog <noreply@generatorlog.com>"

# Reference all secrets from Key Vault (see Key Vault setup above)
az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --settings \
    DATABASE_URL="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/DatabaseURL/)" \
    SESSION_SECRET="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/SessionSecret/)" \
    SMTP_USER="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/SmtpUser/)" \
    SMTP_PASSWORD="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/SmtpPassword/)" \
    OAUTH_CLIENT_ID="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/OauthClientId/)" \
    OAUTH_CLIENT_SECRET="@Microsoft.KeyVault(SecretUri=https://generatorlog-kv.vault.azure.net/secrets/OauthClientSecret/)"
```

#### Restart App
```bash
az webapp restart \
  --name generatorlog-api \
  --resource-group generatorlog-rg
```

---

## Configuration

### Environment Variables

All environment variables should be set using Azure App Service configuration or Container environment variables:

| Variable | App | Required | Description | Example |
|----------|-----|----------|-------------|---------|
| `DATABASE_URL` | Backend | ✅ | PostgreSQL connection string | `postgresql://user:pass@host/db?sslmode=require` |
| `NODE_ENV` | Backend | ✅ | Environment | `production` |
| `API_RATE_LIMIT` | Backend | ✅ | Rate limit (req/sec) | `1` |
| `SESSION_SECRET` | Backend | ✅ | Session secret key | Random 32+ char string |
| `CORS_ORIGIN` | Backend | ✅ | Frontend URL for CORS | `https://generatorlog.azurewebsites.net` |
| `PORT` | Both | ❌ | App port (auto-set by Azure) | `3000` |
| `SMTP_HOST` | Backend | ⚠️ | Email server (for reminders) | `smtp.brevo.com` |
| `SMTP_USER` | Backend | ⚠️ | Email user | `app@example.com` |
| `SMTP_PASSWORD` | Backend | ⚠️ | Email password | API key |
| `OAUTH_CLIENT_ID` | Backend | ⚠️ | OAuth client ID | Google client ID |
| `OAUTH_CLIENT_SECRET` | Backend | ⚠️ | OAuth client secret | |

### Secret Rotation

To rotate a secret, set a new version in Key Vault. The app picks it up on the next restart (or within ~4 hours):
```bash
az keyvault secret set \
  --vault-name generatorlog-kv \
  --name SessionSecret \
  --value "$(openssl rand -base64 48)"

az webapp restart --name generatorlog-api --resource-group generatorlog-rg
```

---

## MCP Endpoint + OAuth Configuration (WorkOS AuthKit)

The `/mcp` endpoint ([ADR 0004](../adr/0004-mcp-server-alongside-rest-api.md)) authenticates AI
agents exclusively via OAuth 2.1 through WorkOS AuthKit ([ADR 0005](../adr/0005-mcp-oauth-only-workos-authkit.md)).
The `gl_` API key is used only by iOS Shortcuts on the REST endpoint. Perform this setup once,
before deploying the MCP-enabled backend.

### WorkOS Dashboard Setup

1. Create a free WorkOS account at [workos.com](https://workos.com) (AuthKit is free up to 1M monthly active users)
2. In the dashboard, enable **AuthKit** and note the issuer URL (`https://<tenant>.authkit.app`)
3. Under AuthKit → Connected apps / MCP settings:
   - Enable **Client ID Metadata Documents (CIMD)** — preferred registration method for Claude
   - Enable **Dynamic Client Registration (DCR)** for backward compatibility with older MCP clients
   - Register the resource indicator: `https://generatorlog-api.azurewebsites.net/mcp`
4. Create your user account in AuthKit (email + password or social login) — this is the identity agents act as

### App Service Settings

These values are identifiers, **not secrets** — set them as plain app settings (no Key Vault reference needed):

```bash
az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --settings \
    AUTHKIT_ISSUER=https://<tenant>.authkit.app \
    MCP_RESOURCE_URL=https://generatorlog-api.azurewebsites.net/mcp
```

Per the CLAUDE.md secrets rules: never set actual secrets as plain app settings; AuthKit
integration requires none (JWT verification uses the public JWKS endpoint).

### Connecting Claude Surfaces (one-time interactive sign-in each)

| Surface | How |
|---------|-----|
| claude.ai / Claude mobile | Settings → Connectors → Add custom connector → `https://generatorlog-api.azurewebsites.net/mcp` → complete AuthKit sign-in |
| Claude Code | `claude mcp add --transport http generatorlog https://generatorlog-api.azurewebsites.net/mcp`, then `/mcp` → authenticate on first 401 |
| Cloud Routine | Grant the already-authenticated `generatorlog` MCP server when creating the Routine ([ADR 0006](../adr/0006-scheduled-monitoring-claude-routine.md)) |

**Token refresh**: Claude refreshes OAuth tokens automatically (including for headless Routines).
If a refresh ever fails, re-authenticate once interactively on any surface.

---

## Database Migrations

### Run Migrations with Drizzle Kit

```bash
# Locally, with DATABASE_URL pointing to cloud database
npx drizzle-kit push:pg

# Or via Azure CLI command execution
az webapp ssh --name generatorlog-api --resource-group generatorlog-rg
# Then inside container:
cd /app
npm run db:migrate
```

---

## Monitoring and Logs

### View Application Logs
```bash
# Tail logs in real-time
az webapp log tail \
  --name generatorlog-api \
  --resource-group generatorlog-rg

# Download logs
az webapp log download \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --log-file logs.zip
```

### Enable Application Insights (Optional)
```bash
az monitor app-insights component create \
  --app generatorlog-insights \
  --location centralus\
  --resource-group generatorlog-rg

INSTRUMENTATION_KEY=$(az monitor app-insights component show \
  --app generatorlog-insights \
  --resource-group generatorlog-rg \
  --query instrumentationKey -o tsv)

az webapp config appsettings set \
  --resource-group generatorlog-rg \
  --name generatorlog-api \
  --settings \
    APPINSIGHTS_INSTRUMENTATIONKEY=$INSTRUMENTATION_KEY
```

---

## Scaling

### Manual Scaling
```bash
# Scale App Service plan
az appservice plan update \
  --name generatorlog-plan \
  --resource-group generatorlog-rg \
  --sku B2  # 2 vCPU, 3.5GB RAM
```

### Auto-scaling (Premium tiers only)
See Azure documentation for auto-scale rules.

---

## Cost Optimization Tips

1. Use App Service F1 and Neon Free where their quotas are sufficient.
2. Check Azure Cost Management for Key Vault operations or any other metered use. Managed identity controls access; it does not remove Key Vault charges.
3. Check current provider quotas before changing plans. Application Insights, upgrades, and additional resources are optional and can incur charges.

---

## Troubleshooting

### App Won't Start
1. Check logs: `az webapp log tail --name generatorlog-api --resource-group generatorlog-rg`
2. Verify environment variables are set correctly
3. Ensure DATABASE_URL is accessible from Azure
4. Check Node.js version — Azure App Service offers `NODE:20-lts`, `NODE:22-lts`, `NODE:24-lts` (not 25/26)

### Backend Deploy: Module Not Found / App Crashes Immediately
**Cause**: pnpm `node_modules` uses symlinks that break when zipped. Deploy shows "Site started successfully" but app crashes.

**Fix**: Use the staging directory approach in the deploy steps above — `node-linker=hoisted` forces a flat `node_modules` compatible with zip deployment.

### Database Connection Errors
1. Verify connection string format
2. Check firewall rules (allow Azure services)
3. For Neon: Ensure SSL mode is set (`?sslmode=require`)
4. Neon connection strings often contain `&` characters — always assign to a shell variable before passing to avoid shell parsing issues:
   ```bash
   DB_URL='postgresql://user:pass@host/db?sslmode=require&channel_binding=require'
   az keyvault secret set --vault-name generatorlog-kv --name DatabaseURL --value "$DB_URL"
   ```

### Frontend Login Fails / 401 from API
**Cause**: Cross-origin cookies not being sent.

Check:
1. `CORS_ORIGIN` on `generatorlog-api` matches the frontend URL exactly (including `https://`, no trailing slash)
2. Backend is deployed with the `SameSite=None` cookie fix (in `backend/src/services/session.ts`)
3. Both URLs are HTTPS — `SameSite=None` requires Secure context

### Frontend 404 on Page Refresh
**Cause**: The `serve` static server needs to be started with the `-s` (SPA mode) flag so it serves `index.html` for unmatched routes.

**Fix**: Startup command must be `node_modules/.bin/serve -s dist` (note the `-s` flag).

### F1 Quota Error on App Service Plan
Azure limits F1 (free) plan instances per region. If you see "Current Limit (Free VMs): 0", try a different region:
```bash
az appservice plan create ... --location centralus  # confirmed working
```

### Cold Starts (F1 Tier)
- Expected behavior: App sleeps after 20 min inactivity
- Mitigation: Upgrade to B1 tier or use external ping service
- For beta testing: Acceptable trade-off

### Key Vault Reference Not Resolving
If app settings show `@Microsoft.KeyVault(...)` literally instead of the secret value:
1. Verify Managed Identity is assigned: `az webapp identity show --name generatorlog-api --resource-group generatorlog-rg`
2. Verify the `Key Vault Secrets User` role is assigned to the identity on the vault
3. Restart the app: `az webapp restart --name generatorlog-api --resource-group generatorlog-rg`

---

## Security Checklist

- ✅ Use HTTPS (automatic on Azure App Service)
- ✅ Store secrets in Azure Key Vault, referenced via Managed Identity
- ✅ Session cookies use `SameSite=None; Secure` in production (cross-origin safe)
- ✅ Enable SSL for database connections (`sslmode=require`)
- ✅ `CORS_ORIGIN` set to exact frontend URL (no wildcard)
- ✅ Use managed identity for Key Vault — no credentials in app settings
- ✅ Rotate `SessionSecret` and API keys regularly via Key Vault secret rotation
- ✅ Set up monitoring and alerts

---

## Optional infrastructure changes

Treat custom domains, paid tiers, or telemetry as separate decisions. For routine releases use the GitHub workflow above; do not recreate resources for a code or documentation update.

## References

- [Azure App Service Documentation](https://docs.microsoft.com/azure/app-service/)
- [Azure Database for PostgreSQL](https://docs.microsoft.com/azure/postgresql/)
- [Neon PostgreSQL Documentation](https://neon.tech/docs)
- [ADR 0002: Database Choice](../adr/0002-postgresql-database-choice.md)
- [Local Deployment Guide](./local-deployment.md)
