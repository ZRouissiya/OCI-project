import React from 'react';
import ReactDOM from 'react-dom/client';
import { BrowserRouter } from 'react-router-dom';
import { initAuth } from './auth';
import App from './App';
import './styles.css';

const root = ReactDOM.createRoot(document.getElementById('root')!);

initAuth()
  .then(() => {
    root.render(
      <React.StrictMode>
        <BrowserRouter>
          <App />
        </BrowserRouter>
      </React.StrictMode>,
    );
  })
  .catch((err) => {
    console.error(err);
    root.render(
      <div className="boot-error">
        <h1>BDCC Bank</h1>
        <p>Le service d'authentification est indisponible. Réessayez dans quelques instants.</p>
      </div>,
    );
  });
