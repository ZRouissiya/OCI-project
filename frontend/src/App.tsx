import { NavLink, Navigate, Route, Routes } from 'react-router-dom';
import { currentUser, logout } from './auth';
import MyAccounts from './pages/MyAccounts';
import AccountDetail from './pages/AccountDetail';
import Transfer from './pages/Transfer';
import Admin from './pages/Admin';

export default function App() {
  const user = currentUser();
  const isAdmin = user.roles.includes('ADMIN');
  const isCustomer = user.roles.includes('CUSTOMER');

  return (
    <div className="layout">
      <header className="topbar">
        <div className="brand">
          <img src="/favicon.svg" alt="" width={28} height={28} />
          <span>BDCC Bank</span>
        </div>
        <nav>
          {isCustomer && <NavLink to="/accounts">Mes comptes</NavLink>}
          {isCustomer && <NavLink to="/transfer">Virement</NavLink>}
          {isAdmin && <NavLink to="/admin">Administration</NavLink>}
          <a href="/swagger-ui.html" target="_blank" rel="noreferrer">
            API
          </a>
        </nav>
        <div className="user">
          <span className="user-name">{user.fullName || user.username}</span>
          <span className="role">{isAdmin ? 'Administrateur' : 'Client'}</span>
          <button className="btn btn-ghost" onClick={logout}>
            Déconnexion
          </button>
        </div>
      </header>

      <main className="content">
        {!isAdmin && !isCustomer ? (
          <p>Votre compte n'a aucun rôle bancaire (ADMIN ou CUSTOMER).</p>
        ) : (
          <Routes>
            <Route path="/" element={<Navigate to={isAdmin ? '/admin' : '/accounts'} replace />} />
            <Route path="/accounts" element={<MyAccounts />} />
            <Route path="/accounts/:id" element={<AccountDetail />} />
            <Route path="/transfer" element={<Transfer />} />
            <Route path="/admin" element={isAdmin ? <Admin /> : <Navigate to="/" replace />} />
            <Route path="*" element={<Navigate to="/" replace />} />
          </Routes>
        )}
      </main>

      <footer className="footer">BDCC Bank · déployé sur Oracle Cloud Infrastructure</footer>
    </div>
  );
}
