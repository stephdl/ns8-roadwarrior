/*
 * Copyright (C) 2026 Nethesis S.r.l.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The l10n files of the flatpickr bundled in @carbon/vue: see the alias in vue.config.js
import { German } from "carbon-flatpickr/dist/l10n/de";
import { Spanish } from "carbon-flatpickr/dist/l10n/es";
import { French } from "carbon-flatpickr/dist/l10n/fr";
import { Italian } from "carbon-flatpickr/dist/l10n/it";
import { Portuguese } from "carbon-flatpickr/dist/l10n/pt";

// flatpickr has no Basque file
const Basque = {
  firstDayOfWeek: 1,
  weekdays: {
    shorthand: ["ig.", "al.", "ar.", "az.", "og.", "or.", "lr."],
    longhand: [
      "igandea",
      "astelehena",
      "asteartea",
      "asteazkena",
      "osteguna",
      "ostirala",
      "larunbata",
    ],
  },
  months: {
    shorthand: [
      "urt.",
      "ots.",
      "mar.",
      "api.",
      "mai.",
      "eka.",
      "uzt.",
      "abu.",
      "ira.",
      "urr.",
      "aza.",
      "abe.",
    ],
    longhand: [
      "urtarrila",
      "otsaila",
      "martxoa",
      "apirila",
      "maiatza",
      "ekaina",
      "uztaila",
      "abuztua",
      "iraila",
      "urria",
      "azaroa",
      "abendua",
    ],
  },
  ordinal: () => "",
};

const locales = {
  de: German,
  es: Spanish,
  eu: Basque,
  fr: French,
  it: Italian,
  pt: Portuguese,
  pt_BR: Portuguese,
};

// Options of cv-date-picker: a day as Y-m-d, the calendar in the page language.
// English and unknown languages keep the flatpickr default, as Carbon draws it.
export function calendarOptions(lang) {
  const options = { dateFormat: "Y-m-d" };
  const locale = locales[lang] || locales[String(lang).split(/[-_]/)[0]];
  if (locale) {
    options.locale = locale;
  }
  return options;
}
