/*
 * Copyright (C) 2026 Nethesis S.r.l.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

const pad = (n) => String(n).padStart(2, "0");

// The admin picks the last day of access in the browser time zone.
// expires_at is the first second of refusal, in UTC.
export function lastDayToExpiresAt(day) {
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(day || "");
  if (!match) {
    return "";
  }
  // Calendar arithmetic, not 24 hours: a day of clock change lasts 23 or 25
  const end = new Date(+match[1], +match[2] - 1, +match[3] + 1);
  return end.toISOString().replace(/\.\d{3}Z$/, "Z");
}

// Last second of access, in seconds since 1970, or 0 without a date
export function lastSecond(expiresAt) {
  const time = Date.parse(expiresAt || "");
  return isNaN(time) ? 0 : time / 1000 - 1;
}

export function expiresAtToLastDay(expiresAt) {
  const seconds = lastSecond(expiresAt);
  if (!seconds) {
    return "";
  }
  const last = new Date(seconds * 1000);
  return `${last.getFullYear()}-${pad(last.getMonth() + 1)}-${pad(
    last.getDate()
  )}`;
}
