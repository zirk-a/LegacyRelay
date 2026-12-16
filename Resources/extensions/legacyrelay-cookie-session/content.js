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
  async function run() {
    try {
      const command = await send({op:"pullAction"});
      if (!command || !["import", "export"].includes(command.action)) return;
      const siteHost = String(command.host || "").toLowerCase();
      const currentHost = String(location.hostname || "").toLowerCase();
      if (currentHost !== siteHost && !siteHost.endsWith("." + currentHost) &&
          !currentHost.endsWith("." + siteHost)) return;
      const result = await browser.runtime.sendMessage({
        legacyRelayCookieBridgeRequest:true,action:command.action,
        host:siteHost,cookies:command.action === "import" ? command.cookies : undefined
      });
      if (!result || result.ok !== true) {
        await send({op:"bridgeError",error:String((result && result.error) || "Cookie transfer failed")});
        return;
      }
      if (command.action === "export") {
        await send({op:"exportResult",cookies:result.cookies || [],
          userAgent:typeof result.userAgent === "string" && result.userAgent.trim().length
            ? result.userAgent : observedPageUA(),
          pageLanguage:String(navigator.language || "")});
      } else {
        await send({op:"importResult",ok:true,count:result.count || 0});
        location.reload();
      }
    } catch (_) {
      try { await send({op:"bridgeError",error:"Gecko session transfer failed"}); } catch (_) {}
    }
  }
  run();
})();
