// "WoW characters.csv": one row per character, written to a folder the user chose
// (e.g. their Google Drive folder) so other tools can read levels and specs.

import { flavorLabel, isRemoved } from "./sync";
import type { AppState, SyncedCharacter } from "./types";
import { classInfo } from "./wow";

export const EXPORT_FILE_NAME = "WoW characters.csv";

export const EXPORT_COLUMNS = ["name", "realm", "class", "level", "spec", "talents", "last_updated", "game", "rested_pct"] as const;

/** RFC 4180 field: quoted when it contains a comma, quote or line break. A leading
 *  =, +, - or @ gets an apostrophe so spreadsheet apps don't run it as a formula. */
export function csvField(value: string | number): string {
  let text = String(value);
  if (/^[=+\-@]/.test(text) && typeof value === "string") text = `'${text}`;
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

/** Local time with its UTC offset, e.g. "2026-12-12T08:15:00+01:00". */
export function isoLocal(epochSec: number): string {
  const d = new Date(epochSec * 1000);
  const pad = (n: number) => String(Math.trunc(Math.abs(n))).padStart(2, "0");
  const offset = -d.getTimezoneOffset();
  const sign = offset >= 0 ? "+" : "-";
  return (
    `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}` +
    `T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}` +
    `${sign}${pad(offset / 60)}:${pad(offset % 60)}`
  );
}

function row(ch: SyncedCharacter): string {
  return [
    ch.name,
    ch.realm,
    classInfo(ch.classToken).name,
    ch.level,
    ch.spec ?? "",
    ch.talents ?? "",
    isoLocal(ch.timestamp),
    flavorLabel(ch.flavor),
    ch.isMaxLevel ? "" : Math.round(ch.restedPct * 10) / 10,
  ]
    .map(csvField)
    .join(",");
}

/** Highest level first, then by name. Removed characters are left out. */
export function buildCharactersCsv(state: AppState): string {
  const rows = Object.values(state.characters)
    .filter((ch) => !isRemoved(state, ch))
    .sort((a, b) => b.level - a.level || a.name.localeCompare(b.name))
    .map(row);
  return [EXPORT_COLUMNS.join(","), ...rows].join("\r\n") + "\r\n";
}
