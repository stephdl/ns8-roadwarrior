//
// Copyright (C) 2026 Nethesis S.r.l.
// SPDX-License-Identifier: GPL-3.0-or-later
//

import { test } from "node:test";
import assert from "node:assert/strict";
import { lastDays, periodToSeconds } from "../../../ui/src/lib/period.js";

const HOUR = 3600;

test("a normal day lasts 24 hours", () => {
  process.env.TZ = "Europe/Paris";
  const { from, to } = periodToSeconds("2026-06-10", "2026-06-10");
  assert.equal(to - from, 24 * HOUR);
});

test("the spring clock change day lasts 23 hours", () => {
  process.env.TZ = "Europe/Paris";
  const { from, to } = periodToSeconds("2026-03-29", "2026-03-29");
  assert.equal(from, 1774738800);
  assert.equal(to - from, 23 * HOUR);
});

test("the autumn clock change day lasts 25 hours", () => {
  process.env.TZ = "Europe/Paris";
  const { from, to } = periodToSeconds("2026-10-25", "2026-10-25");
  assert.equal(from, 1792879200);
  assert.equal(to - from, 25 * HOUR);
});

test("a period across a clock change, a month end and a year end", () => {
  process.env.TZ = "Europe/Paris";
  const spring = periodToSeconds("2026-03-28", "2026-03-30");
  assert.equal(spring.to - spring.from, (24 + 23 + 24) * HOUR);
  const month = periodToSeconds("2026-01-31", "2026-02-01");
  assert.equal(month.to - month.from, 48 * HOUR);
  const year = periodToSeconds("2026-12-31", "2027-01-01");
  assert.equal(year.to - year.from, 48 * HOUR);
});

test("the time zone is read: UTC gives other bounds than Paris", () => {
  process.env.TZ = "Europe/Paris";
  const paris = periodToSeconds("2026-06-10", "2026-06-10");
  process.env.TZ = "UTC";
  const utc = periodToSeconds("2026-06-10", "2026-06-10");
  assert.equal(utc.from, Date.UTC(2026, 5, 10) / 1000);
  assert.equal(paris.from, utc.from - 2 * HOUR);
});

test("an empty day leaves its key out", () => {
  process.env.TZ = "UTC";
  assert.deepEqual(Object.keys(periodToSeconds("", "2026-06-10")), ["to"]);
  assert.deepEqual(Object.keys(periodToSeconds("2026-06-10", "")), ["from"]);
  assert.deepEqual(periodToSeconds("", ""), {});
});

test("reversed days are not swapped", () => {
  process.env.TZ = "UTC";
  const { from, to } = periodToSeconds("2026-06-10", "2026-06-01");
  assert.ok(from > to);
});

test("a day before 1970 gives 0", () => {
  process.env.TZ = "UTC";
  assert.deepEqual(periodToSeconds("1969-12-31", "1969-12-30"), {
    from: 0,
    to: 0,
  });
});

test("lastDays(30) holds 30 days with today", () => {
  process.env.TZ = "Europe/Paris";
  const now = new Date(2026, 5, 15, 14, 30);
  assert.deepEqual(lastDays(30, now), { first: "2026-05-17", last: "2026-06-15" });
});

test("lastDays works just after midnight", () => {
  process.env.TZ = "Europe/Paris";
  const now = new Date(2026, 5, 15, 0, 0, 5);
  assert.deepEqual(lastDays(30, now), { first: "2026-05-17", last: "2026-06-15" });
});

test("lastDays works across the spring clock change", () => {
  process.env.TZ = "Europe/Paris";
  const now = new Date(2026, 3, 5, 12, 0);
  assert.deepEqual(lastDays(30, now), { first: "2026-03-07", last: "2026-04-05" });
  const day = new Date(2026, 2, 29, 12, 0);
  assert.deepEqual(lastDays(2, day), { first: "2026-03-28", last: "2026-03-29" });
});
