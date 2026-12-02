import { View } from 'react-native';

import { PLAYING_FOR } from '@/lib/teams';
import type { Gender } from '@/lib/types';
import { space } from '@/theme';

import { Segmented } from './Field';
import { Text } from './Text';

/**
 * "Playing for": men's team, ladies' team or either. Decides which men's and
 * ladies' teams a player can join; in mixed, two men's or two ladies' players
 * can't pair up, and an Either player can partner anyone.
 */
export function GenderField({
  value,
  onChange,
  error,
}: {
  value: Gender | null;
  onChange: (g: Gender) => void;
  error?: string | null;
}) {
  return (
    <View style={{ gap: space.xs }}>
      <Text variant="smallBold">You’ll be playing for</Text>
      <Segmented<Gender | ''>
        value={value ?? ''}
        onChange={(v) => v && onChange(v)}
        options={PLAYING_FOR.map((o) => ({ value: o.value, label: o.label }))}
      />
      <Text variant="small" color={error ? 'danger' : 'textMuted'}>
        {error ?? 'Choose Either if you can play in men’s or ladies’ teams. Everyone can play mixed.'}
      </Text>
    </View>
  );
}
