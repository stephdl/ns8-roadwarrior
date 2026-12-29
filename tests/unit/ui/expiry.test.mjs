//
// Copyright (C) 2026 Nethesis S.r.l.
// SPDX-License-Identifier: GPL-3.0-or-later
//

import { test } from "node:test";
import assert from "node:assert/strict";
import {
  expiresAtToLastDay,
  lastDayToExpiresAt,
  lastSecond,
} from "../../../ui/src/lib/expiry.js";

test("the access ends when the last day ends, in the browser time zone", () => {
  process.env.TZ = "Europe/Paris";
  assert.equal(lastDayToExpiresAt("2026-06-10"), "2026-06-10T22:00:00Z");
  process.env.TZ = "UTC";
  assert.equal(lastDayToExpiresAt("2026-06-10"), "2026-06-11T00:00:00Z");
});

test("a day of clock change ends at midnight too", () => {
  process.env.TZ = "Europe/Paris";
  assert.equal(lastDayToExpiresAt("2026-03-29"), "2026-03-29T22:00:00Z");
  assert.equal(lastDayToExpiresAt("2026-10-25"), "2026-10-25T23:00:00Z");
});

test("the saved date gives the same day back", () => {
  for (const zone of ["Europe/Paris", "UTC", "America/New_York", "Asia/Tokyo"]) {
    process.env.TZ = zone;
    for (const day of ["2026-03-29", "2026-10-25", "2026-12-31", "2028-02-29"]) {
      assert.equal(expiresAtToLastDay(lastDayToExpiresAt(day)), day, zone);
    }
  }
});

test("no day or a bad one gives no date", () => {
  for (const day of ["", undefined, null, "10/06/2026", "2026-06"]) {
    assert.equal(lastDayToExpiresAt(day), "");
  }
  for (const date of ["", undefined, null, "tomorrow"]) {
    assert.equal(lastSecond(date), 0);
    assert.equal(expiresAtToLastDay(date), "");
  }
});

test("the last second is the one before the refusal", () => {
  assert.equal(lastSecond("1970-01-02T00:00:00Z"), 86399);
});
