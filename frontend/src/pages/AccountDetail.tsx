import { FormEvent, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { api, formatMoney, isDefinitiveRejection, newIdempotencyKey, shortId } from '../api';
import { Alert, Loading, StatusBadge, useAsync } from '../ui';

const CATEGORIES = ['Alimentation', 'Restauration', 'Transport', 'Shopping', 'Santé', 'Loisirs', 'Autre'];

export default function AccountDetail() {
  const { id = '' } = useParams();
  const [page, setPage] = useState(0);
  const account = useAsync(() => api.account(id), [id]);
  const txs = useAsync(() => api.transactions(id, page), [id, page]);

  const [amount, setAmount] = useState('');
  const [category, setCategory] = useState(CATEGORIES[0]);
  const [country, setCountry] = useState('MA');
  const [busy, setBusy] = useState(false);
  const [paymentKey, setPaymentKey] = useState(newIdempotencyKey);
  const [msg, setMsg] = useState<{ kind: 'error' | 'success'; text: string } | null>(null);

  async function pay(e: FormEvent) {
    e.preventDefault();
    if (!account.data) return;
    setBusy(true);
    setMsg(null);
    try {
      await api.createTransaction({
        accountId: id,
        amount: Number(amount),
        currency: account.data.currency,
        merchantCategory: category,
        country: country.toUpperCase(),
      }, paymentKey);
      setPaymentKey(newIdempotencyKey());
      setMsg({ kind: 'success', text: 'Paiement enregistré.' });
      setAmount('');
      setPage(0);
      account.reload();
      txs.reload();
    } catch (err) {
      if (isDefinitiveRejection(err)) setPaymentKey(newIdempotencyKey());
      setMsg({ kind: 'error', text: (err as Error).message });
    } finally {
      setBusy(false);
    }
  }

  return (
    <section>
      <Link to="/" className="back">
        ← Retour
      </Link>
      {account.loading && <Loading />}
      {account.error && <Alert kind="error">{account.error}</Alert>}
      {account.data && (
        <div className="card hero">
          <div className="card-head">
            <span>
              Compte n° {shortId(account.data.id)} · {account.data.customerReference}
            </span>
            <StatusBadge status={account.data.status} />
          </div>
          <div className="amount big">{formatMoney(account.data.balance, account.data.currency)}</div>
          <code className="muted small">{account.data.id}</code>
        </div>
      )}

      <div className="grid-2">
        <div className="card">
          <h2>Nouveau paiement</h2>
          <form onSubmit={pay} className="form">
            <label>
              Montant ({account.data?.currency ?? ''})
              <input type="number" min="0.01" step="0.01" required value={amount} onChange={(e) => setAmount(e.target.value)} />
            </label>
            <label>
              Catégorie du commerçant
              <select value={category} onChange={(e) => setCategory(e.target.value)}>
                {CATEGORIES.map((c) => (
                  <option key={c}>{c}</option>
                ))}
              </select>
            </label>
            <label>
              Pays (code ISO)
              <input maxLength={2} required pattern="[A-Za-z]{2}" value={country} onChange={(e) => setCountry(e.target.value)} />
            </label>
            <button className="btn" disabled={busy || account.data?.status !== 'ACTIVE'}>
              {busy ? 'Envoi…' : 'Payer'}
            </button>
            {msg && <Alert kind={msg.kind}>{msg.text}</Alert>}
          </form>
        </div>

        <div className="card">
          <h2>Dernières opérations</h2>
          {txs.loading && <Loading />}
          {txs.error && <Alert kind="error">{txs.error}</Alert>}
          {txs.data && txs.data.content.length === 0 && <p className="muted">Aucune opération.</p>}
          {txs.data && txs.data.content.length > 0 && (
            <>
              <table className="table">
                <thead>
                  <tr>
                    <th>Date</th>
                    <th>Catégorie</th>
                    <th>Pays</th>
                    <th className="right">Montant</th>
                  </tr>
                </thead>
                <tbody>
                  {txs.data.content.map((t) => (
                    <tr key={t.id}>
                      <td>{new Date(t.createdAt).toLocaleString('fr-FR')}</td>
                      <td>{t.merchantCategory}</td>
                      <td>{t.country}</td>
                      <td className="right">−{formatMoney(t.amount, t.currency)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
              <div className="pager">
                <button className="btn btn-ghost" disabled={page === 0} onClick={() => setPage(page - 1)}>
                  Précédent
                </button>
                <span className="muted">
                  Page {txs.data.number + 1} / {Math.max(txs.data.totalPages, 1)}
                </span>
                <button className="btn btn-ghost" disabled={page + 1 >= txs.data.totalPages} onClick={() => setPage(page + 1)}>
                  Suivant
                </button>
              </div>
            </>
          )}
        </div>
      </div>
    </section>
  );
}
