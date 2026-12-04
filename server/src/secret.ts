// The Readwise token is kept as AES-256-GCM ciphertext under SECRET_KEY, a Worker secret of 32
// random bytes in base64. Reading D1 alone doesn't reveal it.

const ENCODER = new TextEncoder();
const DECODER = new TextDecoder();
const keyCache = new Map<string, Promise<CryptoKey>>();

export const fromBase64 = (text: string) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
const toBase64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));

function key(secretKey: string): Promise<CryptoKey> {
  const cached = keyCache.get(secretKey);

  if (cached) return cached;
  const raw = fromBase64(secretKey);

  if (raw.length !== 32) return Promise.reject(new Error("SECRET_KEY must be 32 bytes in base64."));
  const pending = crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);

  if (keyCache.size >= 16) keyCache.clear();
  keyCache.set(secretKey, pending);

  return pending;
}

/** `<iv>.<ciphertext>`, both base64. */
export async function seal(secretKey: string, plain: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await key(secretKey), ENCODER.encode(plain));

  return `${toBase64(iv)}.${toBase64(new Uint8Array(sealed))}`;
}

export async function open(secretKey: string, sealed: string): Promise<string> {
  const [iv, data] = sealed.split(".");

  if (iv === undefined || data === undefined) throw new Error("A sealed secret is `<iv>.<ciphertext>`.");
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromBase64(iv) }, await key(secretKey), fromBase64(data));

  return DECODER.decode(plain);
}
