import { genderFits, mixedPairOk, myTeams, playingForLabel, teamSlot } from '../teams';
import type { Squad } from '../types';

const squad = (id: number, team_type: Squad['team_type'], ranking = 1): Squad => ({
  id,
  club_id: 1,
  name: `Team ${id}`,
  ranking,
  division_id: null,
  captain_id: null,
  default_match_fee_pence: null,
  team_type,
  play_up_limit: 2,
});

describe('teamSlot', () => {
  it("puts men's and ladies' teams in the same slot, mixed in its own", () => {
    expect(teamSlot('mens')).toBe('level');
    expect(teamSlot('ladies')).toBe('level');
    expect(teamSlot('mixed')).toBe('mixed');
  });
});

describe('genderFits', () => {
  it("lets men play in men's and mixed teams", () => {
    expect(genderFits('male', 'mens')).toBe(true);
    expect(genderFits('male', 'mixed')).toBe(true);
    expect(genderFits('male', 'ladies')).toBe(false);
  });
  it("lets women play in ladies' and mixed teams", () => {
    expect(genderFits('female', 'ladies')).toBe(true);
    expect(genderFits('female', 'mixed')).toBe(true);
    expect(genderFits('female', 'mens')).toBe(false);
  });
  it("lets Either players play in men's, ladies' and mixed teams", () => {
    expect(genderFits('either', 'mens')).toBe(true);
    expect(genderFits('either', 'ladies')).toBe(true);
    expect(genderFits('either', 'mixed')).toBe(true);
  });
  it("doesn't fit anyone who hasn't said", () => {
    expect(genderFits(null, 'mixed')).toBe(false);
  });
});

describe('mixedPairOk', () => {
  it("refuses two men's or two ladies' players", () => {
    expect(mixedPairOk('male', 'male')).toBe(false);
    expect(mixedPairOk('female', 'female')).toBe(false);
  });
  it('accepts a men’s and a ladies’ player', () => {
    expect(mixedPairOk('male', 'female')).toBe(true);
  });
  it('lets an Either player partner anyone', () => {
    expect(mixedPairOk('either', 'male')).toBe(true);
    expect(mixedPairOk('female', 'either')).toBe(true);
    expect(mixedPairOk('either', 'either')).toBe(true);
  });
});

describe('playingForLabel', () => {
  it('names each choice', () => {
    expect(playingForLabel('male')).toBe('Men’s');
    expect(playingForLabel('female')).toBe('Ladies’');
    expect(playingForLabel('either')).toBe('Either');
    expect(playingForLabel(null)).toBeNull();
  });
});

describe('myTeams', () => {
  it("returns only the player's teams, men's/ladies' first", () => {
    const squads = [squad(1, 'mixed'), squad(2, 'mens'), squad(3, 'mens', 2)];
    expect(myTeams(squads, [1, 2]).map((s) => s.id)).toEqual([2, 1]);
  });
});
