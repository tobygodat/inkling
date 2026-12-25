// Mail as Cloudflare Email Routing hands it to the Worker, and who the owner lets in.

import { env } from "cloudflare:workers";
import { expect } from "vitest";
import { z } from "zod";
import worker from "../src/index";
import { bearer, call, signIn } from "./signin";

export function fakeEmail(options: { from: string; to: string; raw: string; headers?: Record<string, string> }) {
  const bytes = new TextEncoder().encode(options.raw);
  let rejected: string | null = null;
  const headers = new Headers(options.headers);

  const message: ForwardableEmailMessage = {
    from: options.from,
    to: options.to,
    headers,
    canBeForwarded: false,
    raw: new ReadableStream({
      start(controller) {
        controller.enqueue(bytes);
        controller.close();
      },
    }),
    rawSize: bytes.byteLength,
    setReject(reason: string) {
      rejected = reason;
    },
    async forward() {
      return { messageId: "" };
    },
    async reply() {
      return { messageId: "" };
    },
  };

  return { message, rejected: () => rejected };
}

export async function deliver(message: ForwardableEmailMessage) {
  await worker.email(message, env);
}

export async function syncToken() {
  const { token } = await signIn({ scope: "sync offline_access", tick: ["sync"], resource: "http://localhost/v1" });

  return token!;
}

/** What Cloudflare adds above a mail it has checked. */
export const checked = (domain: string, dmarc = "pass") =>
  `Authentication-Results: mx.cloudflare.net; dkim=pass header.d=${domain}; dmarc=${dmarc} header.from=${domain} policy.dmarc=none; spf=pass\r\n`;

let sent = 0;

interface Extra {
  body?: string;
  /** Its Message-ID, when that is not one of its own. */
  id?: string;
  /** The From line, when it says something else than `address`, which is then the envelope's. */
  from?: string;
}

/** A letter from `address`; `proof` is the headers above it. */
export function letter(address: string, subject: string, proof: string, { body = "A quiet week.", id, from }: Extra = {}) {
  sent += 1;
  const messageId = id ?? `<${sent}@letters.example>`;
  const raw = `${proof}From: ${from ?? `"The Letter" <${address}>`}\r\nTo: read@tobygodat.com\r\nSubject: ${subject}\r\nMessage-ID: ${messageId}\r\nContent-Type: text/plain\r\n\r\n${body}\r\n`;

  return fakeEmail({ from: from ? address : `bounce-${sent}@mailer.example`, to: "read@tobygodat.com", raw, headers: { "message-id": messageId } });
}

const Listing = z.object({
  senders: z.array(
    z.object({
      address: z.string(),
      verified: z.boolean(),
      name: z.string(),
      state: z.enum(["waiting", "approved", "blocked"]),
      letters: z.number(),
      subject: z.string().nullable(),
    }),
  ),
  full: z.boolean(),
});

const Library = z.object({
  incoming: z.array(z.object({ id: z.string(), title: z.string(), state: z.string(), source: z.string(), destination: z.string(), url: z.string() })),
});

export const senders = async (token: string) => Listing.parse(await (await call("/v1/newsletters", bearer(token))).json());

export const sender = async (token: string, address: string) => (await senders(token)).senders.filter((s) => s.address === address);

export const inbox = async (token: string) => Library.parse(await (await call("/v1/library", bearer(token))).json()).incoming;

/** The letters let in, those a device has settled too: all of them, or the ones with `title`. */
export const letIn = async (title?: string) => {
  const all = await env.DB.prepare("SELECT title, state FROM incoming").all<{ title: string; state: string }>();

  return all.results.filter((kept) => title === undefined || kept.title === title);
};

export const decide = async (token: string, address: string, state: "approved" | "blocked", verified = true) => {
  const answer = await call("/v1/newsletters", bearer(token, { method: "POST", body: JSON.stringify({ address, verified, state }) }));
  expect(answer.status).toBe(200);

  return Listing.parse(await answer.json());
};
