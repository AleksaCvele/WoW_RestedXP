import { describe, expect, it } from "vitest";
import { normalizeState } from "../src/types";
import { mergeVisibleOrder, sortViews, type CharView } from "../src/view";

function view(name: string, pct: number, opts: { maxLevel?: boolean; tracked?: boolean } = {}): CharView {
  return {
    ch: { key: `_forever_|${name}-Realm`, name, realm: "Realm", isMaxLevel: opts.maxLevel ?? false },
    prefs: { isTracked: opts.tracked ?? true },
    rank: 0,
    status: { currentPct: pct },
    eligible: true,
  } as unknown as CharView;
}
const names = (views: CharView[]) => views.map((v) => v.ch.name);
const key = (name: string) => `_forever_|${name}-Realm`;

const roster = [
  view("Avendel", 20),
  view("Kro", 80),
  view("Sylvaria", 50),
  view("Maxine", 0, { maxLevel: true }),
  view("Benched", 99, { tracked: false }),
];

describe("sortViews", () => {
  it("most rested first: leveling by rested %, then max level, then benched", () => {
    expect(names(sortViews(roster, "rested"))).toEqual(["Kro", "Sylvaria", "Avendel", "Maxine", "Benched"]);
  });

  it("custom order follows the saved order exactly, ignoring groups", () => {
    const order = ["Benched", "Avendel", "Maxine", "Sylvaria", "Kro"].map(key);
    expect(names(sortViews(roster, "manual", order))).toEqual(["Benched", "Avendel", "Maxine", "Sylvaria", "Kro"]);
  });

  it("custom order puts characters that aren't in it yet at the end, by name", () => {
    const order = [key("Sylvaria"), key("Avendel")];
    expect(names(sortViews(roster, "manual", order))).toEqual(["Sylvaria", "Avendel", "Benched", "Kro", "Maxine"]);
  });

  it("custom order ignores keys of characters that no longer exist", () => {
    const order = [key("Gone"), key("Kro"), key("Avendel")];
    expect(names(sortViews(roster, "manual", order)).slice(0, 2)).toEqual(["Kro", "Avendel"]);
  });
});

describe("mergeVisibleOrder", () => {
  it("reorders the visible characters and keeps hidden ones in their slots", () => {
    // Maxine is hidden (max level) and sits between Kro and Sylvaria.
    const full = ["Avendel", "Kro", "Maxine", "Sylvaria"];
    expect(mergeVisibleOrder(full, ["Sylvaria", "Avendel", "Kro"])).toEqual(["Sylvaria", "Avendel", "Maxine", "Kro"]);
  });

  it("appends visible characters that weren't in the saved order", () => {
    expect(mergeVisibleOrder(["A", "B"], ["B", "New", "A"])).toEqual(["B", "New", "A"]);
  });

  it("returns the same order when nothing moved", () => {
    expect(mergeVisibleOrder(["A", "B", "C"], ["A", "B", "C"])).toEqual(["A", "B", "C"]);
  });
});

describe("sort setting", () => {
  it("defaults to most rested first with no custom order", () => {
    const s = normalizeState({}).settings;
    expect(s.behavior.sortMode).toBe("rested");
    expect(s.characterOrder).toEqual([]);
  });

  it("moves the old auto-sort switch over (off = alphabetical = custom order with nothing set)", () => {
    expect(normalizeState({ settings: { behavior: { autoSort: true } } }).settings.behavior.sortMode).toBe("rested");
    const off = normalizeState({ settings: { behavior: { autoSort: false } } }).settings;
    expect(off.behavior.sortMode).toBe("manual");
    expect("autoSort" in off.behavior).toBe(false);
  });

  it("keeps a saved custom order and drops junk entries", () => {
    const s = normalizeState({
      settings: { behavior: { sortMode: "manual" }, characterOrder: ["b", 3, "a", "b", null] },
    }).settings;
    expect(s.behavior.sortMode).toBe("manual");
    expect(s.characterOrder).toEqual(["b", "a"]);
  });

  it("falls back to most rested first for an unknown sort mode", () => {
    expect(normalizeState({ settings: { behavior: { sortMode: "random" } } }).settings.behavior.sortMode).toBe("rested");
  });
});
