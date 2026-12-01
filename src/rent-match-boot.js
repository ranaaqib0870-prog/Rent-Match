// Reliable startup wrapper for the standalone Rent Match page.
// Keep a visible fallback if the application module fails before it can mount.
const app = document.getElementById('app');
window.__rentMatchBootComplete = false;
window.__rentMatchBootReady = () => { window.__rentMatchBootComplete = true; };
const showStartupError = (error) => {
  if (!app || window.__rentMatchBootComplete) return;
  const message = String(error?.message || error || 'Unknown startup error')
    .replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  app.innerHTML = `
    <section style="max-width:620px;margin:36px auto;padding:24px;background:#fff;border:1px solid #dce7df;border-radius:16px;color:#17352a;font-family:system-ui,sans-serif;line-height:1.7">
      <h2 style="margin-top:0">Rent Match شروع نہیں ہو سکا</h2>
      <p>صفحہ کھل گیا ہے لیکن ایپ شروع ہونے میں خرابی پیش آئی۔ براہِ کرم یہ پیغام سپورٹ کو بھیجیں۔</p>
      <pre style="white-space:pre-wrap;overflow-wrap:anywhere;background:#f3f7f4;padding:12px;border-radius:8px;font-size:13px" dir="ltr">${message}</pre>
      <button type="button" onclick="location.reload()" style="background:#126b4b;color:#fff;border:0;border-radius:9px;padding:11px 16px;font:inherit">دوبارہ کوشش کریں / Reload</button>
      <p><a href="/" style="color:#126b4b">APNA KAAM پر واپس جائیں</a></p>
    </section>`;
};
if (app) app.innerHTML = '<div style="padding:24px;text-align:center;color:#176346;font-family:system-ui,sans-serif">Rent Match شروع ہو رہی ہے…</div>';
window.addEventListener('error', (event) => {
  if (!window.__rentMatchBootComplete) showStartupError(event.error || event.message);
});
window.addEventListener('unhandledrejection', (event) => {
  if (!window.__rentMatchBootComplete) showStartupError(event.reason);
});
import('./rent-match.js').catch((error) => {
  console.error('[Rent Match] Module failed to load:', error);
  showStartupError(error);
});
setTimeout(() => {
  if (!window.__rentMatchBootComplete) {
    showStartupError('Application startup did not finish within 12 seconds. Check the browser console and network connection.');
  }
}, 12000);
