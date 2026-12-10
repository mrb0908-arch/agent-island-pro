#!/usr/bin/env node
// Small App Store Connect API client.
//
//   node scripts/asc.mjs GET 'apps?filter[bundleId]=com.example.app'
//   node scripts/asc.mjs PATCH appStoreVersions/<id> body.json
//   node scripts/asc.mjs GET <full https URL from links.next>
//
// It signs a short-lived ES256 token with the team's App Store Connect API
// key, the same key the release script notarizes with:
//   ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8 (or ASC_KEY_PATH)
//   ~/.config/team/asc/issuer.txt                      (or ASC_ISSUER_ID)
// The key, the key id, the issuer id and the token are never printed.
// Prints the response JSON; exits 1 on an error response.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";

const [method = "GET", route, bodyFile] = process.argv.slice(2);
if (!route) {
  console.error("usage: asc.mjs METHOD route [body.json]");
  process.exit(2);
}

const keyDir = path.join(os.homedir(), ".appstoreconnect", "private_keys");
const keyPath =
  process.env.ASC_KEY_PATH ||
  path.join(keyDir, fs.readdirSync(keyDir).filter((f) => /^AuthKey_[A-Za-z0-9]+\.p8$/.test(f)).sort()[0] || "missing");
const keyId = process.env.ASC_KEY_ID || path.basename(keyPath, ".p8").replace(/^AuthKey_/, "");
const issuer = (
  process.env.ASC_ISSUER_ID ||
  fs.readFileSync(path.join(os.homedir(), ".config", "team", "asc", "issuer.txt"), "utf8")
).trim();
const privateKey = crypto.createPrivateKey(fs.readFileSync(keyPath));

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
const now = Math.floor(Date.now() / 1000);
const unsigned =
  b64({ alg: "ES256", kid: keyId, typ: "JWT" }) +
  "." +
  b64({ iss: issuer, iat: now - 5, exp: now + 15 * 60, aud: "appstoreconnect-v1" });
const sig = crypto.sign("sha256", Buffer.from(unsigned), { key: privateKey, dsaEncoding: "ieee-p1363" }).toString("base64url");

const url = /^https:\/\//.test(route) ? route : "https://api.appstoreconnect.apple.com/" + route.replace(/^\//, "").replace(/^(?!v\d+\/)/, "v1/");
if (!url.startsWith("https://api.appstoreconnect.apple.com/")) {
  console.error("refusing to send the token to another host");
  process.exit(2);
}
const res = await fetch(url, {
  method,
  signal: AbortSignal.timeout(120000),
  headers: { Authorization: "Bearer " + unsigned + "." + sig, "Content-Type": "application/json" },
  body: bodyFile ? fs.readFileSync(bodyFile, "utf8") : undefined,
});
const text = await res.text();
const scrub = (s) => s.split(issuer).join("[issuer]").split(keyId).join("[key id]");
if (!res.ok) {
  console.error(`HTTP ${res.status} ${method} ${url.replace(/^https:\/\/api\.appstoreconnect\.apple\.com/, "")}`);
  console.error(scrub(text).slice(0, 4000));
  process.exit(1);
}
process.stdout.write(text ? scrub(text) : JSON.stringify({ status: res.status }));
process.stdout.write("\n");
