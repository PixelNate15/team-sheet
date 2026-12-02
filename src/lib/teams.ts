import type { Gender, Squad, TeamType } from './types';

/** Men's and ladies' teams share the "level" slot: a player is in at most one level team and one mixed team. */
export type TeamSlot = 'level' | 'mixed';

export const teamSlot = (type: TeamType): TeamSlot => (type === 'mixed' ? 'mixed' : 'level');

export const TEAM_TYPE_LABEL: Record<TeamType, string> = { mens: 'Men’s', ladies: 'Ladies’', mixed: 'Mixed' };

export const TEAM_TYPES: { value: TeamType; label: string }[] = [
  { value: 'mens', label: 'Men’s' },
  { value: 'ladies', label: 'Ladies’' },
  { value: 'mixed', label: 'Mixed' },
];

/** "Playing for" choices, as shown to players. */
export const PLAYING_FOR: { value: Gender; label: string; short: string }[] = [
  { value: 'male', label: 'Men’s team', short: 'Men’s' },
  { value: 'female', label: 'Ladies’ team', short: 'Ladies’' },
  { value: 'either', label: 'Either', short: 'Either' },
];

export const playingForLabel = (g: Gender | null) => PLAYING_FOR.find((o) => o.value === g)?.short ?? null;

/** Can a player be in this type of team? Players who haven't said can't be added yet. */
export function genderFits(gender: Gender | null, type: TeamType): boolean {
  if (!gender) return false;
  return type === 'mixed' || gender === 'either' || (type === 'mens' && gender === 'male') || (type === 'ladies' && gender === 'female');
}

/** Can two players be a mixed pair? Only two men's or two ladies' players together is refused. */
export function mixedPairOk(a: Gender | null, b: Gender | null): boolean {
  return !(a !== null && a !== 'either' && a === b);
}

/** The player's own teams, men's/ladies' first. */
export function myTeams(squads: Squad[], mySquadIds: number[]): Squad[] {
  return squads
    .filter((s) => mySquadIds.includes(s.id))
    .sort((a, b) => (teamSlot(a.team_type) === teamSlot(b.team_type) ? 0 : teamSlot(a.team_type) === 'level' ? -1 : 1));
}
