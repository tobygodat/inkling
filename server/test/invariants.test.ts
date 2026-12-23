import { describe, expect, it } from "vitest";
import { z } from "zod";
import allTools from "../../mcp/tools.json";
import pkg from "../package.json";
import { ORIGIN, REDIRECT, call, rpc, signIn } from "./signin";

const FORBIDDEN_PARSERS = [
  "pdf-parse",
  "pdfjs-dist",
  "epub",
  "epubjs",
  "jszip",
  "jsdom",
  "cheerio",
  "linkedom",
  "readability",
  "@mozilla/readability",
  "dom-parser",
];

const ToolsList = z.object({
  result: z.object({ tools: z.array(z.object({ name: z.string() })) }),
});

describe("server architecture invariants", () => {
  it("keeps book and HTML-article parsers out of Worker dependencies (10 ms CPU budget)", () => {
    const deps = Object.keys(pkg.dependencies);

    for (const forbidden of FORBIDDEN_PARSERS) {
      expect(deps).not.toContain(forbidden);
    }
  });

  it("leaves draft:read unticked on consent even when requested, and enforces draft:read scope on all writing tools", async () => {
    const registered = await call("/oauth/register", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ client_name: "Test agent", redirect_uris: [REDIRECT], token_endpoint_auth_method: "none" }),
    });

    const { client_id } = z.object({ client_id: z.string() }).parse(await registered.json());

    const consentFor = (scope: string, resource: string) => call(`/authorize?${new URLSearchParams({
      response_type: "code",
      client_id,
      redirect_uri: REDIRECT,
      code_challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
      code_challenge_method: "S256",
      state: "s",
      scope,
      resource,
    })}`);

    // A client that can change and delete must never be described as one that only reads.
    expect(await (await consentFor("sync", `${ORIGIN}/v1`)).text()).toMatch(/change[^<]*delete/u);

    const consent = await consentFor("library:read draft:read", `${ORIGIN}/mcp`);

    expect(consent.status).toBe(200);
    const html = await consent.text();
    const draftBox = html.match(/<input[^>]*value="draft:read"[^>]*>/u);

    expect(draftBox).not.toBeNull();
    expect(draftBox?.[0]).not.toContain("checked");

    const signed = await signIn({ scope: "library:read", tick: ["library:read"] });

    expect(signed.token).toBeDefined();
    const token = signed.token ?? "";

    const listRes = await rpc(token, "tools/list");

    expect(listRes.status).toBe(200);
    const listed = ToolsList.parse(await listRes.json());
    const expectedNames = allTools.map((t) => t.name).filter((n) => n !== "list_highlights");

    expect(listed.result.tools.map((t) => t.name)).toEqual(expectedNames);

    for (const name of ["read_draft", "list_documents", "read_document"]) {
      const denied = await rpc(token, "tools/call", {
        name,
        arguments: name === "read_document" ? { document_id: "1" } : {},
      });

      expect(denied.status).toBe(403);
    }
  });
});
