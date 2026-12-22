// The install command's Copy button. When it has worked, the notch is as glad as after a signup.
for (const button of document.querySelectorAll('[data-copy]')) {
  const label = button.textContent;
  let back;
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(button.dataset.copy);
      button.textContent = 'Copied';
      button.dispatchEvent(new CustomEvent('install:copied', { bubbles: true }));
    } catch {
      // No clipboard access: the command is marked, so ⌘C copies it.
      getSelection().selectAllChildren(button.previousElementSibling);
      button.textContent = 'Press ⌘C';
    }
    clearTimeout(back);
    back = setTimeout(() => { button.textContent = label; }, 2400);
  });
}
