import {
  scrypt,
  randomBytes,
  createHash,
  timingSafeEqual,
  type BinaryLike,
  type ScryptOptions,
} from 'node:crypto';
import { promisify } from 'node:util';
import config from '../config.js';

const scryptAsync = promisify(scrypt) as unknown as (
  password: BinaryLike,
  salt: BinaryLike,
  keylen: number,
  options: ScryptOptions
) => Promise<Buffer>;

// Passwords — scrypt, OWASP params: N=32768 r=8 p=1 keylen=64
// maxmem must be set explicitly; Node's default (32 MiB) equals N*128*r exactly, causing failures
const SCRYPT_PARAMS = { N: 32768, r: 8, p: 1, maxmem: 64 * 1024 * 1024 };

export async function hashPassword(password: string): Promise<string> {
  const salt = randomBytes(16).toString('hex');
  const hash = (await scryptAsync(password, salt, 64, SCRYPT_PARAMS)) as Buffer;
  return `${salt}:${hash.toString('hex')}`;
}

export async function verifyPassword(password: string, stored: string): Promise<boolean> {
  const [salt, hash] = stored.split(':');
  const candidate = (await scryptAsync(password, salt, 64, SCRYPT_PARAMS)) as Buffer;
  return timingSafeEqual(candidate, Buffer.from(hash, 'hex'));
}

// API keys — scrypt with derived pepper for computational cost
// Keys are 256-bit random, scrypt ensures consistent computational effort
const API_KEY_SCRYPT_PARAMS = { N: 16384, r: 8, p: 1, maxmem: 64 * 1024 * 1024 }; // Lower N for API performance

function deriveApiKeySalt(): string {
  // Fixed salt (pepper) derived from SESSION_SECRET - consistent across all API keys
  return createHash('sha256').update(config.session.secret + ':api-key-pepper').digest('hex').slice(0, 32);
}

export async function generateApiKey(): Promise<{ raw: string; hash: string; hint: string }> {
  const secret = randomBytes(32).toString('base64url');
  const raw = `gl_${secret}`;
  const salt = deriveApiKeySalt();
  const derivedKey = (await scryptAsync(raw, salt, 64, API_KEY_SCRYPT_PARAMS)) as Buffer;
  const hash = derivedKey.toString('hex');
  const hint = raw.slice(-4);
  return { raw, hash, hint };
}

export async function hashApiKey(raw: string): Promise<string> {
  const salt = deriveApiKeySalt();
  const derivedKey = (await scryptAsync(raw, salt, 64, API_KEY_SCRYPT_PARAMS)) as Buffer;
  return derivedKey.toString('hex');
}

export async function validateApiKey(provided: string, storedHash: string): Promise<boolean> {
  const salt = deriveApiKeySalt();
  const providedKey = (await scryptAsync(provided, salt, 64, API_KEY_SCRYPT_PARAMS)) as Buffer;
  const stored = Buffer.from(storedHash, 'hex');
  return timingSafeEqual(providedKey, stored);
}

// Sessions
export function generateSessionId(): string {
  return randomBytes(32).toString('hex');
}
