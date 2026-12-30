(() => {
  "use strict";
  const tag = {legacyRelayCookieSession:true};
  const send = value => browser.runtime.sendNativeMessage("legacyrelay_cookie_session", {...tag,...value});
  // Gecko content scripts have their own JS world. Read the actual page's
  // navigator first, and the extension-world navigator only if necessary.
  function observedPageUA() {
    try {
      const pageUA = window.wrappedJSObject.navigator.userAgent;
      if (typeof pageUA === "string" && pageUA.trim().length) return pageUA;
    } catch (_) {}
    try {
      const ua = navigator.userAgent;
      if (typeof ua === "string" && ua.trim().length) return ua;
    } catch (_) {}
    return "";
  }
  const isSnapOrigin = () => location.origin === "https://web.snapchat.com" ||
                                  location.origin === "https://www.snapchat.com";
  function validEELKey(key, type) {
    const prefix = "uds." + type + ".";
    if (typeof key !== "string" || !key.startsWith(prefix)) return false;
    const suffix = key.slice(prefix.length);
    return suffix === "shared" || /^[0-9]{1,15}$/.test(suffix);
  }
  function eelSnapshot() {
    if (!isSnapOrigin()) throw Error("Open Snapchat Web before exporting the session");
    const out = {};
    for (const [type, storage] of [["e2eeIdentityKey", localStorage],
                                    ["e2eeTempKey", sessionStorage],
                                    ["e2eeIwekKey", sessionStorage]]) {
      for (let i = 0; i < storage.length; i++) {
        const key = storage.key(i);
        if (!validEELKey(key, type)) continue;
        const value = storage.getItem(key);
        if (typeof value === "string") out[key] = value;
      }
    }
    return out;
  }
  function eelInstall(records) {
    if (!isSnapOrigin()) throw Error("Snapchat session data is unavailable on this page");
    if (!records || typeof records !== "object" || Array.isArray(records)) throw Error("Invalid Snapchat session data");
    for (const [key, value] of Object.entries(records)) {
      const parts = key.split(".");
      if (parts.length !== 3 || !["e2eeIdentityKey","e2eeTempKey","e2eeIwekKey"].includes(parts[1]) ||
          !validEELKey(key, parts[1]) || typeof value !== "string") throw Error("Invalid Snapchat session data");
      const storage = parts[1] === "e2eeIdentityKey" ? localStorage : sessionStorage;
      if (storage.getItem(key) === null) storage.setItem(key, value);
    }
  }
  async function run() {
    try {
      const command = await send({op:"pullAction"});
      if (!command || !["import", "export"].includes(command.action)) return;
      const siteHost = String(command.host || "").toLowerCase();
      const currentHost = String(location.hostname || "").toLowerCase();
      const snapBookmark = siteHost === "web.snapchat.com" || siteHost === "www.snapchat.com";
      const snapPage = isSnapOrigin();
      if (snapBookmark ? !snapPage :
          (currentHost !== siteHost && !siteHost.endsWith("." + currentHost) &&
           !currentHost.endsWith("." + siteHost))) return;
      const result = await browser.runtime.sendMessage({
        legacyRelayCookieBridgeRequest:true,action:command.action,
        host:siteHost,cookies:command.action === "import" ? command.cookies : undefined
      });
      if (!result || result.ok !== true) {
        await send({op:"bridgeError",error:String((result && result.error) || "Cookie transfer failed")});
        return;
      }
      if (command.action === "export") {
        const eelStorage = isSnapOrigin() ? eelSnapshot() : {};
        await send({op:"exportResult",cookies:result.cookies || [],eelStorage,
          userAgent:typeof result.userAgent === "string" && result.userAgent.trim().length
            ? result.userAgent : observedPageUA(),
          pageLanguage:String(navigator.language || "")});
      } else {
        if (snapBookmark && !isSnapOrigin())
          throw Error("Open Snapchat Web before importing the session");
        if (isSnapOrigin()) eelInstall(command.eelStorage || {});
        await send({op:"importResult",ok:true,count:result.count || 0});
        location.reload();
      }
    } catch (_) {
      try { await send({op:"bridgeError",error:"Gecko session transfer failed"}); } catch (_) {}
    }
  }
  run();
})();
