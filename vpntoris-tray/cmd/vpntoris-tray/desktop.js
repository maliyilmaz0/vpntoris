"use strict";
(() => {
  const key = document.currentScript.nonce;
  const $ = (id) => document.getElementById(id);
  const pending = new Map();
  let seq = 0;
  window["reply_" + key] = (id, data, error) => {
    const p = pending.get(id);
    if (!p) return;
    pending.delete(id);
    error ? p.reject(new Error(error)) : p.resolve(data);
  };
  function call(action, name = "", value = "", extra = {}) {
    const id = ++seq;
    return new Promise((resolve, reject) => {
      pending.set(id, { resolve, reject });
      sendRequest(key, id, { action, name, value, ...extra }).catch((e) => {
        pending.delete(id);
        reject(e);
      });
    });
  }
  const tr = {
    subtitle: "Özel rotalar, izole tüneller",
    search: "Profil ara (ad, sunucu, IP, DNS, rota…)",
    settings: "Görünüm",
    quit: "Çıkış",
    more: "Diğer işlemler",
    add: "Profil ekle",
    connect: "Bağlan",
    disconnect: "Bağlantıyı kes",
    cancel: "İptal",
    save: "Kaydet",
    remove: "Sil",
    edit: "Düzenle",
    logs: "Günlükler",
    ready: "Yerel motor hazır",
    offline: "Denetleyiciye bağlanılıyor…",
    unavailable: "VPN hizmeti kapalı",
    failover: "Yedek ağ geçidi",
    endpoints: "uç nokta",
    unsupported: "Windows’ta desteklenmiyor",
    active: "Rotalar etkin",
    failed: "Bağlantı kurulamadı",
    busy: "Bağlanıyor…",
    otp: "2FA / OTP kodu",
    submit: "Gönder",
    waiting: "OTP bekleniyor",
    new: "Yeni VPN profili",
    name: "Profil adı",
    type: "VPN türü",
    host: "Sunucu",
    port: "Port",
    user: "Kullanıcı adı",
    password: "Parola",
    keep: "Kayıtlı parolayı korumak için boş bırak",
    remember: "Windows Kimlik Bilgisi Yöneticisi’ne kaydet",
    routes: "Aktif rotalar",
    flows: "Aktif bağlantılar",
    test: "Rota testi",
    history: "Bağlantı geçmişi",
    analytics: "Trafik istatistikleri",
    reset: "Tüm bağlantıları sıfırla",
    import: "OpenVPN profili içe aktar",
    help: "Yardım ve CLI",
    testbtn: "Test et",
    nomatch: "Eşleşen profil yok",
    empty: "Henüz VPN profili yok",
    nodata: "Gösterilecek kayıt yok",
    traffic: "Trafik grafiğini göster",
    system: "Sistem",
    dark: "Koyu",
    light: "Açık",
    theme: "Tema",
    language: "Dil",
    network: "VPN rotaları",
    server: "Ağ geçidi protokolü",
    backup: "Yedek ağ geçitleri",
    advanced: "Gelişmiş ayarlar",
    dns: "DNS sunucuları",
    domains: "Özel DNS alan adları",
    description: "Açıklama",
    two: "Bağlanırken OTP iste",
    auto: "Bağlantı koparsa yeniden bağlan",
    removeQ: "Bu profil ve kayıtlı parolası silinsin mi?",
    resetQ: "Tüm VPN bağlantıları kapatılsın mı? Profiller korunacak.",
    conflict: "Birden fazla eşleşme var",
    notfound: "Eşleşen rota yok",
    forgot: "Kayıtlı parolayı değiştir",
    note: "Düzenle ile parolanı güncelleyebilirsin. Pencereyi kapatmak VPN bağlantısını kesmez. Yeniden açmak için sistem tepsisindeki VPNToris simgesine tıkla.",
    importError: "Geçerli bir .ovpn veya .conf dosyası seç.",
    required: "Geçerli bir IPv4 adresi gir.",
    badDNS: "DNS alan adlarını ve sunucularını birlikte gir.",
    invalid: "Geçersiz değer",
    connected: "Bağlı",
    disconnected: "Bağlı değil",
    existing: "Bu profil adı zaten kullanılıyor.",
    del: "Profili sil",
    app: "Uygulama",
    all: "Tümü",
    sent: "Gönderilen",
    received: "Alınan",
    retry: "Yeniden dene",
  };
  const en = {
    subtitle: "Private routes, isolated tunnels",
    search: "Search profiles (name, host, IP, DNS, routes…)",
    settings: "Display",
    quit: "Quit",
    more: "More actions",
    add: "Add profile",
    connect: "Connect",
    disconnect: "Disconnect",
    cancel: "Cancel",
    save: "Save",
    remove: "Delete",
    edit: "Edit",
    logs: "Logs",
    ready: "Native engine ready",
    offline: "Connecting to controller…",
    unavailable: "VPN service offline",
    failover: "Gateway failover",
    endpoints: "endpoints",
    unsupported: "Unsupported on Windows",
    active: "Routes active",
    failed: "Connection failed",
    busy: "Connecting…",
    otp: "2FA / OTP code",
    submit: "Submit",
    waiting: "Waiting for OTP",
    new: "New VPN profile",
    name: "Profile name",
    type: "VPN type",
    host: "Host",
    port: "Port",
    user: "Username",
    password: "Password",
    keep: "Leave blank to keep saved password",
    remember: "Save in Windows Credential Manager",
    routes: "Active routes",
    flows: "Active connections",
    test: "Route tester",
    history: "Connection history",
    analytics: "Traffic analytics",
    reset: "Reset all connections",
    import: "Import OpenVPN profile",
    help: "Help and CLI",
    testbtn: "Test",
    nomatch: "No matching profiles",
    empty: "No VPN profiles yet",
    nodata: "No entries to display",
    traffic: "Show traffic graph",
    system: "System",
    dark: "Dark",
    light: "Light",
    theme: "Theme",
    language: "Language",
    network: "VPN routes",
    server: "Gateway protocol",
    backup: "Backup gateways",
    advanced: "Advanced settings",
    dns: "DNS servers",
    domains: "Split DNS domains",
    description: "Description",
    two: "Ask for OTP when connecting",
    auto: "Reconnect automatically",
    removeQ: "Delete this profile and its saved password?",
    resetQ: "Disconnect all VPNs? Profiles will be kept.",
    conflict: "Multiple matching routes",
    notfound: "No matching routes",
    note: "Use Edit to change your password. Close the window to keep tunnels running. Click the VPNToris tray icon to reopen it.",
    importError: "Choose a valid .ovpn or .conf file.",
    required: "Enter a valid IPv4 address.",
    badDNS: "Enter both DNS domains and servers.",
    invalid: "Invalid value",
    connected: "Connected",
    disconnected: "Disconnected",
    existing: "Profile name already in use.",
    del: "Delete profile",
    app: "Application",
    sent: "Sent",
    received: "Received",
    retry: "Retry",
  };
  const paths = {
    search: "M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0Zm-2 5 6 6",
    more: "M22 12A10 10 0 1 1 2 12a10 10 0 1 1 20 0ZM7 12h.4m4.4 0h.4m4.4 0h.4",
    plus: "M12 4v16M4 12h16",
    close: "M6 6l12 12M6 18 18 6",
    shield: "M12 2 3.5 5v6q.2 7 8.5 11 8.3-4 8.5-11V5L12 2ZM12 3v18L7 17 5 13V6Z",
    lock: "M5 10h14v11H5zm3 0V7a4 4 0 1 1 8 0v3m-4 4v3",
    globe: "M22 12A10 10 0 1 1 2 12a10 10 0 1 1 20 0ZM2 12h20M12 2q-9 10 0 20 9-10 0-20",
    routes:
      "M4 15a3 3 0 1 0 .01 0M20 15a3 3 0 1 0 .01 0M12 2a3 3 0 1 0 .01 0M6 15l4-7m4 0 4 7M7 18h10",
    remove: "M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7",
    test: "M20 12a8 8 0 1 1-16 0 8 8 0 0 1 16 0ZM12 1v6m0 10v6M1 12h6m10 0h6m-10 0h.1",
    history: "M4 11a9 9 0 1 1 2 7M4 5v6h6m2-4v6l3 2",
    analytics: "M3 3v18h18M7 16v-5m5 5V5m5 11V8",
    settings: "M3 7h4m4 0h10M7 4h4v6H7zM3 17h10m4 0h4m-8-3h4v6h-4z",
    import: "M12 2v13m-5-5 5 5 5-5M4 15v6h16v-6",
    reset: "M4 10a9 9 0 1 1 2 8M4 4v6h6",
    help: "M22 12A10 10 0 1 1 2 12a10 10 0 1 1 20 0ZM9 9a3 3 0 1 1 5 2.2Q12 12 12 14m0 3h.1",
  };
  function icon(k) {
    const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    s.setAttribute("viewBox", "0 0 24 24");
    const p = document.createElementNS(s.namespaceURI, "path");
    for (const [a, v] of Object.entries({
      d: paths[k] || paths.globe,
      stroke: "currentColor",
      "stroke-width": k === "more" ? 2 : 1.8,
      fill: "none",
      "stroke-linejoin": "round",
      "stroke-linecap": "round",
    }))
      p.setAttribute(a, v);
    s.append(p);
    return s;
  }
  const el = (tag, cls = "", text = "") => {
    const n = document.createElement(tag);
    n.className = cls;
    n.textContent = text;
    return n;
  };
  const box = (cls, ...children) => {
    const n = el("div", cls);
    n.append(...children);
    return n;
  };
  const run = (fn) => async (e) => {
    try {
      await fn(e);
    } catch (err) {
      warn(err);
    }
  };
  function btn(text, fn, cls = "", symbol) {
    const b = el("button", cls, text);
    b.type = "button";
    b.onclick = run(fn);
    if (symbol) b.prepend(icon(symbol));
    return b;
  }
  const sheet = $("sheet"),
    page = $("page"),
    list = $("profiles");
  const items = new Map(),
    busy = new Set(),
    graphs = new Map(),
    dns = new Map();
  let profiles = [],
    ready = false,
    online = false,
    traffic = [],
    lastSnapshot = "",
    timer;
  const prefs = { language: "tr", theme: "system", traffic: true };
  const t = (k) => (prefs.language === "en" ? en : tr)[k] || k;
  function warn(e) {
    const message = String(e.message || e);
    const n = sheet.open ? $("error") : $("notice");
    const messages = {
      "Profile name already in use": t("existing"),
      "Invalid IPv4 address": t("required"),
      "Unsupported authentication on Windows": t("unsupported"),
    };
    n.textContent = messages[message] || message;
    n.hidden = false;
    if (!sheet.open) {
      clearTimeout(timer);
      timer = setTimeout(() => ($("notice").hidden = true), 9000);
    }
  }
  $("notice").onclick = () => ($("notice").hidden = true);
  function modal(title, ...children) {
    $("menu").hidden = true;
    $("error").textContent = "";
    sheet.querySelector("h2").textContent = title;
    page.replaceChildren(...children);
    page.scrollTop = 0;
    if (!sheet.open) sheet.showModal();
  }
  sheet.onclose = () => page.replaceChildren();
  $("close").onclick = () => sheet.close();
  function form(submit) {
    const f = el("form");
    f.autocomplete = "off";
    f.onsubmit = run(async (e) => {
      e.preventDefault();
      const b = f.querySelector("[type=submit]");
      if (b.disabled) return;
      b.disabled = true;
      try {
        await submit();
      } finally {
        b.disabled = false;
      }
    });
    return f;
  }
  function submit(text, cls = "primary") {
    const b = el("button", cls, text);
    b.type = "submit";
    return b;
  }
  function input(type, value = "", placeholder = "") {
    const n = el("input");
    n.type = type;
    n.value = value;
    n.placeholder = placeholder;
    n.autocomplete = type === "password" ? "new-password" : "off";
    return n;
  }
  function label(title, n) {
    const l = el("label", "field", title);
    l.append(n);
    return l;
  }
  function check(text, value) {
    const l = el("label", "check"),
      n = input("checkbox");
    n.checked = !!value;
    l.append(n, text);
    return l;
  }
  function select(options, value) {
    const s = el("select");
    for (const [key, name] of Object.entries(options)) s.add(new Option(name, key));
    s.value = value;
    return s;
  }
  function buttons(text) {
    return box(
      "actions",
      btn(t("cancel"), () => sheet.close()),
      submit(text),
    );
  }
  function confirmAction(title, msg, action) {
    modal(
      title,
      box(
        "stack",
        el("p", "", msg),
        box(
          "actions",
          btn(t("cancel"), () => sheet.close()),
          btn(
            title,
            async () => {
              await action();
              sheet.close();
              refresh();
            },
            "stop",
          ),
        ),
      ),
    );
  }
  const types = {
    openfortivpn: "FortiGate SSL VPN",
    ipsec: "FortiGate IPsec",
    openconnect: "OpenConnect",
    openvpn: "OpenVPN",
  };
  const protocols = {
    anyconnect: "Cisco AnyConnect",
    gp: "Palo Alto GlobalProtect",
    pulse: "Pulse / Ivanti",
    nc: "Juniper Network Connect",
    f5: "F5 BIG-IP",
    fortinet: "Fortinet SSL VPN",
    array: "Array Networks",
  };
  const bytes = (n) => {
    n = Number(n) || 0;
    let i = 0;
    while (n >= 1024 && i < 4) {
      n /= 1024;
      i++;
    }
    return n.toFixed(i ? 1 : 0) + " " + ["B", "KB", "MB", "GB", "TB"][i];
  };
  const duration = (n) =>
    [Math.floor(n / 3600), Math.floor(n / 60) % 60, n % 60]
      .map((i) => String(i).padStart(2, "0"))
      .join(":");
  function stats(p) {
    const data = traffic.find((x) => x.name === p.name);
    if (!data) return box("");
    const graph = graphs.get(p.name) || [0, 0];
    const max = Math.max(1, ...graph);
    const s = icon("analytics");
    s.setAttribute("viewBox", "0 0 300 30");
    s.setAttribute("preserveAspectRatio", "none");
    s.firstChild.setAttribute(
      "d",
      graph
        .map(
          (v, i) => (i ? "L" : "M") + (300 * i) / (graph.length - 1) + " " + (28 - (26 * v) / max),
        )
        .join(" "),
    );
    return box(
      "stats",
      box(
        "row",
        el("span", "good", "↓ " + bytes(data.receiveBps) + "/s"),
        el("span", "link", "↑ " + bytes(data.sendBps) + "/s"),
        el("span", "grow"),
        duration(data.duration),
      ),
      s,
      "↓ " + bytes(data.received) + "    ↑ " + bytes(data.sent),
    );
  }
  function filter() {
    const q = $("search").value.trim().toLocaleLowerCase();
    let count = 0;
    for (const p of profiles) {
      const n = items.get(p.name);
      if (!n) continue;
      n.hidden = ![
        p.name,
        p.description,
        p.host,
        p.activeGateway,
        p.routes,
        p.protocol,
        types[p.type],
        protocols[p.protocol],
        dns.get(p.name),
      ]
        .join(" ")
        .toLocaleLowerCase()
        .includes(q);
      if (!n.hidden) count++;
    }
    $("empty").hidden = !!count;
    $("empty").replaceChildren(
      icon(q ? "search" : "shield"),
      el("h3", "", !online ? t("offline") : q ? t("nomatch") : t("empty")),
    );
  }
  $("search").oninput = filter;
  function render() {
    $("engine").textContent = t(!online ? "offline" : ready ? "ready" : "unavailable");
    $("dot").className = ready && online ? "ready" : "";
    for (const [name, node] of items)
      if (!profiles.some((p) => p.name === name)) {
        node.remove();
        items.delete(name);
        graphs.delete(name);
        dns.delete(name);
      }
    let cursor = list.firstElementChild;
    for (const p of profiles) {
      const name = p.name;
      let card = items.get(name);
      if (!card) {
        card = el("article");
        items.set(name, card);
      }
      if (card !== cursor) list.insertBefore(card, cursor);
      cursor = card.nextElementSibling;
      const connecting = busy.has(name) || p.needsOtp || p.routeStatus === "adding";
      const hash = JSON.stringify([p, connecting, online, ready, prefs]);
      if (card.dataset.state !== hash) {
        const old = card.querySelector(".otp");
        card.dataset.state = hash;
        card.className = p.connected ? "up" : "";
        const desc =
          (p.type === "openconnect" ? protocols[p.protocol] || types[p.type] : types[p.type]) +
          " · " +
          (p.activeGateway || p.host);
        const d = el("div", "desc", desc);
        d.title = desc;
        const info = box("grow", el("h3", "", name), d);
        if (p.gatewayCount > 1)
          info.append(
            el("div", "warm", t("failover") + " · " + p.gatewayCount + " " + t("endpoints")),
          );
        const act = btn(
          t(p.connected ? "disconnect" : connecting ? "cancel" : "connect"),
          () => (p.connected || connecting ? disconnect(name) : ask(p)),
          p.connected || connecting ? "stop" : "connect",
        );
        act.disabled = !online || !ready || p.type === "ipsec";
        card.replaceChildren(
          box(
            "row",
            box(
              "type",
              icon({ ipsec: "lock", openconnect: "globe", openvpn: "routes" }[p.type] || "shield"),
            ),
            info,
            act,
          ),
          box("row route", icon("routes"), p.routes || "—"),
        );
        if (p.type === "ipsec") card.append(el("div", "small", t("unsupported")));
        if (connecting && !p.connected)
          card.append(box("row warm", el("span", "spin"), t(p.needsOtp ? "waiting" : "busy")));
        if (p.routeStatus === "ready" && p.connected)
          card.append(el("div", "good small", "✓ " + t("active")));
        if (p.routeStatus === "failed" && !connecting)
          card.append(el("div", "error small", t("failed")));
        if (p.needsOtp && !p.connected) card.append(old || otpForm(name));
        const edit = btn(t("edit"), async () => editor(await call("config", name), name), "link");
        const remove = btn(
          "",
          () => confirmAction(t("del"), name + " · " + t("removeQ"), () => call("delete", name)),
          "plain danger",
          "remove",
        );
        remove.title = t("del");
        remove.setAttribute("aria-label", t("del"));
        edit.disabled = remove.disabled = p.connected || connecting;
        card.append(
          box("meter"),
          box(
            "row controls",
            btn(
              t("logs"),
              async () =>
                modal(
                  name + " · " + t("logs"),
                  el("pre", "", (await call("logs", name)) || t("nodata")),
                ),
              "link",
            ),
            edit,
            el("span", "grow"),
            remove,
          ),
        );
      }
      if (p.connected && prefs.traffic) card.querySelector(".meter").replaceChildren(stats(p));
    }
    filter();
  }
  function otpForm(name) {
    const code = input("password", "", t("otp"));
    code.required = true;
    code.maxLength = 32;
    const f = form(async () => {
      await call("otp", name, code.value.trim());
      code.value = "";
      refresh();
    });
    f.className = "otp";
    f.append(box("row", code, submit(t("submit"))));
    return f;
  }
  async function ask(p) {
    if (await call("password", p.name)) return connect(p.name);
    const pw = input("password");
    pw.required = true;
    const remember = check(t("remember"), true);
    const f = form(() => {
      const v = pw.value;
      pw.value = "";
      sheet.close();
      return connect(p.name, v, remember.firstChild.checked);
    });
    f.append(label(t("password"), pw), remember, buttons(t("connect")));
    modal(p.name, f);
    pw.focus();
  }
  async function connect(name, pw = "", remember = false) {
    if (busy.has(name)) return;
    busy.add(name);
    render();
    try {
      await call("connect", name, pw, { remember });
    } catch (e) {
      if (busy.has(name)) warn(e);
    } finally {
      busy.delete(name);
      render();
      refresh();
    }
  }
  async function disconnect(name) {
    busy.delete(name);
    await call("disconnect", name);
    refresh();
  }
  let refreshing = false;
  async function refresh() {
    if (refreshing) return;
    refreshing = true;
    try {
      const s = await call("snapshot");
      online = true;
      profiles = s.profiles || [];
      ready = s.ready;
      traffic = s.traffic || [];
      for (const item of traffic) {
        const g = graphs.get(item.name) || [0];
        g.push(item.receiveBps + item.sendBps);
        graphs.set(item.name, g.slice(-60));
      }
      render();
      if (lastSnapshot !== JSON.stringify(profiles)) {
        lastSnapshot = JSON.stringify(profiles);
        for (const p of profiles)
          if (!dns.has(p.name)) {
            const c = await call("config", p.name);
            dns.set(p.name, [c.domains, c.dnsServers, c.backupGateways].join(" "));
          }
        filter();
      }
    } catch (e) {
      online = false;
      ready = false;
      render();
    } finally {
      refreshing = false;
    }
  }
  function editor(config = {}, original = "") {
    const c = { name: "", type: "openfortivpn", port: "443", autoReconnect: true, ...config };
    const controls = {};
    function field(k, title, kind = "text", hint = "") {
      const eln =
        kind === "area"
          ? el("textarea")
          : kind === "check"
            ? check(title, c[k])
            : typeof kind === "object"
              ? select(kind, c[k] || Object.keys(kind)[0])
              : input(kind, c[k] || "", hint);
      if (kind === "area") {
        eln.value = c[k] || "";
        eln.placeholder = hint;
      }
      controls[k] = kind === "check" ? eln.firstChild : eln;
      return kind === "check" ? eln : label(title, eln);
    }
    const f = form(async () => {
      const cfg = { ...c };
      for (const [k, n] of Object.entries(controls))
        cfg[k] = n.type === "checkbox" ? n.checked : n.value.trim();
      cfg.password = controls.password.value;
      cfg.failoverThreshold = Number(cfg.failoverThreshold) || 2;
      if (!!cfg.domains !== !!cfg.dnsServers) throw Error(t("badDNS"));
      if (cfg.type !== "openvpn") cfg.config = "";
      if (cfg.type !== "openconnect") {
        cfg.openConnectProtocol = "";
        cfg.externalBrowser = false;
      }
      if (cfg.type !== "ipsec") delete cfg.ipsec;
      await call("save", original, "", { config: cfg });
      dns.clear();
      lastSnapshot = "";
      sheet.close();
      $("search").value = "";
      refresh();
    });
    const type = field(
      "type",
      t("type"),
      original && c.type === "ipsec"
        ? types
        : { openfortivpn: types.openfortivpn, openconnect: types.openconnect, openvpn: "OpenVPN" },
    );
    const protocol = field("openConnectProtocol", t("server"), protocols);
    const raw = field("config", "OpenVPN", "area");
    controls.config.rows = 5;
    const file = input("file");
    file.accept = ".ovpn,.conf";
    file.onchange = run(async () => {
      if (file.files.length) await importVPN(file.files[0], controls);
    });
    const ovpn = box("stack", file, raw);
    const adv = el("details");
    adv.append(
      el("summary", "", t("advanced")),
      box(
        "stack",
        field("backupGateways", t("backup"), "area"),
        field(
          "failoverThreshold",
          prefs.language === "tr" ? "Geçiş için deneme sayısı" : "Failover threshold",
          "number",
          "2",
        ),
        field("domains", t("domains"), "text", "example.org"),
        field("dnsServers", t("dns"), "text", "10.0.0.53"),
        field("description", t("description"), "area"),
      ),
    );
    controls.failoverThreshold.min = 1;
    controls.failoverThreshold.max = 10;
    f.append(
      field("name", t("name")),
      type,
      protocol,
      box("pair", field("host", t("host")), field("port", t("port"), "number")),
      ovpn,
      field("user", t("user")),
      field("password", t("password"), "password", original ? t("keep") : ""),
      field("twoFactor", t("two"), "check"),
      field("autoReconnect", t("auto"), "check"),
      field("routes", t("network"), "area", "10.0.0.0/16, 192.168.2.0/24"),
      adv,
      buttons(t("save")),
    );
    for (const k of ["name", "host", "port", "routes"]) controls[k].required = true;
    controls.port.min = 1;
    controls.port.max = 65535;
    function sync() {
      protocol.hidden = controls.type.value !== "openconnect";
      ovpn.hidden = controls.type.value !== "openvpn";
      controls.config.required = !ovpn.hidden;
    }
    controls.type.onchange = sync;
    sync();
    if (c.type === "ipsec") {
      controls.type.disabled = true;
      f.prepend(el("div", "warm", t("unsupported") + " · IPsec"));
    }
    modal(original ? t("edit") + " · " + original : t("new"), f);
    controls.name.focus();
  }
  async function importVPN(file, fields) {
    if (file.size > 1024 * 1024 || !/\.(ovpn|conf)$/i.test(file.name))
      throw Error(t("importError"));
    const config = await file.text(),
      m = config.match(/^\s*remote\s+([^\s]+)(?:[ \t]+(\d+))?/im);
    if (!m) throw Error(t("importError"));
    if (fields) {
      fields.config.value = config;
      fields.host.value = m[1];
      fields.port.value = m[2] || "1194";
      if (!fields.name.value) fields.name.value = file.name.replace(/\.[^.]+$/, "");
      return;
    }
    editor({
      name: file.name.replace(/\.[^.]+$/, ""),
      type: "openvpn",
      host: m[1],
      port: m[2] || "1194",
      config,
    });
  }
  document.addEventListener("dragover", (e) => e.preventDefault());
  document.addEventListener(
    "drop",
    run(async (e) => {
      e.preventDefault();
      if (e.dataTransfer.files.length) await importVPN(e.dataTransfer.files[0]);
    }),
  );
  function entry(title, detail) {
    return box("entry", el("strong", "", title), el("p", "", detail));
  }
  async function details(k) {
    const rows = await call(k);
    const stack = box("stack");
    for (const r of rows || []) {
      if (k === "routes") stack.append(entry(r.cidr, r.profile + " · " + r.port));
      if (k === "flows")
        stack.append(
          entry(r.process + " · " + r.remote, r.profile + " · " + r.protocol + " · PID " + r.pid),
        );
      if (k === "history")
        stack.append(
          entry(
            r.profile + " · " + t(r.event),
            new Date(r.time).toLocaleString(prefs.language) +
              "   ↓ " +
              bytes(r.received) +
              "   ↑ " +
              bytes(r.sent),
          ),
        );
      if (k === "analytics") {
        const e = entry(r.name, "↓ " + bytes(r.received) + "    ↑ " + bytes(r.sent));
        for (const day of Object.keys(r.daily || {})
          .sort()
          .reverse()
          .slice(0, 7)) {
          const d = r.daily[day];
          e.append(el("p", "", day + "   ↓ " + bytes(d.received) + "   ↑ " + bytes(d.sent)));
        }
        stack.append(e);
      }
    }
    if (!stack.childElementCount) stack.append(box("empty", icon(k), t("nodata")));
    modal(t(k), stack);
  }
  function tester() {
    const ip = input("text", "", "10.0.0.1"),
      out = box("stack");
    const f = form(async () => {
      $("error").textContent = "";
      out.replaceChildren();
      if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(ip.value.trim())) throw Error(t("required"));
      const data = await call("test", "", ip.value.trim());
      if (data.conflict) out.append(el("p", "warm", t("conflict")));
      for (const m of data.matches || [])
        out.append(
          entry(m.profile, m.cidr + " · " + t(m.connected ? "connected" : "disconnected")),
        );
      if (!out.childElementCount) out.append(el("p", "muted", t("notfound")));
    });
    f.append(box("row", ip, submit(t("testbtn"))), out);
    modal(t("test"), f);
    ip.focus();
  }
  function settings() {
    const theme = select({ system: t("system"), dark: t("dark"), light: t("light") }, prefs.theme);
    const lang = select({ tr: "Türkçe", en: "English" }, prefs.language);
    const show = check(t("traffic"), prefs.traffic);
    const f = form(async () => {
      const next = { theme: theme.value, language: lang.value, traffic: show.firstChild.checked };
      await call("preferences", "", JSON.stringify(next));
      Object.assign(prefs, next);
      sheet.close();
      apply();
    });
    f.append(label(t("theme"), theme), label(t("language"), lang), show, buttons(t("save")));
    modal(t("settings"), f);
  }
  const dark = matchMedia("(prefers-color-scheme: dark)");
  function apply() {
    document.documentElement.dataset.theme =
      prefs.theme === "system" ? (dark.matches ? "dark" : "light") : prefs.theme;
    document.documentElement.lang = prefs.language;
    call("theme", "", document.documentElement.dataset.theme);

    for (const n of document.querySelectorAll("[data-tr]")) n.textContent = t(n.dataset.tr);
    for (const n of document.querySelectorAll("[data-icon]"))
      n.replaceChildren(icon(n.dataset.icon));
    for (const [id, k] of Object.entries({
      more: "more",
      new: "add",
      close: "cancel",
      search: "search",
    })) {
      $(id).title = t(k);
      $(id).setAttribute("aria-label", t(k));
    }
    $("search").placeholder = t("search");
    const menu = $("menu");
    menu.replaceChildren();
    for (const k of [
      "routes",
      "flows",
      "test",
      "history",
      "analytics",
      "-",
      "import",
      "settings",
      "help",
      "-",
      "reset",
    ]) {
      if (k === "-") {
        menu.append(el("hr"));
        continue;
      }
      menu.append(
        btn(
          t(k),
          async () => {
            menu.hidden = true;
            if (k === "test") return tester();
            if (k === "settings") return settings();
            if (k === "reset") return confirmAction(t(k), t("resetQ"), () => call("reset"));
            if (k === "import") {
              const file = input("file");
              file.accept = ".ovpn,.conf";
              file.onchange = run(() => importVPN(file.files[0]));
              file.click();
              return;
            }
            if (k === "help")
              return modal(
                t(k),
                box(
                  "stack",
                  el("p", "", t("note")),
                  el(
                    "pre",
                    "",
                    "vpntorisctl.exe status\nvpntorisctl.exe routes\nvpntorisctl.exe flows",
                  ),
                  el("p", "muted", t("unsupported") + " · IPsec, SAML / SSO"),
                ),
              );
            await details(k);
          },
          k === "reset" ? "danger" : "",
          k,
        ),
      );
    }
    render();
  }
  $("more").onclick = () => ($("menu").hidden = !$("menu").hidden);
  $("new").onclick = () => editor();
  $("options").onclick = settings;
  $("quit").onclick = () => {
    if (profiles.some((p) => p.connected || p.needsOtp) || busy.size) {
      confirmAction(t("quit"), t("resetQ"), async () => {
        await call("reset");
        call("quit");
      });
    } else call("quit");
  };
  document.addEventListener("click", (e) => {
    if (!e.target.closest("#more,nav")) $("menu").hidden = true;
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") $("menu").hidden = true;
    if (e.ctrlKey && !sheet.open && e.key === "f") {
      e.preventDefault();
      $("search").focus();
    }
    if (e.ctrlKey && !sheet.open && e.key === "n") {
      e.preventDefault();
      editor();
    }
  });
  dark.onchange = apply;
  const empty = box("empty");
  empty.id = "empty";
  list.append(empty);
  apply();
  call("preferences")
    .then((p) => {
      Object.assign(prefs, p);
      apply();
    })
    .catch(warn);
  refresh();
  setInterval(refresh, 1600);
})();
