import React from 'react';
import { createRoot } from 'react-dom/client';
import App from './App.jsx';
import './style.css';

// Keep React available for any JSX module compiled with the classic runtime.
globalThis.React = React;

class AppErrorBoundary extends React.Component {
  constructor(props) {
    super(props);
    this.state = { failed: false };
  }
  static getDerivedStateFromError() {
    return { failed: true };
  }
  componentDidCatch(error, info) {
    console.error('[APNA KAAM] App render failed:', error, info);
  }
  render() {
    if (this.state.failed) {
      return (
        <main dir="rtl" style={{minHeight:'100vh',display:'grid',placeItems:'center',padding:24,textAlign:'center',fontFamily:'system-ui,sans-serif'}}>
          <section style={{maxWidth:420}}>
            <h2>ایپ لوڈ نہیں ہو سکی</h2>
            <p>براہِ کرم دوبارہ کوشش کریں۔ آپ کا اکاؤنٹ اور محفوظ معلومات متاثر نہیں ہوئیں۔</p>
            <button type="button" onClick={() => window.location.reload()} style={{padding:'12px 22px',border:0,borderRadius:10,background:'#126b4b',color:'#fff',fontSize:16}}>دوبارہ کھولیں</button>
          </section>
        </main>
      );
    }
    return this.props.children;
  }
}

const rootElement = document.getElementById('root');
if (!rootElement) {
  document.body.innerHTML = '<main style="padding:24px;font-family:system-ui">APNA KAAM could not find its app root. Please reload.</main>';
} else {
  createRoot(rootElement).render(
    <React.StrictMode>
      <AppErrorBoundary><App /></AppErrorBoundary>
    </React.StrictMode>
  );
}
