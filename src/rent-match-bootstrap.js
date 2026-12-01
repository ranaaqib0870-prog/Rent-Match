// Load React into the global scope before evaluating Rent Match or any
// dependent module that may still contain classic JSX references.
import React from 'react';

globalThis.React = React;

import('./rent-match.js').catch((error) => {
  console.error('[Rent Match] Module startup failed:', error);
  const app = document.getElementById('app');
  if (app) {
    const message = String(error?.message || error || 'Unknown startup error');
    app.innerHTML = '<section style="max-width:620px;margin:36px auto;padding:24px;background:#fff;border:1px solid #dce7df;border-radius:16px;color:#17352a;font:16px/1.7 system-ui,sans-serif"><h2>Rent Match شروع نہیں ہو سکا</h2><p>ایپ شروع ہونے میں خرابی پیش آئی۔</p><pre style="white-space:pre-wrap;overflow-wrap:anywhere;direction:ltr">' +
      message.replace(/[&<>"]/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c])) +
      '</pre><button onclick="location.reload()" style="background:#126b4b;color:white;border:0;border-radius:9px;padding:11px 16px;font:inherit">دوبارہ کوشش کریں / Reload</button></section>';
  }
});
