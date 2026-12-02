import { z } from 'zod';

/** The password rule used everywhere (sign-up, reset and change). */
export const newPassword = z.string().min(8, 'Use at least 8 characters').max(72, 'Use at most 72 characters');

/** Choosing a new password after a reset link: new + confirm. */
export const resetPasswordSchema = z
  .object({ password: newPassword, confirm: z.string() })
  .refine((v) => v.password === v.confirm, { path: ['confirm'], message: 'Passwords don’t match' });

/** Changing the password while signed in: current + new + confirm. */
export const changePasswordSchema = z
  .object({
    current: z.string().min(1, 'Enter your current password'),
    password: newPassword,
    confirm: z.string(),
  })
  .refine((v) => v.password === v.confirm, { path: ['confirm'], message: 'Passwords don’t match' })
  .refine((v) => v.current === '' || v.password !== v.current, {
    path: ['password'],
    message: 'Choose a password that’s different from your current one',
  });

/** First error message per field, for showing under each input. */
export function fieldErrors<K extends string>(error: z.ZodError): Partial<Record<K, string>> {
  const out: Partial<Record<K, string>> = {};
  for (const issue of error.issues) {
    const key = issue.path[0] as K;
    out[key] ??= issue.message;
  }
  return out;
}
