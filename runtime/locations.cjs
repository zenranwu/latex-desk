'use strict';
const fs = require('node:fs');

// Per stdio connection. The stable identifier is independent of the short-lived
// window ID. Notifications never contain file paths or grant access themselves.
module.exports = function locations(list, socketDir, notify) {
  const subscribers = new Map();
  const mimeType = 'application/json';
  const uri = doc => 'latex-desk://location/' + doc.projectId;
  async function current() {
    const {documents, unavailable} = await list();
    const byURI = new Map();
    for (const d of documents) {
      if (!/^[0-9a-f]{16}$/.test(d.projectId)) continue;
      const key = uri(d);
      byURI.set(key, byURI.has(key) ? null : d);
    }
    return {byURI, unavailable};
  }
  let timer, scanning = false, observed;
  // Poll only for subscribed clients. Refresh on socket changes, including a
  // close and reopen between polls. Re-read the grant before returning data.
  async function watch() {
    if (scanning || !subscribers.size) return;
    scanning = true;
    try {
      const stamp = fs.readdirSync(socketDir()).filter(n => n.endsWith('.sock')).sort().join(',');
      if (stamp === observed) return;
      const {byURI, unavailable} = await current();
      if (unavailable) return;
      observed = stamp;
      for (const [key, previous] of subscribers) {
        const next = byURI.get(key)?.documentId ?? null;
        if (previous !== next) {
          subscribers.set(key, next);
          notify({jsonrpc:'2.0',method:'notifications/resources/updated',params:{uri:key}});
        }
      }
    } catch { observed = undefined; }
    finally { scanning = false; }
  }
  return async (method, params) => {
    const key = params?.uri;
    if (method === 'resources/unsubscribe') {
      subscribers.delete(key);
      if (!subscribers.size) { clearInterval(timer); timer = undefined; observed = undefined; }
      return {};
    }
    const {byURI} = await current();
    if (method === 'resources/list') {
      const resources = [];
      for (const [uri, doc] of byURI) {
        if (doc) resources.push({uri, name:doc.title + ' · ' + doc.master, mimeType,
          description:'Current and previous main file paths for this live, shared manuscript.'});
      }
      return {resources};
    }
    const doc = byURI.get(key);
    if (!doc) throw Error('Unavailable');
    if (method === 'resources/subscribe') {
      subscribers.set(key, doc.documentId);
      observed = undefined;
      timer ??= setInterval(watch, 1000).unref();
      return {};
    }
    const {projectId, documentId, root, previousRoots = []} = doc;
    return {contents:[{uri:key, mimeType, text:JSON.stringify({projectId, documentId, root, previousRoots})}]};
  };
};
