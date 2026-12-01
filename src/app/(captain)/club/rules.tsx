import { useMutation } from '@tanstack/react-query';
import { useState } from 'react';
import { Alert, View } from 'react-native';

import { EmptyState, InfoRow, SectionHeader } from '@/components/Bits';
import { Button, IconButton } from '@/components/Button';
import { Card } from '@/components/Card';
import { Screen } from '@/components/Screen';
import { SquadSwitcher } from '@/components/SquadSwitcher';
import { Text } from '@/components/Text';
import { setPlayUpLimit } from '@/lib/api';
import { useSignedIn } from '@/lib/auth';
import { errorMessage } from '@/lib/errors';
import { space } from '@/theme';

const LEAGUE_DEFAULT = 2;
const MAX = 10;

const times = (n: number) => (n === 0 ? 'never' : n === 1 ? 'once' : n === 2 ? 'twice' : `${n} times`);

/**
 * The team's league rules. Only the play-up limit (league rule 23b) varies, so
 * the captain or a club admin can change it; the match format is fixed.
 */
export default function LeagueRules() {
  const { activeSquad, refreshMe } = useSignedIn();
  const saved = activeSquad?.play_up_limit ?? LEAGUE_DEFAULT;
  // An unsaved edit belongs to one team, so switching team shows that team's saved value.
  const [draft, setDraft] = useState<{ squadId: number; limit: number } | null>(null);
  const limit = draft && draft.squadId === activeSquad?.id ? draft.limit : saved;
  const setLimit = (next: (n: number) => number) => activeSquad && setDraft({ squadId: activeSquad.id, limit: next(limit) });

  const save = useMutation({
    mutationFn: () => setPlayUpLimit(activeSquad!.id, limit),
    onSuccess: async () => {
      await refreshMe();
      Alert.alert('Saved', `Players can now play up for ${activeSquad!.name} ${times(limit)} a season.`);
    },
    onError: (e) => Alert.alert('Couldn’t save', errorMessage(e)),
  });

  if (!activeSquad) {
    return (
      <Screen>
        <EmptyState icon="book-outline" title="No team" message="You need to captain a team to set its league rules." />
      </Screen>
    );
  }

  return (
    <Screen>
      <SquadSwitcher />
      <Text variant="body" color="textMuted">
        The rules {activeSquad.name} play by. If your league changes a rule, update it here and the app will follow it.
      </Text>

      <SectionHeader title="Playing up" />
      <Card>
        <View style={{ gap: space.md }}>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: space.md }}>
            <IconButton icon="remove" label="Fewer" tone="muted" onPress={() => setLimit((n) => Math.max(0, n - 1))} />
            <View style={{ flex: 1, alignItems: 'center' }}>
              <Text variant="title" accessibilityLiveRegion="polite">
                {limit}
              </Text>
              <Text variant="small" color="textMuted">
                times a season
              </Text>
            </View>
            <IconButton icon="add" label="More" tone="muted" onPress={() => setLimit((n) => Math.min(MAX, n + 1))} />
          </View>
          <Text variant="small" color="textMuted">
            A player from a lower team can play up for {activeSquad.name} {times(limit)} a season. Times they played up
            for other teams count too. League rule 23(b) allows {LEAGUE_DEFAULT}.
            {limit === 0 ? ' At 0, this team can’t borrow players at all.' : ''}
          </Text>
          <Button
            title={limit === saved ? 'Saved' : 'Save'}
            variant="secondary"
            disabled={limit === saved}
            loading={save.isPending}
            onPress={() => save.mutate()}
          />
          {limit !== LEAGUE_DEFAULT ? (
            <Button title={`Reset to the league’s ${LEAGUE_DEFAULT}`} variant="ghost" onPress={() => setLimit(() => LEAGUE_DEFAULT)} />
          ) : null}
        </View>
      </Card>

      <SectionHeader title="Match format (fixed)" />
      <Card>
        <InfoRow icon="people-outline" label="Team" value="4 players, 2 pairs" />
        <InfoRow icon="tennisball-outline" label="Match" value="4 doubles rubbers" />
        <InfoRow icon="stats-chart-outline" label="Rubber" value="Best of 3 sets, tie-break at 6-all" />
        <InfoRow icon="flash-outline" label="Third set" value="Champions tie-break" />
        <InfoRow icon="arrow-down-outline" label="Playing down" value="Not allowed" last />
      </Card>
    </Screen>
  );
}
