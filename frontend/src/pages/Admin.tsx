import { FormEvent, useState } from 'react';
import { Link } from 'react-router-dom';
import { Account, api, formatMoney } from '../api';
import { Alert, Loading, StatusBadge, useAsync } from '../ui';

export default function Admin() {
  const accounts = useAsync(() => api.allAccounts(), []);
  const [customer, setCustomer] = useState('');
  const [currency, setCurrency] = useState('MAD');
  const [balance, setBalance] = useState('0');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: 'error' | 'success'; text: string } | null>(null);

  async function create(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setMsg(null);
    try {
      const a = await api.createAccount(customer.trim(), currency.toUpperCase(), Number(balance));
      setMsg({ kind: 'success', text: `Compte créé pour ${a.customerReference}.` });
      setCustomer('');
      setBalance('0');
      accounts.reload();
    } catch (err) {
      setMsg({ kind: 'error', text: (err as Error).message });
    } finally {
      setBusy(false);
    }
  }

  async function toggle(a: Account) {
    setMsg(null);
    try {
      await api.updateStatus(a.id, a.status === 'ACTIVE' ? 'BLOCKED' : 'ACTIVE');
      accounts.reload();
    } catch (err) {
      setMsg({ kind: 'error', text: (err as Error).message });
    }
  }

  return (
    <section>
      <h1>Administration des comptes</h1>
      <div className="grid-2 admin">
        <div className="card">
          <h2>Ouvrir un compte</h2>
          <form onSubmit={create} className="form">
            <label>
              Référence client (identifiant Keycloak)
              <input required placeholder="customer1" value={customer} onChange={(e) => setCustomer(e.target.value)} />
            </label>
            <label>
              Devise
              <input required minLength={3} maxLength={3} value={currency} onChange={(e) => setCurrency(e.target.value)} />
            </label>
            <label>
              Solde initial
              <input type="number" min="0" step="0.01" value={balance} onChange={(e) => setBalance(e.target.value)} />
            </label>
            <button className="btn" disabled={busy}>
              {busy ? 'Création…' : 'Créer le compte'}
            </button>
            {msg && <Alert kind={msg.kind}>{msg.text}</Alert>}
          </form>
        </div>

        <div className="card">
          <h2>Tous les comptes</h2>
          {accounts.loading && <Loading />}
          {accounts.error && <Alert kind="error">{accounts.error}</Alert>}
          {accounts.data && (
            <table className="table">
              <thead>
                <tr>
                  <th>Client</th>
                  <th>Identifiant</th>
                  <th className="right">Solde</th>
                  <th>Statut</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                {accounts.data.map((a) => (
                  <tr key={a.id}>
                    <td>{a.customerReference}</td>
                    <td>
                      <Link to={`/accounts/${a.id}`}>
                        <code className="small">{a.id}</code>
                      </Link>
                    </td>
                    <td className="right">{formatMoney(a.balance, a.currency)}</td>
                    <td>
                      <StatusBadge status={a.status} />
                    </td>
                    <td>
                      <button className="btn btn-ghost small" onClick={() => toggle(a)}>
                        {a.status === 'ACTIVE' ? 'Bloquer' : 'Débloquer'}
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>
      </div>
    </section>
  );
}
