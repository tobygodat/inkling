// inkling-server: the OAuth authorization server, the remote MCP endpoint at /mcp, the devices' sync
// API under /v1, the Readwise inbox (ADR 0004), and the iPhone builds' signed links under /builds.
// One Worker on Cloudflare's free plan, so every request stays well inside 10 ms of CPU: no book is
// parsed here.

import { OAuthAuthorizationServer, OAuthResourceServer } from "@cloudflare/workers-oauth-provider";
import { authorize, googleCallback } from "./authorize";
import { serveBuilds } from "./builds";
import type { Env, Owner } from "./env";
import { pollFeeds } from "./feeds";
import { Refused, json } from "./http";
import { serveMcp } from "./mcp";
import { receiveNewsletter } from "./newsletter";
import { poll } from "./readwise";
import { serveSave } from "./save";
import { dropExpiredLetters } from "./senders";
import { serveSync } from "./sync";

/** The daily cron that runs the OAuth store's cleanup and drops newsletters nobody let in; must match `triggers.crons` in wrangler.jsonc. */
export const PURGE_CRON = "17 9 * * *";

/** Everything a client can be granted. `offline_access` lets a client stay signed in. */
export const SCOPES = ["library:read", "draft:read", "sync", "offline_access"];

interface Servers {
  url: string;
  auth: OAuthAuthorizationServer<Env>;
  mcp: OAuthResourceServer<Env, Owner>;
  sync: OAuthResourceServer<Env, Owner>;
}

let built: Servers | null = null;

type ResourceHandler = (request: Request, env: Env, ctx: Parameters<typeof serveMcp>[2]) => Promise<Response>;

/** A handler that answers a `Refused` with its status and message. */
const errors = (handler: ResourceHandler) => ({
  fetch: async (request: Request, env: Env, ctx: Parameters<typeof serveMcp>[2]) => {
    try {
      return await handler(request, env, ctx);
    } catch (e) {
      if (e instanceof Refused) return json({ error: e.message }, e.status);
      throw e;
    }
  },
});

/** The issuer is the Worker's own address, which comes from its configuration. */
function servers(env: Env): Servers {
  if (built?.url === env.PUBLIC_URL) return built;
  const url = env.PUBLIC_URL;
  const resources = { mcp: `${url}/mcp`, sync: `${url}/v1` };

  const auth = new OAuthAuthorizationServer<Env>({
    issuer: url,
    resources: [resources.mcp, resources.sync],
    // An MCP client that names no resource is an agent.
    defaultResource: resources.mcp,
    scopesSupported: SCOPES,
    clientRegistrationEndpoint: "/oauth/register",
    clientIdMetadataDocumentEnabled: true,
    // The apps sign in through the system browser sheet and come back on inkling://.
    allowPrivateUseRedirectUris: true,
    // A grant lasts while it is used, and ends after 60 idle days.
    refreshTokenIdleTTL: 60 * 24 * 60 * 60,
  });

  const validate = (requestEnv: Env) => (resource: string, token: string) => auth.validateToken<Owner>(resource, token, requestEnv);

  built = {
    url,
    auth,
    mcp: new OAuthResourceServer<Env, Owner>({
      resourceMetadata: { resource: resources.mcp, authorization_servers: [url], resource_name: "Inkling" },
      requiredScopes: ["library:read"],
      validateToken: validate,
      handler: errors(serveMcp),
    }),
    sync: new OAuthResourceServer<Env, Owner>({
      resourceMetadata: { resource: resources.sync, authorization_servers: [url], resource_name: "Inkling sync" },
      requiredScopes: ["sync"],
      validateToken: validate,
      handler: errors(serveSync),
    }),
  };

  return built;
}

const under = (pathname: string, prefix: string) => pathname === prefix || pathname.startsWith(`${prefix}/`);

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const s = servers(env);
    const { pathname } = new URL(request.url);

    try {
      if (under(pathname, "/mcp") || pathname.startsWith("/.well-known/oauth-protected-resource/mcp")) {
        return await s.mcp.fetch(request, env, ctx);
      }

      if (under(pathname, "/v1") || pathname.startsWith("/.well-known/oauth-protected-resource/v1")) {
        return await s.sync.fetch(request, env, ctx);
      }

      if (under(pathname, "/builds")) return await serveBuilds(request, env);

      if (pathname === "/save") return await serveSave(request, env);

      if (pathname === "/authorize") return await authorize(request, env, s.auth.getOAuthApi(env));

      if (pathname === "/google/callback") return await googleCallback(request, env, s.auth.getOAuthApi(env));

      if (pathname === "/") return new Response("Inkling's server. Connect to it from the app or an agent at /mcp.\n");

      return await s.auth.fetch(request, env, ctx);
    } catch (e) {
      if (e instanceof Refused) return json({ error: e.message }, e.status);
      // A JSON error quotes what it was reading, which may be Google's answer to a sign-in.
      console.error(e instanceof SyntaxError ? "SyntaxError: a reply wasn’t valid JSON" : e);

      return json({ error: "Something went wrong on the server." }, 500);
    }
  },

  async scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    // The OAuth store's cleanup lists KV keys, and the free plan allows 1,000 lists a day, so it
    // runs once a day on its own cron; the polls keep the half-hourly one.
    if (controller.cron === PURGE_CRON) {
      ctx.waitUntil(servers(env).auth.purgeExpiredData(env).then(() => undefined));
      ctx.waitUntil(dropExpiredLetters(env));

      return;
    }

    // Feeds are other people's files, so they go last: one that stops the Worker stops nothing else.
    const readwise = poll(env);
    ctx.waitUntil(readwise);
    ctx.waitUntil(readwise.catch(() => undefined).then(() => pollFeeds(env)));
  },

  // Awaited, so a rejection or an error reaches the sender before Cloudflare says the mail arrived.
  async email(message: ForwardableEmailMessage, env: Env): Promise<void> {
    await receiveNewsletter(message, env);
  },
} satisfies ExportedHandler<Env>;
