import { Pressable, StyleSheet, View } from 'react-native';

import { useSignedIn } from '@/lib/auth';
import { radius, space, useTheme } from '@/theme';

import { Text } from './Text';

/**
 * For players in two teams (a men's or ladies' team and a mixed team): which
 * team the player tabs are showing. Hidden for players in one team.
 */
export function PlayerTeamSwitcher() {
  const { c } = useTheme();
  const { myTeams, playerTeam, setPlayerTeamId } = useSignedIn();
  if (myTeams.length < 2) return null;

  return (
    <View style={[styles.track, { backgroundColor: c.surfaceAlt }]} accessibilityRole="tablist">
      {myTeams.map((s) => {
        const active = s.id === playerTeam?.id;
        return (
          <Pressable
            key={s.id}
            accessibilityRole="tab"
            accessibilityState={{ selected: active }}
            accessibilityLabel={`Show ${s.name}`}
            onPress={() => setPlayerTeamId(s.id)}
            style={[styles.option, active && { backgroundColor: c.surface, borderColor: c.border }]}>
            <Text variant="smallBold" style={{ color: active ? c.text : c.textMuted }} numberOfLines={1}>
              {s.name}
            </Text>
          </Pressable>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  track: { flexDirection: 'row', padding: 3, borderRadius: radius.pill, gap: 3 },
  option: {
    flex: 1,
    minHeight: 36,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: space.md,
    borderRadius: radius.pill,
    borderWidth: 1,
    borderColor: 'transparent',
  },
});
