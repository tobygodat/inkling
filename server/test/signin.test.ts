import { describe, expect, it, vi } from "vitest";
import { z } from "zod";
import { REDIRECT, call, rpc, signIn, tool } from "./signin";

describe("signing in", () => {
  it("challenges a request with no token, pointing at the resource's metadata", async () => {
    const response = await call("/mcp", { method: "POST", body: "{}" });
    expect(response.status).toBe(401);
    expect(response.headers.get("www-authenticate")).toContain("/.well-known/oauth-protected-resource/mcp");

    const metadata = z
      .object({ registration_endpoint: z.string(), scopes_supported: z.array(z.string()) })
      .parse(await (await call("/.well-known/oauth-authorization-server")).json());

    expect(metadata.registration_endpoint).toBe("http://localhost/oauth/register");
    expect(metadata.scopes_supported).toEqual(["library:read", "draft:read", "sync", "offline_access"]);
  });

  it("gives the owner a token with only the scopes they ticked, and the draft needs its own", async () => {
    const signed = await signIn({ scope: "library:read draft:read", tick: ["library:read"] });
    expect(signed.landed.origin + signed.landed.pathname).toBe(REDIRECT);
    expect(signed.landed.searchParams.get("state")).toBe("client-state");
    expect(signed.scope).toBe("library:read");

    const hello = await (await rpc(signed.token!, "initialize", { protocolVersion: "2025-06-18", capabilities: {} })).json<{
      result: { protocolVersion: string };
    }>();

    expect(hello.result.protocolVersion).toBe("2025-06-18");
    expect((await tool(signed.token!, "list_books")).text).toBe("[]");

    const draft = await rpc(signed.token!, "tools/call", { name: "read_draft", arguments: {} });
    expect(draft.status).toBe(403);
    expect(draft.headers.get("www-authenticate")).toContain("draft:read");

    const sync = await call("/v1/library", { headers: { authorization: `Bearer ${signed.token}` } });
    // An agent's token is for /mcp, not the devices' API.
    expect(sync.status).toBe(401);
  });

  it("sends anyone else back to the client refused", async () => {
    const signed = await signIn({ scope: "library:read", tick: ["library:read"], email: "stranger@example.com" });
    expect(signed.token).toBeUndefined();
    expect(signed.landed.searchParams.get("error")).toBe("access_denied");
  });

  it("answers the protocol's own requests and errors", async () => {
    const { token } = await signIn({ scope: "library:read", tick: ["library:read"] });
    const tools = await (await rpc(token!, "tools/list")).json<{ result: { tools: { name: string }[] } }>();
    expect(tools.result.tools.map((t) => t.name)).toEqual(["list_books", "read_book", "search_library", "read_draft", "list_documents", "read_document"]);
    const unknown = await (await rpc(token!, "resources/list")).json<{ error: { code: number } }>();
    expect(unknown.error.code).toBe(-32601);

    const notification = await call("/mcp", {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }),
    });

    expect(notification.status).toBe(202);
  });

  it("logs a reply from Google it can't read without quoting it", async () => {
    const logged = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const signed = await signIn({ scope: "library:read", tick: ["library:read"], googleReply: "secret-token" });
    expect(signed.token).toBeUndefined();
    expect(logged).toHaveBeenCalledOnce();
    expect(String(logged.mock.calls[0])).not.toContain("secret");
    logged.mockRestore();
  });
});
