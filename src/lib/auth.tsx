import type { Session } from '@supabase/supabase-js';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  createContext,
  use,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type PropsWithChildren,
} from 'react';
import * as Linking from 'expo-linking';
import { Appearance } from 'react-native';

import { fetchMe, type Me } from './api';
import { completeAuthLink } from './auth-links';
import { myTeams } from './teams';
import { supabase } from './supabase';
import type { Squad } from './types';

interface AuthState {
  /** undefined while the stored session is being restored */
  session: Session | null | undefined;
  me: Me | undefined;
  /** Set when the profile/club could not be loaded (e.g. offline). */
  meError: unknown;
  isLoading: boolean;
  userId: string | null;
  isAdmin: boolean;
  /** Squads this user can manage: those they captain, or every squad for admins. */
  managedSquads: Squad[];
  canCaptain: boolean;
  activeSquad: Squad | null;
  setActiveSquadId: (id: number) => void;
  /** The teams this user plays in (a men's/ladies' team and/or a mixed team). */
  myTeams: Squad[];
  /** Which of their own teams the player tabs show. */
  playerTeam: Squad | null;
  setPlayerTeamId: (id: number) => void;
  refreshMe: () => Promise<unknown>;
  signOut: () => Promise<void>;
  /** Outcome of the last email link (sign-up confirmation or password reset), once handled. */
  authLink: { recovery: boolean; error: string | null } | null;
  /** Handle an email link (safe to call more than once for the same link). */
  handleAuthUrl: (url: string | null) => void;
  clearAuthLink: () => void;
}

const AuthContext = createContext<AuthState | null>(null);

const ACTIVE_SQUAD_KEY = 'activeSquadId';
const PLAYER_TEAM_KEY = 'playerTeamId';

function readStoredId(key: string): number | null {
  try {
    const v = localStorage.getItem(key);
    return v ? Number(v) : null;
  } catch {
    return null;
  }
}

function storeId(key: string, id: number) {
  try {
    localStorage.setItem(key, String(id));
  } catch {
    // per-device convenience only
  }
}

export function AuthProvider({ children }: PropsWithChildren) {
  const queryClient = useQueryClient();
  const [session, setSession] = useState<Session | null | undefined>(undefined);
  const [activeSquadId, setActiveSquadIdState] = useState<number | null>(() => readStoredId(ACTIVE_SQUAD_KEY));
  const [playerTeamId, setPlayerTeamIdState] = useState<number | null>(() => readStoredId(PLAYER_TEAM_KEY));

  // Email links are handled here, as soon as the app opens, rather than only on
  // the auth-callback screen: Expo Go can open a fresh copy of the app from a
  // link without routing to that screen.
  const [authLink, setAuthLink] = useState<AuthState['authLink']>(null);
  const handled = useRef(new Set<string>());
  const handleAuthUrl = useCallback((url: string | null) => {
    if (!url || !/(access_token|error_description|error_code)=/.test(url) || handled.current.has(url)) return;
    handled.current.add(url);
    completeAuthLink(url).then((r) =>
      setAuthLink(r.status === 'signed-in' ? { recovery: r.type === 'recovery', error: null } : { recovery: false, error: r.message }),
    );
  }, []);
  useEffect(() => {
    Linking.getInitialURL().then(handleAuthUrl).catch(() => {});
    const sub = Linking.addEventListener('url', ({ url }) => handleAuthUrl(url));
    return () => sub.remove();
  }, [handleAuthUrl]);

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => setSession(data.session ?? null));
    const { data } = supabase.auth.onAuthStateChange((_event, s) => {
      setSession(s ?? null);
    });
    return () => data.subscription.unsubscribe();
  }, []);

  const userId = session?.user.id ?? null;

  const meQuery = useQuery({
    queryKey: ['me', userId],
    queryFn: () => fetchMe(userId!),
    enabled: !!userId,
    staleTime: 60_000,
  });
  const me = meQuery.data;

  // Apply the saved theme preference (system / light / dark).
  useEffect(() => {
    const pref = me?.profile.theme ?? 'system';
    // Not available on web, where the browser's setting is always followed.
    if (typeof Appearance.setColorScheme === 'function') {
      Appearance.setColorScheme(pref === 'system' ? 'unspecified' : pref);
    }
  }, [me?.profile.theme]);

  const isAdmin = me?.membership?.role === 'admin';
  const managedSquads = useMemo(() => {
    if (!me) return [];
    return isAdmin ? me.squads : me.squads.filter((s) => s.captain_id === userId);
  }, [me, isAdmin, userId]);

  const activeSquad =
    managedSquads.find((s) => s.id === activeSquadId) ??
    managedSquads.find((s) => me?.mySquadIds.includes(s.id)) ??
    managedSquads[0] ??
    null;

  const setActiveSquadId = useCallback((id: number) => {
    setActiveSquadIdState(id);
    storeId(ACTIVE_SQUAD_KEY, id);
  }, []);

  const teams = useMemo(() => (me ? myTeams(me.squads, me.mySquadIds) : []), [me]);
  const playerTeam = teams.find((s) => s.id === playerTeamId) ?? teams[0] ?? null;
  const setPlayerTeamId = useCallback((id: number) => {
    setPlayerTeamIdState(id);
    storeId(PLAYER_TEAM_KEY, id);
  }, []);

  const signOut = useCallback(async () => {
    await supabase.auth.signOut();
    queryClient.clear();
  }, [queryClient]);

  const value: AuthState = {
    session,
    me,
    meError: meQuery.error,
    isLoading: session === undefined || (!!userId && meQuery.isPending),
    userId,
    isAdmin,
    managedSquads,
    canCaptain: managedSquads.length > 0,
    activeSquad,
    setActiveSquadId,
    myTeams: teams,
    playerTeam,
    setPlayerTeamId,
    refreshMe: () => queryClient.invalidateQueries({ queryKey: ['me'] }),
    signOut,
    authLink,
    handleAuthUrl,
    clearAuthLink: () => setAuthLink(null),
  };

  return <AuthContext value={value}>{children}</AuthContext>;
}

export function useAuth() {
  const ctx = use(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
}

type SignedIn = AuthState & {
  userId: string;
  me: Me;
  membership: NonNullable<Me['membership']>;
  club: NonNullable<Me['membership']>['club'];
};

const EMPTY_CLUB = { id: 0, name: '', join_code: '' };
const EMPTY_MEMBERSHIP: NonNullable<Me['membership']> = { club_id: 0, role: 'member', club: EMPTY_CLUB };
const EMPTY_ME: Me = {
  profile: { id: '', first_name: '', surname: '', theme: 'system', expo_push_token: null, notifications_enabled: false, avatar_path: null, gender: null },
  membership: EMPTY_MEMBERSHIP,
  squads: [],
  mySquadIds: [],
};

/**
 * For screens that are only reachable when signed in to a club (the root
 * navigator guards them). While screens are being torn down after signing
 * out or leaving a club, empty placeholders are returned instead of
 * throwing, so nothing crashes mid-transition.
 */
export function useSignedIn(): SignedIn {
  const auth = useAuth();
  const me = auth.me ?? EMPTY_ME;
  const membership = me.membership ?? EMPTY_MEMBERSHIP;
  return { ...auth, userId: auth.userId ?? '', me, membership, club: membership.club };
}
