import Keycloak from 'keycloak-js';

export const keycloak = new Keycloak({
  url: `${window.location.origin}/auth`,
  realm: 'bdcc-bank',
  clientId: 'bank-app',
});

export type Role = 'ADMIN' | 'CUSTOMER';

export interface CurrentUser {
  username: string;
  fullName: string;
  roles: Role[];
}

export async function initAuth(): Promise<void> {
  await keycloak.init({
    onLoad: 'login-required',
    pkceMethod: 'S256',
    checkLoginIframe: false,
  });
  keycloak.onTokenExpired = () => {
    keycloak.updateToken(30).catch(() => keycloak.login());
  };
}

export function currentUser(): CurrentUser {
  const t = (keycloak.tokenParsed ?? {}) as Record<string, unknown>;
  const roles = ((t.roles as string[] | undefined) ?? []).filter(
    (r): r is Role => r === 'ADMIN' || r === 'CUSTOMER',
  );
  const first = (t.given_name as string | undefined) ?? '';
  const last = (t.family_name as string | undefined) ?? '';
  return {
    username: (t.preferred_username as string | undefined) ?? '',
    fullName: `${first} ${last}`.trim(),
    roles,
  };
}

export async function accessToken(): Promise<string> {
  await keycloak.updateToken(30);
  return keycloak.token ?? '';
}

export function logout(): void {
  keycloak.logout({ redirectUri: window.location.origin + '/' });
}
