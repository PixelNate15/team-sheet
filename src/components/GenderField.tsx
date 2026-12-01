import { View } from 'react-native';

import type { Gender } from '@/lib/types';
import { space } from '@/theme';

import { Segmented } from './Field';
import { Text } from './Text';

/**
 * Man / Woman, used to put players in men's, ladies' and mixed teams and to
 * make every mixed pair a man and a woman.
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
      <Text variant="smallBold">Playing as</Text>
      <Segmented<Gender | ''>
        value={value ?? ''}
        onChange={(v) => v && onChange(v)}
        options={[
          { value: 'male', label: 'Man' },
          { value: 'female', label: 'Woman' },
        ]}
      />
      <Text variant="small" color={error ? 'danger' : 'textMuted'}>
        {error ?? 'Decides which men’s, ladies’ and mixed teams you can play in.'}
      </Text>
    </View>
  );
}
