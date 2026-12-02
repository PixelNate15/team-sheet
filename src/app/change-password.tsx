import { router } from 'expo-router';
import { useState } from 'react';
import { Alert, View } from 'react-native';

import { Button } from '@/components/Button';
import { TextField } from '@/components/Field';
import { Screen } from '@/components/Screen';
import { Text } from '@/components/Text';
import { useSignedIn } from '@/lib/auth';
import { errorMessage } from '@/lib/errors';
import { changePasswordSchema, fieldErrors } from '@/lib/password';
import { supabase } from '@/lib/supabase';
import { space } from '@/theme';

type Field = 'current' | 'password' | 'confirm';
type Errors = Partial<Record<Field | 'form', string>>;

/** Change the password while signed in. The current password is checked first. */
export default function ChangePassword() {
  const { session } = useSignedIn();
  const [form, setForm] = useState({ current: '', password: '', confirm: '' });
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const set = (k: Field) => (v: string) => setForm((f) => ({ ...f, [k]: v }));

  async function save() {
    const parsed = changePasswordSchema.safeParse(form);
    if (!parsed.success) {
      setErrors(fieldErrors<Field>(parsed.error));
      return;
    }
    const email = session?.user.email;
    if (!email) {
      setErrors({ form: 'Your account has no email address, so its password can’t be changed here.' });
      return;
    }
    setErrors({});
    setBusy(true);
    try {
      // Check the current password by signing in with it (this keeps the same account signed in).
      const check = await supabase.auth.signInWithPassword({ email, password: parsed.data.current });
      if (check.error) {
        setErrors(
          /invalid login credentials/i.test(check.error.message)
            ? { current: 'That isn’t your current password' }
            : { form: errorMessage(check.error) },
        );
        return;
      }
      const { error } = await supabase.auth.updateUser({
        password: parsed.data.password,
        current_password: parsed.data.current,
      });
      if (error) {
        setErrors({ form: errorMessage(error) });
        return;
      }
      Alert.alert('Password changed', 'Use your new password next time you sign in.');
      router.back();
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen footer={<Button title="Change password" onPress={save} loading={busy} />}>
      <View style={{ gap: space.lg }}>
        <TextField
          label="Current password"
          value={form.current}
          onChangeText={set('current')}
          secureTextEntry
          autoComplete="current-password"
          textContentType="password"
          error={errors.current}
        />
        <TextField
          label="New password"
          value={form.password}
          onChangeText={set('password')}
          secureTextEntry
          autoComplete="new-password"
          textContentType="newPassword"
          error={errors.password}
          hint="At least 8 characters"
        />
        <TextField
          label="Confirm new password"
          value={form.confirm}
          onChangeText={set('confirm')}
          secureTextEntry
          autoComplete="new-password"
          textContentType="newPassword"
          error={errors.confirm}
        />
        {errors.form ? (
          <Text variant="small" color="danger">
            {errors.form}
          </Text>
        ) : null}
        <Text variant="small" color="textMuted">
          Forgotten it? Sign out, then tap “Forgot your password?” on the sign-in screen.
        </Text>
      </View>
    </Screen>
  );
}
