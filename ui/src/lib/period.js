/*
 * Copyright (C) 2026 Nethesis S.r.l.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

const pad = (n) => String(n).padStart(2, "0");

// Calendar arithmetic, not 86400 seconds: a day of clock change lasts 23 or 25 hours
function parseDay(day) {
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(day || "");
  return match ? [+match[1], +match[2] - 1, +match[3]] : null;
}

// The last "count" days, today included, as YYYY-MM-DD in the browser time zone
export function lastDays(count, now = new Date()) {
  const format = (date) =>
    `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
  const first = new Date(
    now.getFullYear(),
    now.getMonth(),
    now.getDate() - (count - 1)
  );
  return { first: format(first), last: format(now) };
}

// "to" is the start of the day after the last day, so the last day is complete.
// An empty day leaves its key out: that side stays open.
export function periodToSeconds(first, last) {
  const period = {};
  const start = parseDay(first);
  if (start) {
    period.from = Math.max(0, new Date(...start).getTime() / 1000);
  }
  const end = parseDay(last);
  if (end) {
    period.to = Math.max(
      0,
      new Date(end[0], end[1], end[2] + 1).getTime() / 1000
    );
  }
  return period;
}
