import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig(async () => ({
  resolve: {alias:[
    {find:/^\.\.\/src\/(google|index|readwise|highlights|http|feeds|newsletter|fetch|mail-proof|senders)$/,replacement:process.cwd()+"/worker.js"},
    {find:"@cloudflare/workers-oauth-provider",replacement:process.cwd()+"/node_modules/@cloudflare/workers-oauth-provider/dist/oauth-provider.js"},
    {find:"postal-mime",replacement:process.cwd()+"/node_modules/postal-mime/src/postal-mime.js"},
    {find:"zod",replacement:process.cwd()+"/node_modules/zod/index.js"}
  ]},
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.jsonc" },
      miniflare: {
        bindings: {
          PUBLIC_URL: "http://localhost",
          TEST_MIGRATIONS: await readD1Migrations("../../server/migrations"),
          // Test values only. Production secrets are set with `wrangler secret put`.
          SECRET_KEY: "dGVzdC1rZXktdGVzdC1rZXktdGVzdC1rZXktdGVzdC0=",
          // Mixed case, as someone might type it: Google's email is compared in lower case.
          OWNER_EMAIL: "Owner@Example.com",
          GOOGLE_CLIENT_ID: "test-client.apps.googleusercontent.com",
          GOOGLE_CLIENT_SECRET: "test-secret",
          BUILD_UPLOAD_TOKEN: "test-upload-token",
          SAVE_TOKEN: "test-save-token",
          NEWSLETTER_ADDRESS: "read@tobygodat.com",
          SEED: process.env.SEED ?? "1337",
        },
      },
    }),
  ],
  test: { fileParallelism:false, /* Folders of notes are only in the deployed Worker, server/. */ include:["../../server/test/!(notes).test.ts","*.test.js","../compare/server/*.test.js"], setupFiles: ["../../server/test/setup.ts"] },
}));
