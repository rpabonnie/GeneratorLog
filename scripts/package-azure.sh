#!/usr/bin/env bash
# Build deployment archives only; this script does not contact Azure.
set -euo pipefail
if [[ $# -ne 1 || -z "${VITE_API_URL:-}" ]]; then
  printf '%s\n' 'Usage: VITE_API_URL=https://<api-host> scripts/package-azure.sh <output-directory>' >&2
  exit 2
fi
# Validate and normalize the one origin used in both app code and the CSP.
VITE_API_URL=$(node --input-type=module <<'JS'
const url = new URL(process.env.VITE_API_URL);
const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
if ((url.protocol !== 'https:' && !(url.protocol === 'http:' && loopback)) ||
    url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
  throw new Error('VITE_API_URL must be an HTTPS origin, or a local HTTP origin for tests.');
}
console.log(url.origin);
JS
)
export VITE_API_URL
mkdir -p -- "$1"
output=$(cd -- "$1" && pwd)
for archive in generatorlog-api.zip generatorlog-web.zip; do
  if [[ -e "$output/$archive" ]]; then
    printf 'Refusing to overwrite %s\n' "$output/$archive" >&2
    exit 2
  fi
done
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd -- "$root"
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
# Compile into fresh staging so removed source files cannot leave old JS in the ZIP.
pnpm --filter generatorlog-backend exec tsc --outDir "$stage/backend-dist"
pnpm --filter frontend run build
pnpm --filter generatorlog-backend deploy --prod --ignore-scripts --node-linker hoisted "$stage/api"
pnpm --filter generatorlog-azure-frontend deploy --prod --ignore-scripts --node-linker hoisted "$stage/web"
cp -R "$stage/backend-dist" "$stage/api/dist"
cp -R frontend/dist "$stage/web/dist"
node --input-type=module - "$stage/web/dist/serve.json" <<'JS'
import { readFileSync, writeFileSync } from 'node:fs';
const file = process.argv[2];
const config = JSON.parse(readFileSync(file, 'utf8'));
const csp = config.headers.flatMap(rule => rule.headers)
  .find(header => header.key.toLowerCase() === 'content-security-policy');
if (!csp || !/(^|; )connect-src [^;]+/.test(csp.value)) {
  throw new Error('Expected a connect-src CSP directive.');
}
csp.value = csp.value.replace(/(^|; )connect-src [^;]+/,
  (_, prefix) => prefix + "connect-src 'self' " + process.env.VITE_API_URL);
writeFileSync(file, JSON.stringify(config, null, 2) + '\n');
JS
(cd -- "$stage/api" && zip -qr "$stage/generatorlog-api.zip" dist node_modules package.json -x '*.map')
(cd -- "$stage/web" && zip -qr "$stage/generatorlog-web.zip" dist node_modules package.json -x '*.map')
mv -n -- "$stage"/generatorlog-{api,web}.zip "$output/"
