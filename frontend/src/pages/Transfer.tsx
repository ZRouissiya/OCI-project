import { FormEvent, useState } from 'react';
import { api, formatMoney, isDefinitiveRejection, newIdempotencyKey, shortId } from '../api';
import { Alert, Loading, useAsync } from '../ui';

export default function Transfer() {
  const accounts = useAsync(() => api.myAccounts(), []);
  const [source, setSource] = useState('');
  const [destination, setDestination] = useState('');
  const [amount, setAmount] = useState('');
  const [busy, setBusy] = useState(false);
  const [transferKey, setTransferKey] = useState(newIdempotencyKey);
  const [msg, setMsg] = useState<{ kind: 'error' | 'success'; text: string } | null>(null);

  const src = accounts.data?.find((a) => a.id === source) ?? accounts.data?.[0];

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!src) return;
    setBusy(true);
    setMsg(null);
    try {
      const r = await api.transfer(src.id, destination.trim(), Number(amount), transferKey);
      setTransferKey(newIdempotencyKey());
      setMsg({
        kind: 'success',
        text: `Virement effectué. Nouveau solde : ${formatMoney(r.sourceBalance, src.currency)}.`,
      });
      setAmount('');
      accounts.reload();
    } catch (err) {
      if (isDefinitiveRejection(err)) setTransferKey(newIdempotencyKey());
      setMsg({ kind: 'error', text: (err as Error).message });
    } finally {
      setBusy(false);
    }
  }

  return (
    <section>
      <h1>Virement</h1>
      {accounts.loading && <Loading />}
      {accounts.error && <Alert kind="error">{accounts.error}</Alert>}
      {accounts.data && accounts.data.length === 0 && <p className="muted">Aucun compte disponible.</p>}
      {src && (
        <div className="card narrow">
          <form onSubmit={submit} className="form">
            <label>
              Compte à débiter
              <select value={src.id} onChange={(e) => setSource(e.target.value)}>
                {accounts.data!.map((a) => (
                  <option key={a.id} value={a.id}>
                    {shortId(a.id)} · {formatMoney(a.balance, a.currency)}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Identifiant du compte bénéficiaire
              <input
                required
                placeholder="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
                pattern="[0-9a-fA-F-]{36}"
                value={destination}
                onChange={(e) => setDestination(e.target.value)}
              />
            </label>
            <label>
              Montant ({src.currency})
              <input type="number" min="0.01" step="0.01" required value={amount} onChange={(e) => setAmount(e.target.value)} />
            </label>
            <button className="btn" disabled={busy}>
              {busy ? 'Envoi…' : 'Valider le virement'}
            </button>
            {msg && <Alert kind={msg.kind}>{msg.text}</Alert>}
          </form>
        </div>
      )}
    </section>
  );
}
