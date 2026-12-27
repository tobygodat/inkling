// The Worker's sync routes without the sign-in, which compare/sync/worker-test.mjs covers.
import { Refused, json } from "../../../server/src/http";
import { serveSync } from "../../../server/src/sync";

export default {
  async fetch(request: Request, env: never): Promise<Response> {
    try {
      return await serveSync(request, env, { auth: { scope: ["sync"] } } as never);
    } catch (e) {
      if (e instanceof Refused) return json({ error: e.message }, e.status);
      throw e;
    }
  },
};
