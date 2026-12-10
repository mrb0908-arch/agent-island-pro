#!/usr/bin/env node
// Replaces the Mac screenshots of one App Store version localization.
//
//   node scripts/asc-screenshots.mjs <appStoreVersionLocalization id> screenshots/*.png
//
// Mac App Store screenshots are 16:10 PNGs: 1280×800, 1440×900, 2560×1600 or
// 2880×1800. They appear in the order given. Existing screenshots in the set
// are deleted first.

import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { ascOrThrow } from "./asc-lib.mjs";

const [localization, ...files] = process.argv.slice(2);
if (!localization || files.length === 0) {
  console.error("usage: asc-screenshots.mjs <localization id> <png>...");
  process.exit(2);
}

const sets = await ascOrThrow("GET", `appStoreVersionLocalizations/${localization}/appScreenshotSets`);
let set = sets.data.find((s) => s.attributes.screenshotDisplayType === "APP_DESKTOP");
if (!set) {
  set = (await ascOrThrow("POST", "appScreenshotSets", {
    data: {
      type: "appScreenshotSets",
      attributes: { screenshotDisplayType: "APP_DESKTOP" },
      relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: localization } } },
    },
  })).data;
  console.log("Created the Mac screenshot set");
}

const existing = await ascOrThrow("GET", `appScreenshotSets/${set.id}/appScreenshots`);
for (const shot of existing.data) {
  await ascOrThrow("DELETE", `appScreenshots/${shot.id}`);
  console.log(`Deleted ${shot.attributes.fileName}`);
}

const uploaded = [];
for (const file of files) {
  const bytes = fs.readFileSync(file);
  const name = path.basename(file);
  const reservation = (await ascOrThrow("POST", "appScreenshots", {
    data: {
      type: "appScreenshots",
      attributes: { fileName: name, fileSize: bytes.length },
      relationships: { appScreenshotSet: { data: { type: "appScreenshotSets", id: set.id } } },
    },
  })).data;
  for (const op of reservation.attributes.uploadOperations) {
    const headers = Object.fromEntries((op.requestHeaders || []).map((h) => [h.name, h.value]));
    const res = await fetch(op.url, {
      method: op.method,
      headers,
      body: bytes.subarray(op.offset, op.offset + op.length),
      signal: AbortSignal.timeout(120000),
    });
    if (!res.ok) throw new Error(`Upload of ${name} failed: HTTP ${res.status}`);
  }
  const md5 = crypto.createHash("md5").update(bytes).digest("hex");
  await ascOrThrow("PATCH", `appScreenshots/${reservation.id}`, {
    data: { type: "appScreenshots", id: reservation.id, attributes: { uploaded: true, sourceFileChecksum: md5 } },
  });
  uploaded.push({ id: reservation.id, name });
  console.log(`Uploaded ${name}`);
}

// Apple checks each image; wait until every one is done.
for (let attempt = 0; attempt < 60; attempt++) {
  const states = [];
  for (const shot of uploaded) {
    const data = (await ascOrThrow("GET", `appScreenshots/${shot.id}`)).data;
    states.push({ name: shot.name, state: data.attributes.assetDeliveryState?.state, errors: data.attributes.assetDeliveryState?.errors });
  }
  if (states.every((s) => s.state === "COMPLETE")) {
    console.log(`All ${states.length} screenshots processed`);
    process.exit(0);
  }
  const failed = states.filter((s) => s.state === "FAILED");
  if (failed.length) {
    console.error("Apple rejected:", JSON.stringify(failed));
    process.exit(1);
  }
  await new Promise((r) => setTimeout(r, 5000));
}
console.error("Timed out waiting for Apple to process the screenshots");
process.exit(1);
