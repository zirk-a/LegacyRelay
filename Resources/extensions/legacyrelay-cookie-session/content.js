(() => {
  "use strict";
  const tag = {legacyRelayCookieSession:true};
  const send = value => browser.runtime.sendNativeMessage("legacyrelay_cookie_session", {...tag,...value});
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
          userAgent:String(navigator.userAgent || ""),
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
