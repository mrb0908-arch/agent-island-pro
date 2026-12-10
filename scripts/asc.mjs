#!/usr/bin/env node
// Small App Store Connect API client.
//
//   node scripts/asc.mjs GET 'apps?filter[bundleId]=com.example.app'
//   node scripts/asc.mjs PATCH appStoreVersions/<id> body.json
//   node scripts/asc.mjs GET <full https URL from links.next>
//
// Credentials: see scripts/asc-lib.mjs. The key, the key id, the issuer id
// and the token are never printed. Prints the response JSON; exits 1 on an
// error response.

import fs from "node:fs";
import { asc } from "./asc-lib.mjs";

const [method = "GET", route, bodyFile] = process.argv.slice(2);
if (!route) {
  console.error("usage: asc.mjs METHOD route [body.json]");
  process.exit(2);
}

const r = await asc(method, route, bodyFile ? fs.readFileSync(bodyFile, "utf8") : undefined);
if (!r.ok) {
  console.error(`HTTP ${r.status} ${method} ${r.url}`);
  console.error(r.text.slice(0, 4000));
  process.exit(1);
}
process.stdout.write(r.text || JSON.stringify({ status: r.status }));
process.stdout.write("\n");
