/** Copyright (c) 2026 Companion contributors. SPDX-License-Identifier: Apache-2.0 */
const label = document.getElementById('status');
const names = {pairing_closed:'The pairing window is closed. Prepare pairing in the local bridge, then retry.',not_paired:'Not paired. Prepare the local bridge, then pair this profile.',paired:'Paired. Waiting for Companion.',connected:'Connected to Companion.',connecting:'Connecting…',disconnected:'Disconnected.',pairing_requested:'Pairing requested…',profile_mismatch:'Another Chrome profile is already paired.',native_host_unavailable:'The local Companion browser bridge is unavailable.',connection_unavailable:'Companion connection unavailable.',cleanup_unconfirmed:'Cleanup is unconfirmed. Control remains blocked.'};
async function request(action){try{const result=await chrome.runtime.sendMessage({action});label.textContent=names[result.status]??'Connection unavailable.';}catch{label.textContent='Extension worker unavailable.';}}
document.getElementById('pair').addEventListener('click',()=>request('pair'));
document.getElementById('disconnect').addEventListener('click',()=>request('disconnect'));
await request('status');

const permissionError = error => String(error?.message ?? error ?? 'Unknown Chrome error').replace(/[\x00-\x1f\x7f]/g, ' ').slice(0, 300);
document.getElementById('popups').addEventListener('click', () => {
  const manifest = chrome.runtime.getManifest();
  if (!manifest.optional_permissions?.includes('webNavigation')) {
    label.textContent = 'Chrome has the old manifest. Reload Companion Browser in chrome://extensions, then reopen this popup.';
    return;
  }
  if (typeof chrome.permissions?.request !== 'function') {
    label.textContent = 'Chrome permission API unavailable in this extension context.';
    return;
  }
  let request;
  try { request = chrome.permissions.request({ permissions: ['webNavigation'] }); }
  catch (error) { label.textContent = 'Chrome rejected popup tracking: ' + permissionError(error); return; }
  Promise.resolve(request).then(granted => {
    if (!granted) { label.textContent = 'Popup tracking was not enabled.'; return; }
    label.textContent = 'Popup tracking enabled. Reconnecting…';
    try { chrome.runtime.reload(); }
    catch (error) { label.textContent = 'Permission granted; reload the extension to activate: ' + permissionError(error); }
  }, error => { label.textContent = 'Chrome rejected popup tracking: ' + permissionError(error); });
});
