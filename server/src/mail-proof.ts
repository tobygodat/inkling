// Whether a mail is from the domain it says. Anyone can write any address in From, so this goes by
// the `Authentication-Results` header Cloudflare adds before the Worker runs:
// https://developers.cloudflare.com/email-service/api/route-emails/email-handler/#authentication-results
// A pass proves the domain and not the person: whoever runs a domain can use every address on it.

import { addressParser } from "postal-mime";

const CLOUDFLARE = "mx.cloudflare.net";

/** The header's parts between semicolons, without comments and quoted words, which a sender can choose. */
function parts(value: string): string[] | null {
  const found = [""];
  let comments = 0;
  let quoted = false;

  for (let i = 0; i < value.length; i += 1) {
    const c = value.charAt(i);

    if (c === "\\" && (quoted || comments > 0)) i += 1;
    else if (quoted) quoted = c !== '"';
    else if (c === "(") comments += 1;
    else if (c === ")") comments -= 1;
    else if (comments > 0) continue;
    else if (c === '"') quoted = true;
    else if (c === ";") found.push("");
    else found[found.length - 1] += c;

    if (comments < 0) return null;
  }

  return quoted || comments > 0 ? null : found.map((part) => part.trim());
}

/** `headers` are the mail's own, first to last. The pass is for `address` only if From names it and no one else. */
export function isVerified(headers: readonly { key: string; value: string }[], address: string): boolean {
  const from = headers.filter((h) => h.key.trim() === "from");
  const writers = from.flatMap((h) => addressParser(h.value, { flatten: true }));

  if (from.length !== 1 || writers.length !== 1 || writers[0]?.address?.trim().toLowerCase() !== address) return false;

  // Only the first is Cloudflare's: one further down came with the mail.
  const results = parts(headers.find((h) => h.key === "authentication-results")?.value ?? "");

  if (results?.[0]?.split(/\s/u)[0]?.toLowerCase() !== CLOUDFLARE) return false;
  const dmarc = results.slice(1).filter((part) => /^dmarc\b/iu.test(part));

  if (dmarc.length !== 1 || !/^dmarc\s*=\s*pass(?:\s|$)/iu.test(dmarc[0] ?? "")) return false;
  const domain = address.slice(address.lastIndexOf("@") + 1);

  return [...(dmarc[0] ?? "").matchAll(/\bheader\.from\s*=\s*(\S+)/giu)].every((m) => m[1]?.toLowerCase() === domain);
}
