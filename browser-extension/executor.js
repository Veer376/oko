/**
 * Copyright (c) Microsoft Corporation.
 * Copyright (c) 2026 Companion contributors.
 * SPDX-License-Identifier: Apache-2.0
 * Adapted from Playwright v1.64.1 packages/extension/src/relayConnection.ts.
 * Companion changes: explicit acquisition, global controller epochs, no tab
 * groups/automatic reattachment, exact child-session scoping and drained cleanup.
 */
const uuid = value => typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const positive = value => Number.isSafeInteger(value) && value > 0;
const supportedURL = value => { try { const url = new URL(value); return ['http:', 'https:'].includes(url.protocol) || url.href === 'about:blank'; } catch { return false; } };
const blockedCDP = new Set(['Browser.close', 'Target.createTarget', 'Target.closeTarget', 'Target.activateTarget', 'Target.attachToTarget', 'Target.attachToBrowserTarget']);
export class ExecutorError extends Error { constructor(code) { super(code); this.code = code; } }
const fail = code => { throw new ExecutorError(code); };
const safeTab = tab => ({ id: tab.id, windowId: tab.windowId, title: typeof tab.title === 'string' ? tab.title.slice(0, 4096) : '', url: typeof tab.url === 'string' ? tab.url.slice(0, 16384) : '', active: tab.active === true, ...(Number.isFinite(tab.lastAccessed) ? { lastAccessed: tab.lastAccessed } : {}), ...(positive(tab.openerTabId) ? { openerTabId: tab.openerTabId } : {}) });

/** Chrome owns tab identity. Each acquired debugger belongs to one connection/epoch. */
export class ExtensionExecutor {
  constructor(chromeAPI, profileId, { makeUUID = () => crypto.randomUUID(), now = () => Date.now(), monotonic = () => performance.now(), pause = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds)), createdTabTimeoutMs = 4000, navigationGranted = false } = {}) {
    if (!uuid(profileId)) fail('invalid_profile');
    this.chrome = chromeAPI; this.profileId = profileId; this.browserEpoch = makeUUID(); this.now = now;
    if (!Number.isSafeInteger(createdTabTimeoutMs) || createdTabTimeoutMs < 1 || createdTabTimeoutMs > 5000) fail('invalid_readiness_timeout');
    this.monotonic = monotonic; this.pause = pause; this.createdTabTimeoutMs = createdTabTimeoutMs;
    this.popupRelations = new Map(); this.popupOverflow = false; this.navigationTracking = false; this.navigationListener = null;
    this.connections = new Map(); this.owner = null; this.selectionSequence = 0; this.listeners = [];
    const listen = (event, listener) => { event.addListener(listener); this.listeners.push(() => event.removeListener(listener)); };
    if (navigationGranted) this.enableNavigationTracking();
    for (const event of [chromeAPI.tabs.onActivated, chromeAPI.windows.onFocusChanged]) if (event) listen(event, () => ++this.selectionSequence);
    if (chromeAPI.tabs.onReplaced) listen(chromeAPI.tabs.onReplaced, (_added, removed) => { ++this.selectionSequence; this.removeTab(removed, 'target_replaced'); });
    listen(chromeAPI.debugger.onEvent, (source, method, params) => this.onDebuggerEvent(source, method, params));
    listen(chromeAPI.debugger.onDetach, (source, reason) => this.removeTab(source.tabId, reason));
    listen(chromeAPI.tabs.onRemoved, tabId => { ++this.selectionSequence; this.removeTab(tabId, 'target_closed'); });
  }
  enableNavigationTracking() {
    if (this.navigationTracking) return;
    const event = this.chrome.webNavigation?.onCreatedNavigationTarget; if (!event) return;
    this.popupRelations.clear(); this.popupOverflow = false;
    this.navigationListener = details => {
      if (!positive(details?.tabId) || !positive(details?.sourceTabId) || details.tabId === details.sourceTabId || !Number.isSafeInteger(details.sourceFrameId) || details.sourceFrameId < 0) return;
      if (!this.popupRelations.has(details.tabId) && this.popupRelations.size >= 4096) { this.popupOverflow = true; return; }
      const old = this.popupRelations.get(details.tabId);
      if (old && (old.sourceTabId !== details.sourceTabId || old.sourceFrameId !== details.sourceFrameId)) { this.popupOverflow = true; return; }
      this.popupRelations.set(details.tabId, { sourceTabId: details.sourceTabId, sourceFrameId: details.sourceFrameId });
    };
    event.addListener(this.navigationListener); this.navigationTracking = true;
  }
  disableNavigationTracking() {
    if (this.navigationListener) this.chrome.webNavigation?.onCreatedNavigationTarget?.removeListener(this.navigationListener);
    this.navigationListener = null; this.navigationTracking = false; this.popupRelations.clear(); this.popupOverflow = false;
  }
  register(id, send) {
    if (!uuid(id) || typeof send !== 'function' || this.connections.has(id)) fail('invalid_connection');
    this.connections.set(id, { id, send, closed: false, lastRequest: -1, ended: new Set() });
  }
  connection(id) { const connection = this.connections.get(id); if (!connection || connection.closed) fail('connection_closed'); return connection; }
  assert(owner) {
    if (!owner || this.owner !== owner || owner.phase !== 'active' || owner.connection.closed) fail('execution_retired');
  }
  owned(connection, epoch) {
    if (!uuid(epoch)) fail('invalid_epoch');
    const owner = this.owner;
    if (!owner || owner.connection !== connection || owner.epoch !== epoch) fail('not_controller');
    this.assert(owner); return owner;
  }
  activate(connection, epoch) {
    if (!uuid(epoch)) fail('invalid_epoch');
    if (connection.ended.has(epoch)) fail('execution_retired');
    if (this.owner) {
      if (this.owner.connection === connection && this.owner.epoch === epoch && this.owner.phase === 'active') return { active: true };
      fail(this.owner.phase === 'active' ? 'competing_controller' : 'cleanup_unconfirmed');
    }
    if (connection.ended.size >= 4096) fail('connection_rotation_required');
    this.owner = { connection, epoch, phase: 'active', tabs: new Map(), createdTabs: new Set(), acquiring: new Set(), pending: new Set(), cleanupWaiters: new Set(), cleanup: null };
    return { active: true };
  }
  async eligibleWindows() { return (await this.chrome.windows.getAll({ windowTypes: ['normal', 'popup'] })).filter(window => ['normal', 'popup'].includes(window.type) && !window.incognito && positive(window.id)); }
  async inventory() {
    const windows = await this.eligibleWindows(), ids = new Set(windows.map(window => window.id));
    const tabs = (await this.chrome.tabs.query({})).filter(tab => ids.has(tab.windowId) && positive(tab.id) && !tab.incognito && supportedURL(tab.url));
    let last; try { last = await this.chrome.windows.getLastFocused({ windowTypes: ['normal', 'popup'] }); } catch { }
    const selected = last && ids.has(last.id) ? last : null;
    const popupPermission = this.chrome.permissions?.contains ? await this.chrome.permissions.contains({ permissions: ['webNavigation'] }) : null;
    return { profileId: this.profileId, browserEpoch: this.browserEpoch, popupTracking: this.navigationTracking, popupPermission, popupAPIAvailable: !!this.chrome.webNavigation?.onCreatedNavigationTarget, selectionSequence: this.selectionSequence, tabs: tabs.map(safeTab), lastFocusedWindowId: selected?.id ?? null, selectionSource: selected ? (selected.focused ? 'focused' : 'last_focused') : 'unavailable' };
  }
  async choose(owner, selector) {
    if (!selector || typeof selector !== 'object' || (selector.current === true) === positive(selector.tabId) || Object.keys(selector).some(key => !['current', 'tabId'].includes(key))) fail('invalid_target');
    const windows = await this.eligibleWindows(); this.assert(owner);
    let tab, source = 'explicit'; const sequence = this.selectionSequence, observedAt = this.now();
    if (selector.current === true) {
      const selected = await this.chrome.tabs.query({ active: true, lastFocusedWindow: true }); this.assert(owner);
      const eligible = selected.filter(candidate => windows.some(window => window.id === candidate.windowId) && !candidate.incognito && supportedURL(candidate.url));
      if (eligible.length !== 1) fail('current_tab_unavailable'); tab = eligible[0];
      source = windows.find(window => window.id === tab.windowId)?.focused ? 'focused' : 'last_focused';
    } else { tab = await this.chrome.tabs.get(selector.tabId); this.assert(owner); }
    if (!positive(tab?.id) || !windows.some(window => window.id === tab.windowId) || tab.incognito || !supportedURL(tab.url)) fail('target_unavailable');
    return { tab, selection: { source, sequence, observedAt } };
  }
  async acquire(owner, selector) {
    const chosen = await this.choose(owner, selector); this.assert(owner);
    const id = chosen.tab.id;
    if (owner.acquiring.has(id)) fail('acquisition_pending');
    owner.acquiring.add(id);
    try {
      let record = owner.tabs.get(id);
      if (!record) {
        try { await this.chrome.debugger.attach({ tabId: id }, '1.3'); } catch { fail('debugger_unavailable'); }
        // Retain ownership before checking retirement: cleanup must see a late attach.
        record = { tabId: id, created: owner.createdTabs.has(id), targetInfo: null, children: new Set(), childTargets: new Map(), heldKeys: new Map(), heldMouse: new Map(), focusEmulated: false, dialogs: new Map(), inputCleanup: null };
        owner.tabs.set(id, record); this.assert(owner);
      }
      const info = await this.chrome.debugger.sendCommand({ tabId: id }, 'Target.getTargetInfo'); this.assert(owner);
      if (!info?.targetInfo || typeof info.targetInfo.targetId !== 'string' || info.targetInfo.type !== 'page') fail('target_identity_unavailable');
      if (record.targetInfo && record.targetInfo.targetId !== info.targetInfo.targetId) fail('target_identity_changed');
      record.targetInfo = info.targetInfo;
      const fresh = await this.chrome.tabs.get(id); this.assert(owner);
      if (fresh.id !== id || fresh.windowId !== chosen.tab.windowId || fresh.incognito || !supportedURL(fresh.url)) fail('target_changed');
      return { tab: safeTab(fresh), targetInfo: { ...info.targetInfo }, selection: chosen.selection, created: record.created === true };
    } finally { owner.acquiring.delete(id); }
  }
  async createdTabReady(owner, id, requestedURL) {
    const deadline = this.monotonic() + this.createdTabTimeoutMs;
    for (;;) {
      this.assert(owner);
      let tab;
      try { tab = await this.chrome.tabs.get(id); }
      catch { this.assert(owner); fail('created_tab_unavailable'); }
      this.assert(owner);
      if (tab.id !== id || tab.incognito || !positive(tab.windowId)) fail('created_tab_unavailable');
      // tabs.create may return a pending URL while Chrome still owns a new-tab
      // document. Only the committed exact tab can become a debugger target.
      const committed = supportedURL(tab.url) && (tab.url !== 'about:blank' || requestedURL === 'about:blank')
        && (!tab.pendingUrl || tab.pendingUrl === tab.url);
      if (committed) {
        const windows = await this.eligibleWindows(); this.assert(owner);
        if (!windows.some(window => window.id === tab.windowId)) fail('created_tab_unavailable');
        return tab;
      }
      const remaining = deadline - this.monotonic();
      if (remaining <= 0) fail('created_tab_not_ready');
      await this.pause(Math.min(50, remaining)); this.assert(owner);
    }
  }
  async relatedTabs(owner, selector) {
    if (!selector || typeof selector !== 'object' || !positive(selector.tabId) || Object.keys(selector).some(key => key !== 'tabId')) fail('invalid_target');
    const record = owner.tabs.get(selector.tabId);
    if (!record?.targetInfo || typeof record.targetInfo.targetId !== 'string') fail('foreign_target');
    const parentTargetId = record.targetInfo.targetId;
    const validate = () => { this.assert(owner); if (owner.tabs.get(record.tabId) !== record || record.targetInfo.targetId !== parentTargetId) fail('target_identity_changed'); };
    validate();
    if (this.navigationTracking) {
      if (this.chrome.permissions?.contains && !await this.chrome.permissions.contains({ permissions: ['webNavigation'] })) { validate(); this.disableNavigationTracking(); fail('related_tabs_unavailable'); }
      validate(); if (this.popupOverflow) fail('related_tabs_limit');
      const inventory = await this.inventory(); validate();
      const eligible = new Set(inventory.tabs.map(tab => tab.id));
      if (!eligible.has(record.tabId)) fail('target_unavailable');
      const tabs = [...this.popupRelations].filter(([id, relation]) => eligible.has(id) && relation.sourceTabId === record.tabId).map(([tabId, relation]) => ({ tabId, ...relation }));
      if (tabs.length > 256) fail('related_tabs_limit');
      return { profileId: this.profileId, browserEpoch: this.browserEpoch, parent: { tabId: record.tabId, targetId: parentTargetId }, provenance: 'chrome-navigation-target', scope: 'observed-tracking-lifetime', tabs };
    }
    let targetResult, debuggerTargets;
    try { targetResult = await this.chrome.debugger.sendCommand({ tabId: record.tabId }, 'Target.getTargets'); }
    catch { validate(); fail('related_tabs_unavailable'); }
    validate();
    try { debuggerTargets = await this.chrome.debugger.getTargets(); }
    catch { validate(); fail('related_tabs_unavailable'); }
    validate();
    const inventory = await this.inventory(); validate();
    if (!Array.isArray(targetResult?.targetInfos) || targetResult.targetInfos.length > 10000 || !Array.isArray(debuggerTargets) || debuggerTargets.length > 10000) fail('related_tabs_mapping_unverified');
    const eligible = new Set(inventory.tabs.map(tab => tab.id)), targetToTab = new Map(), tabToTarget = new Map();
    const token = value => typeof value === 'string' && value.length > 0 && value.length <= 256;
    for (const target of debuggerTargets) {
      if (target?.type !== 'page' || !positive(target.tabId) || !eligible.has(target.tabId)) continue;
      if (!token(target.id) || targetToTab.has(target.id) || tabToTarget.has(target.tabId)) fail('related_tabs_mapping_unverified');
      targetToTab.set(target.id, target.tabId); tabToTarget.set(target.tabId, target.id);
    }
    if (targetToTab.get(parentTargetId) !== record.tabId) fail('related_tabs_mapping_unverified');
    const openers = new Set([parentTargetId, ...record.childTargets.values()]), tabs = [], seen = new Set();
    for (const target of targetResult.targetInfos) {
      if (target?.type !== 'page' || !openers.has(target.openerId)) continue;
      if (!token(target.targetId) || !token(target.openerId) || seen.has(target.targetId)) fail('related_tabs_mapping_unverified');
      seen.add(target.targetId); const tabId = targetToTab.get(target.targetId);
      if (!tabId || tabId === record.tabId) continue;
      if (tabs.length >= 256) fail('related_tabs_limit');
      tabs.push({ tabId, targetId: target.targetId, openerTargetId: target.openerId });
    }
    validate();
    return { profileId: this.profileId, browserEpoch: this.browserEpoch, parent: { tabId: record.tabId, targetId: parentTargetId }, tabs };
  }
  tracked(owner, operation) {
    const pending = Promise.resolve().then(() => { this.assert(owner); return operation(); }); owner.pending.add(pending);
    return pending.finally(() => { owner.pending.delete(pending); this.wakeCleanup(owner); });
  }
  recordInput(record, target, method, params = {}) {
    if (method === 'Input.dispatchKeyEvent') {
      const key = params.code || params.key;
      if (typeof key === 'string') {
        if (params.type === 'keyDown' || params.type === 'rawKeyDown') {
          const allowed = ['key', 'code', 'windowsVirtualKeyCode', 'nativeVirtualKeyCode', 'modifiers', 'location'];
          record.heldKeys.set(key, { target: { ...target }, params: Object.fromEntries(allowed.filter(name => params[name] !== undefined).map(name => [name, params[name]])) });
        }
      }
    }
    if (method === 'Input.dispatchMouseEvent' && typeof params.button === 'string') {
      if (params.type === 'mousePressed') record.heldMouse.set(params.button, { target: { ...target }, params: { x: params.x, y: params.y, button: params.button, modifiers: params.modifiers ?? 0, clickCount: params.clickCount ?? 1 } });

    }
  }
  async sendCommand(owner, args) {
    const [target, method, params] = args;
    if (!target || !positive(target.tabId) || Object.keys(target).some(key => !['tabId', 'sessionId'].includes(key)) || typeof method !== 'string' || !/^[A-Za-z]+\.[A-Za-z0-9]+$/.test(method) || blockedCDP.has(method)) fail('invalid_debugger_command');
    const record = owner.tabs.get(target.tabId);
    if (!record || (target.sessionId !== undefined && !record.children.has(target.sessionId))) fail('foreign_target');
    this.assert(owner); this.recordInput(record, target, method, params);
    if (method === 'Emulation.setFocusEmulationEnabled' && params?.enabled === true) record.focusEmulated = true;
    const result = await this.chrome.debugger.sendCommand({ tabId: record.tabId, ...(target.sessionId ? { sessionId: target.sessionId } : {}) }, method, params);
    if (method === 'Input.dispatchKeyEvent' && params?.type === 'keyUp') record.heldKeys.delete(params.code || params.key);
    if (method === 'Input.dispatchMouseEvent' && params?.type === 'mouseReleased') record.heldMouse.delete(params.button);
    if (method === 'Emulation.setFocusEmulationEnabled' && params?.enabled === false) record.focusEmulated = false;
    this.assert(owner); return result ?? {};
  }
  wakeCleanup(owner) { for (const wake of owner.cleanupWaiters) wake(); }
  async dismissDialogs(owner) {
    for (const record of [...owner.tabs.values()]) for (const dialog of [...record.dialogs.values()]) {
      if (this.owner !== owner || owner.tabs.get(record.tabId) !== record || record.dialogs.get(dialog.key) !== dialog) continue;
      // CDP input can remain pending while JavaScript is paused by a dialog.
      // This independent cleanup lane must run before waiting for that input.
      dialog.cleanup ??= (async () => {
        try { await this.chrome.debugger.sendCommand(dialog.target, 'Page.handleJavaScriptDialog', { accept: false }); }
        catch { if (owner.tabs.get(record.tabId) === record && record.dialogs.get(dialog.key) === dialog) fail('cleanup_unconfirmed'); }
        if (record.dialogs.get(dialog.key) === dialog) record.dialogs.delete(dialog.key);
      })();
      const cleanup = dialog.cleanup;
      try { await cleanup; } finally { if (dialog.cleanup === cleanup) dialog.cleanup = null; }
    }
  }
  async cleanupAwait(owner, operation) {
    let settled = false, failed = false, failure;
    const completion = Promise.resolve(operation).then(() => { settled = true; this.wakeCleanup(owner); }, error => { settled = true; failed = true; failure = error; this.wakeCleanup(owner); });
    for (;;) {
      // Register before scanning dialogs: an opening event between the scan and
      // the pending-command wait must not be lost.
      let wake; const changed = new Promise(resolve => { wake = resolve; }); owner.cleanupWaiters.add(wake);
      try { await this.dismissDialogs(owner); if (settled) break; await changed; }
      finally { owner.cleanupWaiters.delete(wake); }
    }
    await completion; if (failed) throw failure;
  }
  releaseInput(record, owner) {
    if (record.inputCleanup) return record.inputCleanup;
    const cleanup = (async () => {
      const retained = () => this.owner === owner && owner.tabs.get(record.tabId) === record;
      if (!retained()) return;
      if (record.focusEmulated) { await this.chrome.debugger.sendCommand({ tabId: record.tabId }, 'Emulation.setFocusEmulationEnabled', { enabled: false }); if (!retained()) return; record.focusEmulated = false; }
      for (const [key, held] of record.heldKeys) { await this.chrome.debugger.sendCommand(held.target, 'Input.dispatchKeyEvent', { ...held.params, type: 'keyUp', modifiers: 0 }); if (!retained()) return; if (record.heldKeys.get(key) === held) record.heldKeys.delete(key); }
      for (const [button, held] of record.heldMouse) { await this.chrome.debugger.sendCommand(held.target, 'Input.dispatchMouseEvent', { ...held.params, type: 'mouseReleased', buttons: 0, modifiers: 0 }); if (!retained()) return; if (record.heldMouse.get(button) === held) record.heldMouse.delete(button); }
    })();
    record.inputCleanup = cleanup;
    void cleanup.finally(() => { if (record.inputCleanup === cleanup) record.inputCleanup = null; }).catch(() => {});
    return cleanup;
  }
  retire(connection, epoch) {
    if (!uuid(epoch)) return Promise.reject(new ExecutorError('invalid_epoch'));
    const owner = this.owner;
    if (!owner) return connection.ended.has(epoch) ? Promise.resolve({ cleanup: 'confirmed' }) : Promise.reject(new ExecutorError('not_controller'));
    if (owner.connection !== connection || owner.epoch !== epoch) return Promise.reject(new ExecutorError('not_controller'));
    if (owner.cleanup) return owner.cleanup;
    owner.phase = 'retiring';
    const cleanup = (async () => {
      while (owner.pending.size) await this.cleanupAwait(owner, Promise.allSettled([...owner.pending]));
      await this.dismissDialogs(owner);
      owner.phase = 'detaching';
      for (const [id, record] of [...owner.tabs]) {
        await this.cleanupAwait(owner, this.releaseInput(record, owner));
        await this.dismissDialogs(owner);
        try { await this.cleanupAwait(owner, this.chrome.debugger.detach({ tabId: id })); }
        catch {
          // A synchronous onDetach/onRemoved is independent evidence it is gone.
          if (owner.tabs.has(id)) fail('cleanup_unconfirmed');
        }
        owner.tabs.delete(id);
      }
      connection.ended.add(epoch); if (this.owner === owner) this.owner = null;
      return { cleanup: 'confirmed' };
    })();
    owner.cleanup = cleanup;
    void cleanup.finally(() => { if (owner.cleanup === cleanup) owner.cleanup = null; }).catch(() => {});
    return cleanup;
  }
  async dispatch(id, message) {
    const connection = this.connection(id);
    if (!message || !Number.isSafeInteger(message.id) || message.id < 0 || typeof message.method !== 'string' || !Array.isArray(message.params ?? [])) fail('invalid_request');
    if (message.id <= connection.lastRequest) fail('duplicate_request');
    connection.lastRequest = message.id;
    const args = message.params ?? [];
    if (message.method === 'companion.inventory') return this.inventory();
    if (message.method === 'companion.activate') return this.activate(connection, args[0]);
    if (message.method === 'companion.retire') return this.retire(connection, args[0]);
    // Permit only exact focus restoration while this same owner drains. The
    // retire path independently restores it too, before detaching the target.
    if (message.method === 'chrome.debugger.sendCommand' && args[1] === 'Emulation.setFocusEmulationEnabled' && args[2]?.enabled === false && Object.keys(args[2]).length === 1) {
      const owner = this.owner, record = owner?.tabs.get(args[0]?.tabId);
      if (!owner || owner.connection !== connection || owner.epoch !== message.epoch || !['active', 'retiring'].includes(owner.phase) || !record || args[0].sessionId !== undefined) fail('not_controller');
      const cleanup = this.chrome.debugger.sendCommand({ tabId: record.tabId }, args[1], { enabled: false }).then(value => { record.focusEmulated = false; return value ?? {}; });
      owner.pending.add(cleanup); return cleanup.finally(() => owner.pending.delete(cleanup));
    }
    const owner = this.owned(connection, message.epoch);
    if (message.method === 'companion.acquire') return this.tracked(owner, () => this.acquire(owner, args[0]));
    if (message.method === 'companion.relatedTabs') { if (args.length !== 1) fail('invalid_target'); return this.tracked(owner, () => this.relatedTabs(owner, args[0])); }
    if (message.method === 'chrome.debugger.sendCommand') return this.tracked(owner, () => this.sendCommand(owner, args));
    if (message.method === 'chrome.debugger.detach') return this.tracked(owner, async () => {
      const target = args[0], record = target && owner.tabs.get(target.tabId); if (!record || target.sessionId !== undefined) fail('foreign_target');
      await this.releaseInput(record, owner); this.assert(owner); await this.chrome.debugger.detach({ tabId: record.tabId }); owner.tabs.delete(record.tabId); this.assert(owner); return {};
    });
    if (message.method === 'companion.create') return this.tracked(owner, async () => {
      if (!args[0] || !supportedURL(args[0].url)) fail('invalid_url');
      let id;
      try {
        const tab = await this.chrome.tabs.create({ url: args[0].url, active: false });
        if (!positive(tab?.id)) fail('created_tab_identity_unavailable');
        id = tab.id; owner.createdTabs.add(id); this.assert(owner);
        await this.createdTabReady(owner, id, args[0].url); this.assert(owner);
        return await this.acquire(owner, { tabId: id });
      } catch (error) {
        // Preserve the exact receipt for bounded recovery; no second tab is
        // created and retirement never closes an uncertain/user-visible page.
        if (positive(id) && error instanceof ExecutorError) error.createdTabId = id;
        throw error;
      }
    });
    if (message.method === 'companion.close') return this.tracked(owner, async () => {
      const record = owner.tabs.get(args[0]?.tabId); if (!record) fail('foreign_target'); if (!record.created) fail('borrowed_tab_close_requires_intent');
      await this.chrome.tabs.remove(record.tabId); this.assert(owner); return { closed: true };
    });
    fail('unsupported_command');
  }
  onDebuggerEvent(source, method, params) {
    const owner = this.owner, record = source && owner?.tabs.get(source.tabId);
    if (!record || (source.sessionId && !record.children.has(source.sessionId))) return;
    if (method === 'Target.attachedToTarget' && typeof params?.sessionId === 'string') {
      record.children.add(params.sessionId);
      if (params.targetInfo?.type === 'iframe' && typeof params.targetInfo.targetId === 'string' && params.targetInfo.targetId.length > 0 && params.targetInfo.targetId.length <= 256) record.childTargets.set(params.sessionId, params.targetInfo.targetId);
    }
    if (method === 'Target.detachedFromTarget' && typeof params?.sessionId === 'string') { record.children.delete(params.sessionId); record.childTargets.delete(params.sessionId); record.dialogs.delete(params.sessionId); }
    const dialogKey = source.sessionId ?? '';
    if (method === 'Page.javascriptDialogOpening') record.dialogs.set(dialogKey, { key: dialogKey, target: { tabId: record.tabId, ...(source.sessionId ? { sessionId: source.sessionId } : {}) }, cleanup: null });
    if (method === 'Page.javascriptDialogClosed') record.dialogs.delete(dialogKey);
    this.wakeCleanup(owner);
    if (!owner.connection.closed) this.emit(owner.connection, { method: 'chrome.debugger.onEvent', params: [source, method, params] });
  }
  removeTab(id, reason) {
    this.popupRelations.delete(id); for (const [child, relation] of this.popupRelations) if (relation.sourceTabId === id) this.popupRelations.delete(child);
    const owner = this.owner;
    if (!owner?.tabs.has(id)) return;
    owner.tabs.delete(id); this.wakeCleanup(owner);
    if (!owner.connection.closed) this.emit(owner.connection, { method: 'chrome.debugger.onDetach', params: [{ tabId: id }, typeof reason === 'string' ? reason : 'target_closed'] });
  }
  emit(connection, value) { try { connection.send(value); } catch { /* Transport loss is handled by disconnect; never log page payloads. */ } }
  async disconnect(id) {
    const connection = this.connections.get(id); if (!connection) return;
    connection.closed = true;
    if (this.owner?.connection === connection) await this.retire(connection, this.owner.epoch);
    this.connections.delete(id);
  }
  async disconnectAll() {
    if (this.owner) { this.owner.connection.closed = true; await this.retire(this.owner.connection, this.owner.epoch); }
    for (const connection of this.connections.values()) connection.closed = true;
    this.connections.clear();
  }
}
