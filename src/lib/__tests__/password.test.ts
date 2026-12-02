import { changePasswordSchema, fieldErrors, resetPasswordSchema } from '../password';

const errorsOf = (r: ReturnType<typeof changePasswordSchema.safeParse>) =>
  r.success ? {} : fieldErrors<'current' | 'password' | 'confirm'>(r.error);

describe('changePasswordSchema', () => {
  it('accepts a valid change', () => {
    expect(changePasswordSchema.safeParse({ current: 'oldpass12', password: 'newpass12', confirm: 'newpass12' }).success).toBe(true);
  });

  it('needs the current password', () => {
    expect(errorsOf(changePasswordSchema.safeParse({ current: '', password: 'newpass12', confirm: 'newpass12' }))).toEqual({
      current: 'Enter your current password',
    });
  });

  it('needs at least 8 characters', () => {
    expect(errorsOf(changePasswordSchema.safeParse({ current: 'oldpass12', password: 'short', confirm: 'short' })).password).toBe(
      'Use at least 8 characters',
    );
  });

  it('rejects more than 72 characters', () => {
    const long = 'x'.repeat(73);
    expect(errorsOf(changePasswordSchema.safeParse({ current: 'oldpass12', password: long, confirm: long })).password).toBe(
      'Use at most 72 characters',
    );
  });

  it('needs the confirmation to match', () => {
    expect(errorsOf(changePasswordSchema.safeParse({ current: 'oldpass12', password: 'newpass12', confirm: 'newpass13' }))).toEqual({
      confirm: 'Passwords don’t match',
    });
  });

  it('rejects reusing the current password', () => {
    expect(errorsOf(changePasswordSchema.safeParse({ current: 'samepass1', password: 'samepass1', confirm: 'samepass1' }))).toEqual({
      password: 'Choose a password that’s different from your current one',
    });
  });
});

describe('resetPasswordSchema', () => {
  it('accepts matching passwords', () => {
    expect(resetPasswordSchema.safeParse({ password: 'newpass12', confirm: 'newpass12' }).success).toBe(true);
  });

  it('rejects a mismatch', () => {
    const r = resetPasswordSchema.safeParse({ password: 'newpass12', confirm: 'other' });
    expect(r.success).toBe(false);
  });
});
