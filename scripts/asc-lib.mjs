// Shared App Store Connect API access for scripts/asc.mjs and
// scripts/asc-screenshots.mjs.
//
// It signs a short-lived ES256 token with the team's App Store Connect API
// key, the same key the release script notarizes with:
//   ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8 (or ASC_KEY_PATH)
//   ~/.config/team/asc/issuer.txt                      (or ASC_ISSUER_ID)
// The key, the key id, the issuer id and the token are never printed.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";

const API = "https://api.appstoreconnect.apple.com/";

function credentials() {
  const keyDir = path.join(os.homedir(), ".appstoreconnect", "private_keys");
  const keyPath =
    process.env.ASC_KEY_PATH ||
    path.join(keyDir, fs.readdirSync(keyDir).filter((f) => /^AuthKey_[A-Za-z0-9]+\.p8$/.test(f)).sort()[0] || "missing");
  const keyId = process.env.ASC_KEY_ID || path.basename(keyPath, ".p8").replace(/^AuthKey_/, "");
  const issuer = (
    process.env.ASC_ISSUER_ID ||
    fs.readFileSync(path.join(os.homedir(), ".config", "team", "asc", "issuer.txt"), "utf8")
  ).trim();
  return { keyId, issuer, privateKey: crypto.createPrivateKey(fs.readFileSync(keyPath)) };
}

const creds = credentials();

function token() {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const unsigned =
    b64({ alg: "ES256", kid: creds.keyId, typ: "JWT" }) +
    "." +
    b64({ iss: creds.issuer, iat: now - 5, exp: now + 15 * 60, aud: "appstoreconnect-v1" });
  const sig = crypto.sign("sha256", Buffer.from(unsigned), { key: creds.privateKey, dsaEncoding: "ieee-p1363" }).toString("base64url");
  return unsigned + "." + sig;
}

/** Removes the issuer id and key id from text before it is shown. */
export const scrub = (s) => s.split(creds.issuer).join("[issuer]").split(creds.keyId).join("[key id]");

export function apiURL(route) {
  return /^https:\/\//.test(route) ? route : API + route.replace(/^\//, "").replace(/^(?!v\d+\/)/, "v1/");
}

/**
 * Sends one request. `body` is an object or a JSON string. Returns
 * { status, ok, json, text }; never sends the token to another host.
 */
export async function asc(method, route, body) {
  const url = apiURL(route);
  if (!url.startsWith(API)) throw new Error("refusing to send the token to another host");
  const res = await fetch(url, {
    method,
    signal: AbortSignal.timeout(120000),
    headers: { Authorization: "Bearer " + token(), "Content-Type": "application/json" },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
  const text = scrub(await res.text());
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { /* not JSON */ }
  return { status: res.status, ok: res.ok, json, text, url: url.slice(API.length - 1) };
}

/** Like asc(), but throws on an error response. Returns the parsed JSON. */
export async function ascOrThrow(method, route, body) {
  const r = await asc(method, route, body);
  if (!r.ok) throw new Error(`HTTP ${r.status} ${method} ${r.url}\n${r.text.slice(0, 4000)}`);
  return r.json;
}
