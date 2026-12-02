import {
  DMSans_400Regular,
  DMSans_500Medium,
  DMSans_600SemiBold,
  DMSans_700Bold,
} from '@expo-google-fonts/dm-sans';
import { DMSerifDisplay_400Regular } from '@expo-google-fonts/dm-serif-display';
import { focusManager, QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { DarkTheme, DefaultTheme, router, Stack, ThemeProvider } from 'expo-router';
import { useFonts } from 'expo-font';
import * as SplashScreen from 'expo-splash-screen';
import { StatusBar } from 'expo-status-bar';
import { useEffect } from 'react';
import { AppState, Platform, View } from 'react-native';

import { Button } from '@/components/Button';
import { CloseButton } from '@/components/CloseButton';
import { EmptyState } from '@/components/Bits';
import { AuthProvider, useAuth } from '@/lib/auth';
import { errorMessage } from '@/lib/errors';
import { registerForPush, useNotificationRouting } from '@/lib/notifications';
import { font, space, useTheme } from '@/theme';

SplashScreen.preventAutoHideAsync();

const queryClient = new QueryClient({
  defaultOptions: {
    queries: { retry: 1, staleTime: 30_000 },
  },
});

// Refetch stale data when the app comes back to the foreground.
if (Platform.OS !== 'web') {
  AppState.addEventListener('change', (state) => focusManager.setFocused(state === 'active'));
}

export default function RootLayout() {
  // Brand fonts (PixelNate159 Terracotta). If loading fails the app falls back to system fonts.
  const [fontsLoaded, fontError] = useFonts({
    DMSans_400Regular,
    DMSans_500Medium,
    DMSans_600SemiBold,
    DMSans_700Bold,
    DMSerifDisplay_400Regular,
  });
  if (!fontsLoaded && !fontError) return null;

  return (
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <ThemedApp />
      </AuthProvider>
    </QueryClientProvider>
  );
}

function ThemedApp() {
  const { c, isDark } = useTheme();
  const base = isDark ? DarkTheme : DefaultTheme;
  const navTheme = {
    ...base,
    colors: {
      ...base.colors,
      primary: c.accent,
      background: c.background,
      card: c.background,
      text: c.text,
      border: c.border,
    },
    fonts: {
      regular: { fontFamily: font.body, fontWeight: 'normal' as const },
      medium: { fontFamily: font.medium, fontWeight: 'normal' as const },
      bold: { fontFamily: font.bold, fontWeight: 'normal' as const },
      heavy: { fontFamily: font.bold, fontWeight: 'normal' as const },
    },
  };
  return (
    <ThemeProvider value={navTheme}>
      <StatusBar style={isDark ? 'light' : 'dark'} />
      <RootNavigator />
    </ThemeProvider>
  );
}

function RootNavigator() {
  const { session, me, meError, isLoading, canCaptain, userId, refreshMe, signOut, authLink } = useAuth();
  const { c } = useTheme();
  const signedIn = !!session;
  const inClub = !!me?.membership;
  // A password-reset link has signed the player in: until they choose a new
  // password, "Choose a new password" is the only screen on offer, so the app
  // can't land on Home instead. (A one-off router.replace here was lost when
  // the navigator remounted after sign-in.) reset-password clears this.
  const recovering = signedIn && !!authLink?.recovery;

  // Email links that failed: show why (auth-callback shows the message).
  useEffect(() => {
    if (!isLoading && authLink?.error) router.replace('/auth-callback');
  }, [authLink, isLoading]);

  useEffect(() => {
    if (!isLoading) SplashScreen.hideAsync();
  }, [isLoading]);

  // Register this device for push once the player is in a club.
  const wantsPush = inClub && me?.profile.notifications_enabled;
  useEffect(() => {
    if (wantsPush && userId) registerForPush(userId).catch(() => {});
  }, [wantsPush, userId]);

  useNotificationRouting(inClub);

  if (isLoading) return null;

  if (signedIn && !me && meError) {
    return (
      <View style={{ flex: 1, justifyContent: 'center', padding: space.xl, gap: space.lg, backgroundColor: c.background }}>
        <EmptyState icon="cloud-offline-outline" title="Can’t reach the club" message={errorMessage(meError)} />
        <Button title="Try again" onPress={() => refreshMe()} />
        <Button title="Sign out" variant="ghost" onPress={signOut} />
      </View>
    );
  }

  const header = {
    headerShown: true,
    headerBackButtonDisplayMode: 'minimal' as const,
    headerShadowVisible: false,
    headerStyle: { backgroundColor: c.background },
    headerTintColor: c.accent,
    headerTitleStyle: { color: c.text, fontFamily: font.bold },
  };
  // Pop-up screens get a clear Close button; swiping down still closes them too.
  const modal = { ...header, presentation: 'modal' as const, headerLeft: () => <CloseButton /> };

  return (
    <Stack screenOptions={{ headerShown: false, contentStyle: { backgroundColor: c.background } }}>
      <Stack.Protected guard={signedIn && inClub && !recovering}>
        <Stack.Screen name="(member)" />
        <Stack.Screen name="fixture/[id]" options={{ ...header, title: 'Fixture' }} />
        <Stack.Screen name="result/[fixtureId]" options={{ ...header, title: 'Result' }} />
        <Stack.Screen name="league/[divisionId]" options={{ ...header, title: 'League table' }} />
        <Stack.Screen name="fixture-chat/[id]" options={{ ...header, title: 'Chat' }} />
        <Stack.Screen name="club-chat" options={{ ...header, title: 'Club chat' }} />
        <Stack.Screen
          name="availability/[fixtureId]"
          options={{
            presentation: 'formSheet',
            sheetAllowedDetents: [0.6, 1],
            sheetGrabberVisible: true,
            sheetCornerRadius: 28,
            contentStyle: { backgroundColor: c.background },
          }}
        />
        <Stack.Screen name="give-feedback/[matchId]" options={{ ...modal, title: 'Rate your partner' }} />
        <Stack.Screen name="injury" options={{ ...modal, title: 'Injury status' }} />
        <Stack.Screen name="away-dates" options={{ ...modal, title: 'Away dates' }} />
        <Stack.Screen name="send-result/[fixtureId]" options={{ ...modal, title: 'Send the score' }} />
        <Stack.Screen name="profile" options={{ ...modal, title: 'Profile' }} />
        <Stack.Screen name="change-password" options={{ ...modal, title: 'Change password' }} />

        <Stack.Protected guard={canCaptain}>
          <Stack.Screen name="(captain)" />
          <Stack.Screen name="player/[id]" options={{ ...header, title: 'Player' }} />
          <Stack.Screen name="add-players" options={{ ...modal, title: 'Add players' }} />
          <Stack.Screen name="fixture-edit" options={{ ...modal, title: 'Fixture' }} />
          <Stack.Screen name="result-entry/[fixtureId]" options={{ ...modal, title: 'Enter result' }} />
          <Stack.Screen name="borrow/[fixtureId]" options={{ ...modal, title: 'Borrow a player' }} />
        </Stack.Protected>
      </Stack.Protected>

      <Stack.Protected guard={signedIn && !inClub && !recovering}>
        <Stack.Screen name="onboarding" />
      </Stack.Protected>

      <Stack.Protected guard={!signedIn}>
        <Stack.Screen name="(auth)" />
      </Stack.Protected>

      <Stack.Protected guard={signedIn}>
        <Stack.Screen name="reset-password" options={{ ...header, title: 'New password' }} />
      </Stack.Protected>

      {/* Email links land here whatever the sign-in state. */}
      <Stack.Screen name="auth-callback" />
    </Stack>
  );
}
