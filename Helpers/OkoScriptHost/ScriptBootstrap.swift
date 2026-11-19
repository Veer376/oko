/// The only globals offered to cells. The native callbacks and RPC resolver
/// stay in this closure; no Objective-C object is exported to model code.
enum ScriptBootstrap {
    static let source = #"""
    (function(invoke, emit, finish) {
        'use strict';
        const stringify = JSON.stringify.bind(JSON), parse = JSON.parse.bind(JSON);
        const AsyncFunction = (async function(){}).constructor;
        const apply = Reflect.apply, then = Promise.prototype.then;
        const define = Object.defineProperty, freeze = Object.freeze;
        const pending = new Map();
        let running = false;
        function json(value) { return stringify(value === undefined ? null : value); }
        function call(method, args, handle = '') {
            if (!running) throw new Error('No active cell');
            if (pending.size >= 32) throw new Error('Too many pending calls');
            const payload = json(args);
            return new Promise((resolve, reject) => {
                const id = invoke(method, payload, handle);
                if (id < 1) { reject(new Error('Call refused by script host')); return; }
                pending.set(id, resolve);
            });
        }
        function output(kind, value) {
            if (!running) throw new Error('No active cell');
            emit(kind, json(value));
        }
        function bound(id) {
            const h = {};
            for (const method of ['screenshot', 'getAXState', 'query', 'zoom', 'click', 'doubleClick', 'rightClick', 'typeText', 'pressKey', 'scroll', 'drag', 'setValue', 'selectText', 'verify', 'waitFor'])
                h[method] = (...args) => call(method, args, id);
            h.getScreenshot = h.screenshot;
            h.hotkey = h.pressKey;
            return freeze(h);
        }
        const cua = freeze({
            listApps: (...args) => call('listApps', args),
            listWindows: (...args) => call('listWindows', args),
            getApp: async (...args) => {
                const result = await call('getApp', args);
                return typeof result.handle === 'string' ? bound(result.handle) : result;
            },
            screenshot: (...args) => call('screenshot', args),
            getScreenshot: (...args) => call('screenshot', args),
            click: (...args) => call('click', args),
            doubleClick: (...args) => call('doubleClick', args),
            typeText: (...args) => call('typeText', args),
            pressKey: (...args) => call('pressKey', args),
            hotkey: (...args) => call('pressKey', args),
            sleep: (...args) => call('sleep', args)
        });
        define(globalThis, 'state', {value: {}, enumerable: true});
        define(globalThis, 'cua', {value: cua, enumerable: true});
        define(globalThis, 'print', {value: value => output('text', value), enumerable: true});
        define(globalThis, 'show', {value: value => output('image', value), enumerable: true});
        function complete(value, failed, error) {
            if (!running) return;
            running = false;
            if (pending.size) { finish('null', 'unawaitedCall', 'Await every cua call before the cell ends.'); return; }
            try { finish(json(value), failed ? 'scriptError' : '', failed ? String(error).slice(0, 2048) : ''); }
            catch (_) { finish('null', 'scriptError', 'Cell result is not JSON serializable.'); }
        }
        return freeze({
            run: code => {
                running = true;
                try { apply(then, new AsyncFunction('"use strict";\n' + code)(), [v => complete(v, false, null), e => complete(null, true, e)]); }
                catch (e) { complete(null, true, e); }
            },
            reply: (id, value) => {
                if (!running) return;
                const resolve = pending.get(id);
                if (!resolve) throw new Error('Unknown call');
                pending.delete(id);
                resolve(parse(value));
            }
        });
    })
    """#
}
