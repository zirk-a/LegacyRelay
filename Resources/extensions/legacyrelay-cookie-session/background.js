(() => {
  "use strict";
  const domainOf = value => String(value || "").replace(/^\./, "").toLowerCase();
  function validHost(host) {
    return /^(?=.{4,253}$)[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(host) &&
      !host.split(".").some(part => part.startsWith("-") || part.endsWith("-"));
  }
  function inScope(cookie, siteHost) {
    const domain = domainOf(cookie.domain);
    return validHost(siteHost) && validHost(domain) &&
      (siteHost === domain || siteHost.endsWith("." + domain));
  }
  function cookieURL(cookie) {
    const domain = domainOf(cookie.domain);
    const path = String(cookie.path || "/");
    if (!path.startsWith("/") || path.startsWith("//")) throw Error("Invalid cookie path");
    return (cookie.secure === true ? "https" : "http") + "://" + domain + path;
  }
  function serialize(cookie) {
    return {name: String(cookie.name || ""), value: String(cookie.value || ""),
      domain: String(cookie.domain || ""), path: String(cookie.path || "/"),
      secure: cookie.secure === true, httpOnly: cookie.httpOnly === true,
      sessionOnly: cookie.session === true,
      expires: Number.isFinite(cookie.expirationDate) ? cookie.expirationDate : null};
  }
  async function current(siteHost) {
    return (await browser.cookies.getAll({})).filter(cookie => inScope(cookie, siteHost));
  }
  async function clear(cookies) {
    for (const c of cookies) {
      await browser.cookies.remove({url: cookieURL(c), name: c.name});
    }
  }
  async function set(cookie, host) {
    if (!inScope(cookie, host)) throw Error("Cookie domain does not match bookmark");
    const details = {url: cookieURL(cookie), name: String(cookie.name || ""),
      value: String(cookie.value || ""), path: String(cookie.path || "/"),
      secure: cookie.secure === true, httpOnly: cookie.httpOnly === true};
    if (String(cookie.domain).startsWith(".")) details.domain = cookie.domain;
    const exp = Number(cookie.expires);
    if (cookie.sessionOnly !== true && Number.isFinite(exp) && exp > Date.now() / 1000)
      details.expirationDate = exp;
    const result = await browser.cookies.set(details);
    if (!result) throw Error("Gecko rejected a cookie");
  }
  browser.runtime.onMessage.addListener(message => {
    if (!message || message.legacyRelayCookieBridgeRequest !== true) return undefined;
    return (async () => {
      const host = String(message.host || "").toLowerCase();
      if (!validHost(host)) return {ok:false, error:"Invalid bookmark hostname"};
      if (message.action === "export") {
        return {ok:true, cookies:(await current(host)).map(serialize)};
      }
      if (message.action !== "import") return {ok:false,error:"Unsupported action"};
      const input = message.cookies;
      if (!Array.isArray(input) || !input.length || input.length > 5000 ||
          !input.every(cookie => inScope(cookie, host))) {
        return {ok:false,error:"Invalid session cookies for this bookmark"};
      }
      const previous = (await current(host)).map(serialize);
      try {
        await clear(await current(host));
        for (const cookie of input) await set(cookie, host);
      } catch (error) {
        try {
          await clear(await current(host));
          for (const cookie of previous) await set(cookie, host);
        } catch (_) { return {ok:false,error:"Cookie import failed; previous cookies may need recovery"}; }
        return {ok:false,error:"Cookie import failed; previous cookies restored"};
      }
      return {ok:true,count:input.length};
    })().catch(() => ({ok:false,error:"Gecko cookie API unavailable"}));
  });
})();
