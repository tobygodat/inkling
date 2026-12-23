import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker, { PURGE_CRON } from "../src/index";
import { isVerified } from "../src/mail-proof";
import { checked, decide, deliver, inbox, letter, sender, senders, syncToken } from "./mail";
import { bearer, call } from "./signin";

const from = (value = "Ana <ana@shore.example>") => ({ key: "from", value });
const results = (value: string) => ({ key: "authentication-results", value });
const files = async () => (await env.FILES.list({ prefix: "incoming/" })).keys.length;

describe("who a mail is from", () => {
  const good = results("mx.cloudflare.net; dkim=pass header.d=shore.example; dmarc=pass header.from=shore.example; spf=pass");

  it.each([
    ["Cloudflare's pass for the From domain", [good, from()], true],
    ["a pass with no domain beside it", [results("mx.cloudflare.net; spf=pass; dkim=pass; dmarc=pass"), from()], true],
    ["no result", [from()], false],
    ["a failed check", [results("mx.cloudflare.net; dmarc=fail header.from=shore.example"), from()], false],
    ["a domain with no policy", [results("mx.cloudflare.net; dkim=pass header.d=shore.example; dmarc=none"), from()], false],
    ["another server's result", [results("mx.evil.example; dmarc=pass header.from=shore.example"), from()], false],
    ["the sender's own copy under Cloudflare's", [results("mx.cloudflare.net; dmarc=fail"), good, from()], false],
    ["a pass for another domain", [results("mx.cloudflare.net; dmarc=pass header.from=evil.example"), from()], false],
    ["a pass in a comment", [results("mx.cloudflare.net; spf=pass (x; dmarc=pass header.from=shore.example)"), from()], false],
    ["a pass in quotes", [results('mx.cloudflare.net; spf=pass smtp.mailfrom="x; dmarc=pass"@evil.example'), from()], false],
    ["a second dmarc result", [results("mx.cloudflare.net; spf=pass smtp.mailfrom=x; dmarc=pass; dmarc=fail"), from()], false],
    ["a comment left open", [results("mx.cloudflare.net; dmarc=pass (header.from=shore.example"), from()], false],
    ["two From lines", [good, from(), from("Eve <eve@evil.example>")], false],
    ["two addresses in From", [good, from("ana@shore.example, eve@evil.example")], false],
  ])("%s", (_, headers, verified) => {
    expect(isVerified(headers, "ana@shore.example")).toBe(verified);
  });
});

describe("senders waiting for the owner", () => {
  it("holds a new sender's letters, and approving lets in those and the ones after", async () => {
    const token = await syncToken();
    const address = "ana@shore.example";
    const first = letter(address, "First letter", checked("shore.example"), "The tide came in.");
    await deliver(first.message);
    await deliver(letter("Ana@Shore.example", "Second letter", checked("shore.example")).message);

    expect(first.rejected()).toBeNull();
    expect(await inbox(token)).toEqual([]);
    expect(await sender(token, address)).toEqual([
      { address, verified: true, name: "The Letter", state: "waiting", letters: 2, subject: "Second letter" },
    ]);

    const after = await decide(token, address, "approved");
    expect(after.senders.find((s) => s.address === address)).toMatchObject({ state: "approved", letters: 0 });
    const released = await inbox(token);
    expect(released.map((i) => i.title).toSorted()).toEqual(["First letter", "Second letter"]);
    const one = released.find((i) => i.title === "First letter")!;
    expect(one).toMatchObject({ state: "waiting", source: "newsletter", destination: "inbox" });
    expect(one.url).toMatch(/^https:\/\/tobygodat\.com\/newsletters\/[0-9a-f]{64}$/u);
    expect(await (await call(`/v1/incoming/${one.id}/file`, bearer(token))).text()).toContain("<p>The tide came in.</p>");

    // A device has it, so the server lets go of its copy.
    await call(`/v1/incoming/${one.id}`, bearer(token, { method: "POST", body: JSON.stringify({ state: "imported", book_id: "ab".repeat(32) }) }));
    expect((await call(`/v1/incoming/${one.id}/file`, bearer(token))).status).toBe(404);

    await deliver(letter(address, "Third letter", checked("shore.example")).message);
    expect((await inbox(token)).map((i) => i.title)).toContain("Third letter");
  });

  it("holds mail that only claims to be from an approved sender, and blocks for good", async () => {
    const token = await syncToken();
    const address = "editor@paper.example";
    await deliver(letter(address, "Real issue", checked("paper.example")).message);
    await decide(token, address, "approved");

    await deliver(letter(address, "Forged issue", "").message);
    await deliver(letter(address, "Failed issue", checked("paper.example", "fail")).message);
    expect((await inbox(token)).map((i) => i.title)).not.toContain("Forged issue");
    expect((await sender(token, address)).find((s) => !s.verified)).toMatchObject({ state: "waiting", letters: 2 });

    // Blocking the forger deletes its letters and leaves the real sender alone.
    await decide(token, address, "blocked", false);
    const forged = letter(address, "Forged again", "");
    await deliver(forged.message);
    expect(forged.rejected()).not.toBeNull();
    expect((await sender(token, address)).find((s) => !s.verified)).toMatchObject({ state: "blocked", letters: 0 });
    await deliver(letter(address, "Next issue", checked("paper.example")).message);
    expect((await inbox(token)).map((i) => i.title)).toContain("Next issue");

    // Blocking the real one stops both.
    await decide(token, address, "blocked");
    const real = letter(address, "Last issue", checked("paper.example"));
    await deliver(real.message);
    expect(real.rejected()).not.toBeNull();
    const titles = (await inbox(token)).map((i) => i.title);
    expect(titles).not.toContain("Last issue");
    expect(titles).not.toContain("Forged again");
  });

  it("keeps what a stranger can store small, and puts the rest off instead of losing it", async () => {
    const token = await syncToken();
    const before = await files();
    const address = "big@flood.example";
    await deliver(letter(address, "Huge", checked("flood.example"), "x".repeat(1024 * 1024)).message);
    const stored = await env.DB.prepare("SELECT html FROM newsletter_held WHERE address = ?").bind(address).first();
    expect(stored).toEqual({ html: null });
    await decide(token, address, "approved");
    expect((await inbox(token)).find((i) => i.title === "Huge")).toMatchObject({ state: "too_large" });

    const one = "daily@flood.example";

    for (let n = 0; n < 10; n += 1) await deliver(letter(one, `Day ${n}`, checked("flood.example")).message);
    await expect(deliver(letter(one, "Day 10", checked("flood.example")).message)).rejects.toThrow();
    expect(await sender(token, one)).toMatchObject([{ letters: 10 }]);

    // Many addresses share one limit, and approved senders are not held up by it.
    const held = async () => (await senders(token)).senders.reduce((n, s) => n + s.letters, 0);

    for (let n = await held(); n < 100; n += 1) await deliver(letter(`a${n}@flood.example`, "Hello", "").message);
    expect((await senders(token)).full).toBe(true);
    await expect(deliver(letter("late@flood.example", "Hello", "").message)).rejects.toThrow();
    expect(await held()).toBe(100);
    expect(await files()).toBe(before);
    await deliver(letter(address, "Still arrives", checked("flood.example")).message);
    expect((await inbox(token)).map((i) => i.title)).toContain("Still arrives");

    // What nobody decided on goes after 30 days.
    await env.DB.prepare("UPDATE newsletter_held SET received_at = received_at - ? WHERE address <> ?").bind(31 * 24 * 60 * 60 * 1000, one).run();
    const ctx = createExecutionContext();
    await worker.scheduled({ cron: PURGE_CRON, scheduledTime: Date.now(), noRetry() {} }, env, ctx);
    await waitOnExecutionContext(ctx);
    expect(await held()).toBe(10);
  }, 60_000);

  it("limits an approved sender whose mail can't be verified, since anyone can use its address", async () => {
    const token = await syncToken();
    const address = "old@plain.example";
    await deliver(letter(address, "Plain", "").message);
    await decide(token, address, "approved", false);
    const today = async () => (await inbox(token)).length;

    for (let n = await today(); n < 50; n += 1) await deliver(letter(address, `Plain ${n}`, "").message);
    await expect(deliver(letter(address, "One too many", "").message)).rejects.toThrow();
    expect(await today()).toBe(50);
    // Once it can be verified, it is the same sender and there is no limit.
    await deliver(letter(address, "Verified now", checked("plain.example")).message);
    expect(await today()).toBe(51);
  }, 60_000);

  it("turns down a decision it can't read", async () => {
    const token = await syncToken();
    const answer = await call("/v1/newsletters", bearer(token, { method: "POST", body: JSON.stringify({ address: "ana@shore.example", state: "approved" }) }));
    expect(answer.status).toBe(400);
  });
});
