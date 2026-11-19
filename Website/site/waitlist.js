const form = document.querySelector('#waitlist-form');

if (form) {
  const email = form.elements.email;
  const button = form.querySelector('button[type="submit"]');
  const status = document.querySelector('#waitlist-status');
  let pending = false;
  button.disabled = false;
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (pending || !form.reportValidity()) return;
    pending = true;
    email.readOnly = true;
    button.disabled = true;
    button.textContent = 'Joining…';
    form.setAttribute('aria-busy', 'true');
    status.textContent = '';
    status.dataset.state = '';
    try {
      const response = await fetch('/api/waitlist', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: email.value, website: form.elements.website.value }),
        signal: AbortSignal.timeout(12000),
      });
      const result = await response.json();
      if (!response.ok) {
        status.textContent = result.message || 'We couldn’t save your email. Please try again.';
        status.dataset.state = 'error';
        return;
      }
      status.textContent = result.message;
      status.dataset.state = 'success';
      form.reset();
      form.dispatchEvent(new CustomEvent('waitlist:joined', { bubbles: true }));
    } catch {
      status.textContent = 'We couldn’t confirm your signup. Please try again. Repeating it won’t add you twice.';
      status.dataset.state = 'error';
    } finally {
      pending = false;
      email.readOnly = false;
      button.disabled = false;
      button.textContent = 'Join the waitlist';
      form.removeAttribute('aria-busy');
    }
  });
}
