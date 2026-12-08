import { accessToken } from './auth';

export type AccountStatus = 'ACTIVE' | 'BLOCKED';

export interface Account {
  id: string;
  customerReference: string;
  status: AccountStatus;
  currency: string;
  balance: number;
}

export interface Transaction {
  id: string;
  accountId: string;
  amount: number;
  currency: string;
  merchantCategory: string;
  country: string;
  createdAt: string;
}

export interface Page<T> {
  content: T[];
  totalElements: number;
  totalPages: number;
  number: number;
}

export interface TransferResult {
  sourceAccountId: string;
  destinationAccountId: string;
  amount: number;
  sourceBalance: number;
  destinationBalance: number;
}

export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
  ) {
    super(message);
  }
}

async function request<T>(method: string, path: string, body?: unknown, idempotencyKey?: string): Promise<T> {
  const token = await accessToken();
  const res = await fetch(path, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
      ...(idempotencyKey ? { 'Idempotency-Key': idempotencyKey } : {}),
    },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  if (!res.ok) {
    let message = `Erreur ${res.status}`;
    const problem = await res.json().catch(() => null);
    if (problem) message = problem.detail ?? problem.message ?? problem.title ?? message;
    if (res.status === 401) message = 'Session expirée, veuillez vous reconnecter.';
    if (res.status === 403) message = "Vous n'êtes pas autorisé à effectuer cette opération.";
    if (res.status === 503) message = 'Service momentanément indisponible, réessayez plus tard.';
    throw new ApiError(res.status, message);
  }
  if (res.status === 204) return undefined as T;
  return res.json() as Promise<T>;
}

export const api = {
  myAccounts: () => request<Account[]>('GET', '/api/accounts/me'),
  allAccounts: () => request<Account[]>('GET', '/api/accounts'),
  account: (id: string) => request<Account>('GET', `/api/accounts/${id}`),
  createAccount: (customerReference: string, currency: string, balance: number) =>
    request<Account>('POST', '/api/accounts', { customerReference, currency, balance }),
  updateStatus: (id: string, status: AccountStatus) =>
    request<Account>('PUT', `/api/accounts/${id}/status`, { status }),
  transfer: (sourceAccountId: string, destinationAccountId: string, amount: number, idempotencyKey: string) =>
    request<TransferResult>(
      'POST',
      '/api/accounts/transfer',
      { sourceAccountId, destinationAccountId, amount },
      idempotencyKey,
    ),
  transactions: (accountId: string, page = 0, size = 10) =>
    request<Page<Transaction>>(
      'GET',
      `/api/transactions?accountId=${encodeURIComponent(accountId)}&page=${page}&size=${size}`,
    ),
  createTransaction: (
    t: {
      accountId: string;
      amount: number;
      currency: string;
      merchantCategory: string;
      country: string;
    },
    idempotencyKey: string,
  ) => request<Transaction>('POST', '/api/transactions', t, idempotencyKey),
};

export function isDefinitiveRejection(err: unknown): boolean {
  return err instanceof ApiError && err.status >= 400 && err.status < 500;
}

export function newIdempotencyKey(): string {
  return crypto.randomUUID();
}

export function formatMoney(amount: number, currency: string): string {
  try {
    return new Intl.NumberFormat('fr-FR', { style: 'currency', currency }).format(amount);
  } catch {
    return `${amount.toFixed(2)} ${currency}`;
  }
}

export function shortId(id: string): string {
  return id.slice(0, 8).toUpperCase();
}
