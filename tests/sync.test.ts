import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  describeSourcePath,
  dropCharactersMissingFromSource,
  effectiveRank,
  flavorLabel,
  isRemoved,
  mergeCharacters,
  parseRestedSyncFile,
  pruneCharactersFromSource,
  removeCharacter,
} from "../src/sync";
import { defaultState } from "../src/types";

const WIN_PATH = String.raw`C:\Program Files (x86)\World of Warcraft\_forever_\WTF\Account\123456789#1\SavedVariables\RestedSync.lua`;
const fixture = readFileSync(new URL("./fixtures/RestedSync.generated.lua", import.meta.url), "utf8");

describe("describeSourcePath", () => {
  it("reads flavor and account from Windows and macOS paths", () => {
    expect(describeSourcePath(WIN_PATH)).toEqual({ flavor: "_forever_", account: "123456789#1" });
    expect(
      describeSourcePath("/Applications/World of Warcraft/_classic_era_/WTF/Account/WOW1/SavedVariables/RestedSync.lua"),
    ).toEqual({ flavor: "_classic_era_", account: "WOW1" });
    expect(describeSourcePath("/tmp/RestedSync.lua").flavor).toBe("_wow_");
  });

  it("labels flavors", () => {
    expect(flavorLabel("_forever_")).toBe("Forever");
    expect(flavorLabel("_classic_era_")).toBe("Classic Era");
    expect(flavorLabel("_something_new_")).toBe("Something New");
  });
});

describe("parseRestedSyncFile (file produced by the real addon)", () => {
  it("extracts the character", () => {
    const { characters, error } = parseRestedSyncFile(fixture, WIN_PATH);
    expect(error).toBeUndefined();
    expect(characters).toHaveLength(1);
    const ch = characters[0];
    expect(ch.key).toBe("_forever_|Thrallina-Nightslayer");
    expect(ch.classToken).toBe("SHAMAN");
    expect(ch.race).toBe("Orc");
    expect(ch.level).toBe(23);
    expect(ch.isResting).toBe(false);
    expect(ch.restedPct).toBeCloseTo((10192 / 15200) * 100, 6);
    expect(ch.prevLogout?.isResting).toBe(true);
    expect(ch.login?.restedXP).toBe(10792);
  });

  it("detects Well Rested rank 3 from the login/logout pair", () => {
    const state = defaultState();
    mergeCharacters(state, parseRestedSyncFile(fixture, WIN_PATH).characters);
    const key = "_forever_|Thrallina-Nightslayer";
    expect(state.prefs[key].detectedRank).toBe(3);
    expect(effectiveRank(state, key)).toBe(3);
    state.prefs[key].wellRestedRank = 5; // explicit choice wins over detection
    expect(effectiveRank(state, key)).toBe(5);
  });

  it("reports parse errors without throwing", () => {
    const out = parseRestedSyncFile("RestedSyncDB = {", WIN_PATH);
    expect(out.characters).toEqual([]);
    expect(out.error).toBeTruthy();
  });
});

describe("WoW Forever first + last names", () => {
  const entry = (fields: string) => `RestedSyncDB = {
    ["Avendel-Sunward"] = { ${fields} ["class"] = "PALADIN", ["level"] = 10, ["maxXP"] = 7600, ["restedXP"] = 3000, ["timestamp"] = 1795825196 },
  }`;

  it("shows the full name and no realm", () => {
    const [ch] = parseRestedSyncFile(entry(`["name"] = "Avendel Sunward",`), WIN_PATH).characters;
    expect(ch.name).toBe("Avendel Sunward");
    expect(ch.realm).toBe("");
    expect(ch.key).toBe("_forever_|Avendel-Sunward");
  });

  it("reads the talent spec but not the class name saved as one by RestedSync 1.1.0", () => {
    const [ch] = parseRestedSyncFile(entry(`["spec"] = "Protection", ["talents"] = "0/5/0",`), WIN_PATH).characters;
    expect(ch.spec).toBe("Protection");
    expect(ch.talents).toBe("0/5/0");
    const [bad] = parseRestedSyncFile(entry(`["spec"] = "Paladin",`), WIN_PATH).characters;
    expect(bad.spec).toBeUndefined();
  });

  it("keeps the same key as entries saved by RestedSync 1.0.0 (last name stored as realm)", () => {
    const [old] = parseRestedSyncFile(entry(`["name"] = "Avendel", ["realm"] = "Sunward",`), WIN_PATH).characters;
    expect(old.key).toBe("_forever_|Avendel-Sunward");

    // Settings saved for the old entry stay attached when the new entry arrives.
    const state = defaultState();
    mergeCharacters(state, [old]);
    state.prefs[old.key] = { ...state.prefs[old.key], wellRestedRank: 4, isTracked: true, portraitUrl: "" };
    const [renamed] = parseRestedSyncFile(entry(`["name"] = "Avendel Sunward",`).replace("1795825196", "1795830000"), WIN_PATH).characters;
    mergeCharacters(state, [renamed]);
    expect(Object.keys(state.characters)).toEqual(["_forever_|Avendel-Sunward"]);
    expect(state.characters["_forever_|Avendel-Sunward"].name).toBe("Avendel Sunward");
    expect(effectiveRank(state, "_forever_|Avendel-Sunward")).toBe(4);
  });

  it("drops characters that are no longer in their file and keeps their settings", () => {
    const state = defaultState();
    const stale = { ...parseRestedSyncFile(entry(`["name"] = "Avendel",`), WIN_PATH).characters[0], key: "_forever_|Avendel Sunward-Sunward" };
    const otherFile = { ...stale, key: "_classic_era_|Other-Realm", sourcePath: "C:/other/RestedSync.lua" };
    mergeCharacters(state, [stale, otherFile]);
    state.prefs[stale.key].wellRestedRank = 2;

    const current = parseRestedSyncFile(entry(`["name"] = "Avendel Sunward",`), WIN_PATH).characters;
    mergeCharacters(state, current);
    dropCharactersMissingFromSource(state, WIN_PATH, current);

    expect(Object.keys(state.characters).sort()).toEqual(["_classic_era_|Other-Realm", "_forever_|Avendel-Sunward"]);
    expect(state.prefs[stale.key].wellRestedRank).toBe(2);
  });

  it("ignores files without RestedSyncDB", () => {
    expect(parseRestedSyncFile("OtherDB = {}", WIN_PATH)).toEqual({ characters: [] });
  });
});

describe("mergeCharacters", () => {
  const base = parseRestedSyncFile(fixture, WIN_PATH).characters[0];

  it("keeps user preferences and ignores older snapshots", () => {
    const state = defaultState();
    mergeCharacters(state, [base]);
    state.prefs[base.key].isTracked = false;
    state.prefs[base.key].portraitUrl = "https://example.com/p.png";

    const older = { ...base, timestamp: base.timestamp - 100, restedPct: 1 };
    expect(mergeCharacters(state, [older]).updated).toEqual([]);
    expect(state.characters[base.key].restedPct).toBe(base.restedPct);

    const newer = { ...base, timestamp: base.timestamp + 100, restedPct: 99, restedXP: 1 };
    expect(mergeCharacters(state, [newer]).updated).toEqual([base.key]);
    expect(state.characters[base.key].restedPct).toBe(99);
    expect(state.prefs[base.key].isTracked).toBe(false);
    expect(state.prefs[base.key].portraitUrl).toBe("https://example.com/p.png");
  });

  it("hides removed characters until they are played again", () => {
    const state = defaultState();
    mergeCharacters(state, [base]);
    removeCharacter(state, base.key);
    expect(isRemoved(state, state.characters[base.key])).toBe(true);
    mergeCharacters(state, [base]); // same snapshot re-read: still removed
    expect(isRemoved(state, state.characters[base.key])).toBe(true);
    mergeCharacters(state, [{ ...base, timestamp: base.timestamp + 60 }]);
    expect(isRemoved(state, state.characters[base.key])).toBe(false);
  });

  it("prunes characters of an unwatched file", () => {
    const state = defaultState();
    mergeCharacters(state, [base]);
    pruneCharactersFromSource(state, WIN_PATH);
    expect(state.characters).toEqual({});
  });
});
