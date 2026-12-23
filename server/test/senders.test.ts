import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker, { PURGE_CRON } from "../src/index";
import { isVerified } from "../src/mail-proof";
import { hold } from "../src/senders";
import { checked, decide, deliver, inbox, letter, sender, senders, syncToken } from "./mail";
import { bearer, call } from "./signin";

const from = (value = "Ana <ana@shore.example>") => ({ key: "from", value });
const results = (value: string) => ({ key: "authentication-results", value });
const files = async () => (await env.FILES.list({ prefix: "incoming/" })).keys.length;

/** The same sender with proof and without. */
const both = async (address: string) => {
  await deliver(letter(address, `${address} proven`, checked("both.example")).message);
  await deliver(letter(address, `${address} claimed`, "").message);
};

const heavy = (n: number) =>
  deliver(letter(`heavy${n}@flood.example`, "Heavy", checked("flood.example"), { body: "x".repeat(1000 * 1024) }).message);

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
    ["a group in From", [good, from("ana: eve@evil.example;")], false],
    ["another address in From", [good, from("Eve <eve@evil.example>")], false],
    ["two addresses in From", [good, from("ana@shore.example, eve@evil.example")], false],
  ])("%s", (_, headers, verified) => {
    expect(isVerified(headers, "ana@shore.example")).toBe(verified);
  });
});

describe("senders waiting for the owner", () => {
  it("holds a new sender's letters, and approving lets in those and the ones after", async () => {
    const token = await syncToken();
    const address = "ana@shore.example";
    const first = letter(address, "First letter", checked("shore.example"), { body: "The tide came in." });
    await deliver(first.message);
    await deliver(letter("Ana@Shore.example", "Second letter", checked("shore.example")).message);

    expect(first.rejected()).toBeNull();
    expect(await inbox(token)).toEqual([]);
    expect(await sender(token, address)).toEqual([
      { address, verified: true, name: "The Letter", state: "waiting", letters: 2, subject: "Second letter" },
    ]);

    // Nothing hands out a letter that still waits.
    const { results: kept } = await env.DB.prepare("SELECT id FROM newsletter_held WHERE address = ?").bind(address).all<{ id: string }>();
    expect((await call(`/v1/incoming/${kept[0]!.id}/file`, bearer(token))).status).toBe(404);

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

    // Nor does a From line without an address borrow the approved one from the envelope.
    await deliver(letter(address, "Group issue", "Authentication-Results: mx.cloudflare.net; dmarc=pass\r\n", { from: "x: eve@evil.example;" }).message);
    expect((await inbox(token)).map((i) => i.title)).not.toContain("Group issue");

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

  it("tells copies of one Message-ID apart by who sent them", async () => {
    const token = await syncToken();
    const same = { id: "<shared@letters.example>" };
    await deliver(letter("a@copy.example", "From A", checked("copy.example"), same).message);
    await deliver(letter("b@copy.example", "From a forger", "", same).message);
    await deliver(letter("b@copy.example", "From B", checked("copy.example"), same).message);
    await decide(token, "a@copy.example", "approved");
    await decide(token, "b@copy.example", "approved");
    const titles = (await inbox(token)).map((i) => i.title);
    expect(titles).toEqual(expect.arrayContaining(["From A", "From B"]));
    expect(titles).not.toContain("From a forger");

    // Approved without proof, both are let in, and the real one is the one kept.
    await deliver(letter("c@copy.example", "Claims to be C", "", same).message);
    await deliver(letter("c@copy.example", "From C", checked("copy.example"), same).message);
    await decide(token, "c@copy.example", "approved", false);
    const later = (await inbox(token)).map((i) => i.title);
    expect(later).toContain("From C");
    expect(later).not.toContain("Claims to be C");
  });

  it("takes an approved letter again when its file couldn't be stored, and never brings back one a device has", async () => {
    const token = await syncToken();
    const address = "slow@store.example";
    await decide(token, address, "approved");

    const send = (store: Pick<KVNamespace, "put">) =>
      worker.email(letter(address, "Kept", checked("store.example"), { id: "<kept@store.example>" }).message, { ...env, FILES: { ...env.FILES, ...store } });

    const kept = async () => (await inbox(token)).filter((i) => i.title === "Kept");

    await expect(send({ put: () => Promise.reject(new Error("No writes left today.")) })).rejects.toThrow("No writes left");
    expect(await kept()).toMatchObject([{ state: "failed" }]);

    // The copy sent again is slow to store, and a device has another by the time it is.
    await send({
      put: async () => {
        await env.DB.prepare("UPDATE incoming SET state = 'imported' WHERE title = 'Kept'").run();
      },
    });
    expect(await kept()).toMatchObject([{ state: "imported" }]);
  });

  it("doesn't keep a letter waiting for a decision just made", async () => {
    const token = await syncToken();
    const just = { address: "just@decided.example", verified: true };
    const late = { id: "late", name: "J", subject: "Late", published: "", url: "", dedupKey: "late", html: "<p>", bytes: 3 };
    await decide(token, just.address, "approved", false);
    expect(await hold(env, just, late)).toBe(false);
    await decide(token, just.address, "blocked", true);
    expect(await hold(env, just, late)).toBe(false);
  });

  it("decides for the letters waiting as for the ones to come", async () => {
    const token = await syncToken();
    // Approved without proof, a sender is approved with it too.
    await both("yes@both.example");
    await decide(token, "yes@both.example", "approved", false);
    expect(await sender(token, "yes@both.example")).toMatchObject([{ verified: false, state: "approved" }]);
    expect((await inbox(token)).filter((i) => i.title.startsWith("yes@"))).toHaveLength(2);

    // Blocked with proof, its address is blocked for anyone.
    await both("no@both.example");
    await decide(token, "no@both.example", "blocked");
    expect(await sender(token, "no@both.example")).toMatchObject([{ verified: true, state: "blocked" }]);
    const claimed = letter("no@both.example", "Claimed again", "");
    await deliver(claimed.message);
    expect(claimed.rejected()).not.toBeNull();
  });

  it("keeps what a stranger can store small, and puts the rest off instead of losing it", async () => {
    const token = await syncToken();
    const before = await files();
    const now = async (address: string) => (await sender(token, address))[0];

    // One too large to keep is asked for again, so it arrives once its sender is approved.
    const address = "big@flood.example";
    const huge = () => deliver(letter(address, "Huge", checked("flood.example"), { body: "x".repeat(1024 * 1024), id: "<huge@flood.example>" }).message);
    await expect(huge()).rejects.toThrow();
    await expect(huge()).rejects.toThrow();
    expect(await now(address)).toMatchObject({ state: "waiting", letters: 0, subject: "Huge" });
    await decide(token, address, "approved");
    expect((await inbox(token)).map((i) => i.title)).not.toContain("Huge");
    await huge();
    expect((await inbox(token)).find((i) => i.title === "Huge")).toMatchObject({ state: "waiting" });
    expect(await files()).toBe(before + 1);

    const one = "daily@flood.example";

    for (let n = 0; n < 10; n += 1) await deliver(letter(one, `Day ${n}`, checked("flood.example")).message);
    await expect(deliver(letter(one, "Day 10", checked("flood.example")).message)).rejects.toThrow();
    expect(await now(one)).toMatchObject({ letters: 10 });

    // Mail without proof shares one limit, which leaves room for a new sender with it, and all of it stays out of FILES.
    const claimed = async () => (await senders(token)).senders.filter((s) => !s.verified).reduce((n, s) => n + s.letters, 0);
    const room = 50 - (await claimed());
    const flood = await Promise.allSettled(Array.from({ length: room + 5 }, (_, n) => deliver(letter(`a${n}@flood.example`, "Hello", "").message)));
    expect(flood.filter((sent) => sent.status === "rejected")).toHaveLength(5);
    expect(await claimed()).toBe(50);
    expect((await senders(token)).full).toBe(true);
    await deliver(letter("new@flood.example", "Hello", checked("flood.example")).message);
    expect(await now("new@flood.example")).toMatchObject({ letters: 1 });
    expect(await files()).toBe(before + 1);

    // So do bytes.
    for (let n = 0; n < 12; n += 1) await heavy(n);

    await expect(heavy(12)).rejects.toThrow();
    await deliver(letter(address, "Still arrives", checked("flood.example")).message);
    expect((await inbox(token)).map((i) => i.title)).toContain("Still arrives");

    // What nobody decided on goes after 30 days; what was approved stays until a device has it.
    await decide(token, one, "approved");
    await env.DB.prepare("UPDATE newsletter_held SET received_at = received_at - ? WHERE address <> 'new@flood.example'").bind(31 * 24 * 60 * 60 * 1000).run();
    const ctx = createExecutionContext();
    await worker.scheduled({ cron: PURGE_CRON, scheduledTime: Date.now(), noRetry() {} }, env, ctx);
    await waitOnExecutionContext(ctx);
    expect((await senders(token)).senders.filter((s) => s.state === "waiting").map((s) => s.address)).toEqual(["new@flood.example"]);
    const day = (await inbox(token)).find((i) => i.title === "Day 3")!;
    expect((await call(`/v1/incoming/${day.id}/file`, bearer(token))).status).toBe(200);
  }, 60_000);

  it("limits an approved sender whose mail can't be verified, since anyone can use its address", async () => {
    const token = await syncToken();
    const address = "old@plain.example";
    await deliver(letter(address, "Plain", "").message);
    await decide(token, address, "approved", false);
    const today = async () => (await inbox(token)).length;

    // Letters that arrive together can't pass the limit together, and those turned away cost no writes to FILES.
    const [had, stored] = [await today(), await files()];
    const burst = await Promise.allSettled(Array.from({ length: 60 }, (_, n) => deliver(letter(address, `Plain ${n}`, "").message)));
    expect(burst.filter((sent) => sent.status === "fulfilled")).toHaveLength(50 - had);
    expect(await today()).toBe(50);
    expect((await files()) - stored).toBe(50 - had);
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
