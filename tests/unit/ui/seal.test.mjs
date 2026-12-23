//
// Copyright (C) 2026 Nethesis S.r.l.
// SPDX-License-Identifier: GPL-3.0-or-later
//

import { test } from "node:test";
import assert from "node:assert/strict";
import { gzipSync } from "node:zlib";
import { webcrypto } from "node:crypto";
import {
  canOpenCompressed,
  createSealKey,
  openSealed,
} from "../../../ui/src/lib/seal.js";

const subtle = webcrypto.subtle;
const b64 = (buffer) => Buffer.from(buffer).toString("base64");

// Seal like the backend does: AES-GCM data, key wrapped with RSA-OAEP
async function seal(payload, publicKey, { gzip = false, raw } = {}) {
  let plain = raw ?? Buffer.from(JSON.stringify(payload));
  if (gzip) {
    plain = gzipSync(plain);
  }
  const aesKey = await subtle.generateKey({ name: "AES-GCM", length: 256 }, true, [
    "encrypt",
  ]);
  const iv = webcrypto.getRandomValues(new Uint8Array(12));
  const data = await subtle.encrypt({ name: "AES-GCM", iv }, aesKey, plain);
  const rsaKey = await subtle.importKey(
    "spki",
    Buffer.from(publicKey, "base64"),
    { name: "RSA-OAEP", hash: "SHA-256" },
    false,
    ["encrypt"]
  );
  const wrapped = await subtle.encrypt(
    { name: "RSA-OAEP" },
    rsaKey,
    await subtle.exportKey("raw", aesKey)
  );
  const sealed = { key: b64(wrapped), iv: b64(iv), data: b64(data) };
  if (gzip) {
    sealed.encoding = "gzip";
  }
  return { sealed };
}

// Replace a global for one case, then put it back
async function withGlobal(name, value, fn) {
  const saved = Object.getOwnPropertyDescriptor(globalThis, name);
  Object.defineProperty(globalThis, name, {
    value,
    configurable: true,
    writable: true,
  });
  try {
    await fn();
  } finally {
    if (saved) {
      Object.defineProperty(globalThis, name, saved);
    } else {
      delete globalThis[name];
    }
  }
}

test("public key is base64 SPKI of an RSA 2048 key", async () => {
  const { publicKey } = await createSealKey();
  const key = await subtle.importKey(
    "spki",
    Buffer.from(publicKey, "base64"),
    { name: "RSA-OAEP", hash: "SHA-256" },
    true,
    ["encrypt"]
  );
  assert.equal(key.algorithm.modulusLength, 2048);
});

test("rejects a new key without crypto.subtle", async () => {
  await withGlobal("crypto", {}, async () => {
    await assert.rejects(createSealKey());
  });
});

test("opens a plain sealed payload", async () => {
  const { publicKey, privateKey } = await createSealKey();
  const payload = { profile: "client\nremote host 1194", filename: "a.ovpn" };
  assert.deepEqual(
    await openSealed(await seal(payload, publicKey), privateKey),
    payload
  );
});

test("opens a gzip sealed payload with non-ASCII text", async () => {
  const { publicKey, privateKey } = await createSealKey();
  const payload = {
    name: "zoë",
    events: [{ time: 1, event: "connected", detail: "Zürich ✓ 日本" }],
  };
  assert.deepEqual(
    await openSealed(await seal(payload, publicKey, { gzip: true }), privateKey),
    payload
  );
});

test("returns a result without sealed unchanged", async () => {
  const { privateKey } = await createSealKey();
  const result = { name: "zoe", events: [] };
  assert.equal(await openSealed(result, privateKey), result);
});

test("rejects modified data", async () => {
  const { publicKey, privateKey } = await createSealKey();
  const result = await seal({ a: 1 }, publicKey);
  const data = Buffer.from(result.sealed.data, "base64");
  data[0] ^= 1;
  result.sealed.data = b64(data);
  await assert.rejects(openSealed(result, privateKey));
});

test("rejects another private key", async () => {
  const { publicKey } = await createSealKey();
  const other = await createSealKey();
  const result = await seal({ a: 1 }, publicKey);
  await assert.rejects(openSealed(result, other.privateKey));
});

test("rejects valid encryption around broken gzip", async () => {
  const { publicKey, privateKey } = await createSealKey();
  const result = await seal(null, publicKey, {
    raw: Buffer.from("not gzip data"),
  });
  result.sealed.encoding = "gzip";
  await assert.rejects(openSealed(result, privateKey));
});

test("canOpenCompressed is true with both APIs", () => {
  assert.equal(typeof DecompressionStream, "function");
  assert.equal(canOpenCompressed(), true);
});

test("canOpenCompressed is false without DecompressionStream", async () => {
  await withGlobal("DecompressionStream", undefined, () => {
    assert.equal(canOpenCompressed(), false);
  });
  assert.equal(canOpenCompressed(), true);
});

test("canOpenCompressed is false without crypto.subtle", async () => {
  await withGlobal("crypto", {}, () => {
    assert.equal(canOpenCompressed(), false);
  });
  assert.equal(canOpenCompressed(), true);
});

test("a plain sealed payload opens without DecompressionStream", async () => {
  const { publicKey, privateKey } = await createSealKey();
  const payload = { authenticator: "secret" };
  const result = await seal(payload, publicKey);
  await withGlobal("DecompressionStream", undefined, async () => {
    assert.deepEqual(await openSealed(result, privateKey), payload);
  });
});
