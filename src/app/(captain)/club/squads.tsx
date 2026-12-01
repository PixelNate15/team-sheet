import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { Alert, View } from 'react-native';

import { useActionSheet } from '@/components/ActionSheet';
import { Chip, SectionHeader } from '@/components/Bits';
import { Button } from '@/components/Button';
import { Card } from '@/components/Card';
import { Segmented, TextField } from '@/components/Field';
import { Screen } from '@/components/Screen';
import { Text } from '@/components/Text';
import { createSquad, deleteSquad, fetchClubPlayers, fetchDivisions, updateSquad } from '@/lib/api';
import { useSignedIn } from '@/lib/auth';
import { errorMessage } from '@/lib/errors';
import { fullName } from '@/lib/format';
import { confirm, useRefreshAll } from '@/lib/hooks';
import { TEAM_TYPE_LABEL, TEAM_TYPES } from '@/lib/teams';
import type { Squad, TeamType } from '@/lib/types';
import { space } from '@/theme';

/** Admin: teams (squads), their ranking, division and captain. */
export default function Squads() {
  const { club, me } = useSignedIn();
  const refresh = useRefreshAll();
  const divisions = useQuery({ queryKey: ['divisions', club.id], queryFn: () => fetchDivisions(club.id) });
  const players = useQuery({ queryKey: ['clubPlayers'], queryFn: fetchClubPlayers });
  const [name, setName] = useState('');
  const [type, setType] = useState<TeamType>('mens');
  const [busy, setBusy] = useState(false);
  const [sheet, showSheet] = useActionSheet();

  async function run(fn: () => Promise<unknown>) {
    try {
      await fn();
      await refresh();
    } catch (e) {
      Alert.alert('Couldn’t update', errorMessage(e));
    }
  }

  async function add() {
    if (!name.trim()) return;
    setBusy(true);
    // Each type of team has its own ranking: the new team goes at the bottom of its type.
    const ranking = Math.max(0, ...me.squads.filter((s) => s.team_type === type).map((s) => s.ranking)) + 1;
    await run(() => createSquad(club.id, name, ranking, divisions.data?.[0]?.id ?? null, type));
    setName('');
    setBusy(false);
  }

  function pickCaptain(s: Squad) {
    const options = (players.data ?? []).filter((p) => p.squad_ids.includes(s.id));
    if (options.length === 0) {
      Alert.alert('No players in this team', 'Add players to the team first, then choose a captain.');
      return;
    }
    showSheet(
      `Captain of ${s.name}`,
      options.map((p) => ({ text: fullName(p), onPress: () => run(() => updateSquad(s.id, { captain_id: p.user_id })) })),
    );
  }

  function pickDivision(s: Squad) {
    showSheet(
      `Division for ${s.name}`,
      (divisions.data ?? []).map((d) => ({ text: d.name, onPress: () => run(() => updateSquad(s.id, { division_id: d.id })) })),
      divisions.data?.length ? undefined : 'Add a division under Seasons & divisions first.',
    );
  }

  function pickType(s: Squad) {
    showSheet(
      `Type of team for ${s.name}`,
      TEAM_TYPES.filter((t) => t.value !== s.team_type).map((t) => ({
        text: t.label,
        onPress: () => {
          // Goes to the bottom of the new type's ranking.
          const ranking = Math.max(0, ...me.squads.filter((x) => x.team_type === t.value).map((x) => x.ranking)) + 1;
          run(() => updateSquad(s.id, { team_type: t.value, ranking }));
        },
      })),
      'Players who don’t suit the new type need moving first.',
    );
  }

  return (
    <Screen onRefresh={refresh}>
      {sheet}
      <Text variant="small" color="textMuted">
        Men’s, ladies’ and mixed teams are each ranked in their own order. A player can be in one men’s or ladies’ team and one
        mixed team. Players move down to the next team of the same type, and captains can pull players up from lower teams of
        the same type.
      </Text>
      {TEAM_TYPES.map((t) => ({ ...t, squads: me.squads.filter((s) => s.team_type === t.value) }))
        .filter((t) => t.squads.length > 0)
        .map((t) => (
          <View key={t.value} style={{ gap: space.md }}>
            <SectionHeader title={`${t.label} teams`} />
            {t.squads.map((s) => {
        const captain = players.data?.find((p) => p.user_id === s.captain_id);
        const division = divisions.data?.find((d) => d.id === s.division_id);
        const count = players.data?.filter((p) => p.squad_ids.includes(s.id)).length ?? 0;
        return (
          <Card key={s.id}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: space.sm }}>
              <Chip label={`#${s.ranking}`} tone="accent" />
              <Text variant="heading" style={{ flex: 1 }}>
                {s.name}
              </Text>
              <Text variant="small" color="textMuted">
                {count} players
              </Text>
            </View>
            <View style={{ flexDirection: 'row', gap: space.sm, marginTop: space.md }}>
              <Button title={captain ? `Capt: ${captain.first_name}` : 'Set captain'} size="sm" variant="secondary" style={{ flex: 1 }} onPress={() => pickCaptain(s)} />
              <Button title={division?.name ?? 'Set division'} size="sm" variant="secondary" style={{ flex: 1 }} onPress={() => pickDivision(s)} />
            </View>
            <Button
              title={`Type: ${TEAM_TYPE_LABEL[s.team_type]}`}
              size="sm"
              variant="secondary"
              style={{ marginTop: space.sm }}
              onPress={() => pickType(s)}
            />
            <Button
              title="Delete team"
              size="sm"
              variant="ghost"
              full={false}
              style={{ marginTop: space.sm }}
              onPress={async () => {
                if (await confirm(`Delete ${s.name}?`, 'Its fixtures and results will be deleted too. Players stay in the club.', 'Delete')) {
                  run(() => deleteSquad(s.id));
                }
              }}
            />
          </Card>
        );
            })}
          </View>
        ))}

      <SectionHeader title="Add a team" />
      <TextField label="Team name" value={name} onChangeText={setName} placeholder="e.g. Mixed 1st Team" />
      <Segmented value={type} onChange={setType} options={TEAM_TYPES} />
      <Button title="Add team" icon="add" onPress={add} loading={busy} disabled={!name.trim()} />
    </Screen>
  );
}
