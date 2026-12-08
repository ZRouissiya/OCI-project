import { Link } from 'react-router-dom';
import { api, formatMoney, shortId } from '../api';
import { Alert, Loading, StatusBadge, useAsync } from '../ui';

export default function MyAccounts() {
  const { data, error, loading } = useAsync(() => api.myAccounts(), []);

  return (
    <section>
      <h1>Mes comptes</h1>
      {loading && <Loading />}
      {error && <Alert kind="error">{error}</Alert>}
      {data && data.length === 0 && (
        <p className="muted">Aucun compte n'est encore ouvert à votre nom. Contactez votre conseiller.</p>
      )}
      <div className="cards">
        {data?.map((a) => (
          <Link key={a.id} to={`/accounts/${a.id}`} className="card card-link">
            <div className="card-head">
              <span className="muted">Compte n° {shortId(a.id)}</span>
              <StatusBadge status={a.status} />
            </div>
            <div className="amount">{formatMoney(a.balance, a.currency)}</div>
            <div className="muted">Voir le détail et les opérations →</div>
          </Link>
        ))}
      </div>
    </section>
  );
}
