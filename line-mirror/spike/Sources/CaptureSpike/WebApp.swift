// The iPhone web app, served by the Mac. One self-contained page: no
// external scripts, fonts or trackers. Add it to the Home Screen from Safari.
enum WebApp {
    static let manifest = #"""
    {"name":"LINE Mirror","short_name":"Mirror","start_url":"/","display":"standalone",
     "background_color":"#0f1115","theme_color":"#0f1115","icons":[{"src":"/icon.svg","sizes":"any","type":"image/svg+xml"}]}
    """#

    static let icon = #"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 180 180"><rect width="180" height="180" rx="40" fill="#14171d"/><path d="M50 62h58a14 14 0 0 1 14 14v24a14 14 0 0 1-14 14H78l-18 14v-14h-10a14 14 0 0 1-14-14V76a14 14 0 0 1 14-14z" fill="#e9ecf2"/><path d="M84 92h46a12 12 0 0 1 12 12v20a12 12 0 0 1-12 12h-8v12l-15-12H84a12 12 0 0 1-12-12v-20a12 12 0 0 1 12-12z" fill="#5b8def"/></svg>
    """#

    static let html = #"""
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-status-bar-style" content="default">
    <meta name="apple-mobile-web-app-title" content="Mirror">
    <meta name="theme-color" content="#f6f7f9" media="(prefers-color-scheme: light)">
    <meta name="theme-color" content="#0f1115" media="(prefers-color-scheme: dark)">
    <link rel="manifest" href="/manifest.webmanifest">
    <link rel="apple-touch-icon" href="/icon.svg">
    <title>LINE Mirror</title>
    <style>
    :root{
      --bg:#f6f7f9; --surface:#ffffff; --surface-2:#eef0f4; --line:#e3e6ec;
      --text:#12151b; --text-2:#5d6573; --text-3:#8b93a1;
      --accent:#3b6fe0; --accent-text:#ffffff; --accent-soft:#e6eefc;
      --out:#3b6fe0; --out-text:#ffffff; --out-text-2:rgba(255,255,255,.72);
      --in:#ffffff; --in-text:#12151b; --in-text-2:#6b7380;
      --warn:#9a5b00; --warn-bg:#fff4e0; --ok:#1f8a4c;
      --r-bubble:20px; --shadow:0 1px 2px rgba(16,20,28,.06),0 4px 16px rgba(16,20,28,.04);
      --ease:cubic-bezier(.2,.8,.2,1);
    }
    @media (prefers-color-scheme: dark){:root{
      --bg:#0f1115; --surface:#171a21; --surface-2:#1e222b; --line:#262b35;
      --text:#eef1f6; --text-2:#a3abb9; --text-3:#717a89;
      --accent:#6a93f2; --accent-text:#0b0d12; --accent-soft:#1d2840;
      --out:#4a78e6; --out-text:#ffffff; --out-text-2:rgba(255,255,255,.7);
      --in:#1e222b; --in-text:#eef1f6; --in-text-2:#98a1b0;
      --warn:#f0b35a; --warn-bg:#2b2416; --ok:#4cc38a;
      --shadow:none;
    }}
    *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    html,body{margin:0;height:100%;background:var(--bg);color:var(--text);
      font:16px/1.4 -apple-system,BlinkMacSystemFont,"SF Pro Text","Hiragino Sans",system-ui,sans-serif;
      -webkit-font-smoothing:antialiased}
    button{font:inherit;color:inherit;background:none;border:0;padding:0;cursor:pointer}
    .view{position:fixed;inset:0;display:flex;flex-direction:column;background:var(--bg);
      transition:transform .32s var(--ease)}
    #chatView{transform:translateX(100%)}
    body.in-chat #chatView{transform:none}
    body.in-chat #inboxView{transform:translateX(-24%)}
    header{padding:calc(env(safe-area-inset-top) + 10px) 16px 10px;background:color-mix(in srgb,var(--bg) 86%,transparent);
      -webkit-backdrop-filter:saturate(1.6) blur(18px);backdrop-filter:saturate(1.6) blur(18px);
      border-bottom:.5px solid var(--line);z-index:2}
    .large-title{font-size:32px;font-weight:700;letter-spacing:-.02em;margin:6px 0 10px}
    .row{display:flex;align-items:center;gap:10px}
    .status{font-size:12px;color:var(--text-3);display:flex;align-items:center;gap:6px}
    .dot{width:7px;height:7px;border-radius:50%;background:var(--text-3)}
    .dot.ok{background:var(--ok)} .dot.bad{background:var(--warn)}
    .search{width:100%;border:0;border-radius:11px;padding:9px 12px;background:var(--surface-2);color:var(--text);font:inherit;font-size:16px;outline:none}
    .scroll{flex:1;overflow-y:auto;-webkit-overflow-scrolling:touch;overscroll-behavior:contain}
    .notice{margin:12px 16px;padding:10px 12px;border-radius:12px;background:var(--warn-bg);color:var(--warn);font-size:13px}
    .chat{display:flex;gap:12px;align-items:center;width:100%;text-align:left;padding:11px 16px;position:relative}
    .chat:active{background:var(--surface-2)}
    .chat+.chat::before{content:"";position:absolute;top:0;left:76px;right:0;border-top:.5px solid var(--line)}
    .avatar{flex:none;width:48px;height:48px;border-radius:50%;display:grid;place-items:center;
      font-weight:600;font-size:17px;color:#fff;letter-spacing:-.01em}
    .chat-main{flex:1;min-width:0}
    .chat-top{display:flex;align-items:baseline;gap:8px}
    .chat-title{flex:1;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .chat-time{font-size:13px;color:var(--text-3);flex:none}
    .chat-bottom{display:flex;align-items:center;gap:8px;margin-top:2px}
    .chat-preview{flex:1;min-width:0;color:var(--text-2);font-size:15px}
    .chat-preview div{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .chat-preview .orig{color:var(--text-3);font-size:13px}
    .badge{flex:none;min-width:20px;height:20px;padding:0 6px;border-radius:10px;background:var(--accent);color:var(--accent-text);font-size:12px;font-weight:600;display:grid;place-items:center}
    .live{font-size:11px;font-weight:600;color:var(--ok);flex:none}
    .empty{padding:48px 24px;text-align:center;color:var(--text-3)}
    .nav{display:flex;align-items:center;gap:8px;min-height:36px}
    .back{color:var(--accent);font-size:17px;display:flex;align-items:center;gap:2px;padding:4px 6px 4px 0}
    .nav-title{flex:1;text-align:center;font-weight:600;font-size:17px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-right:56px}
    .messages{padding:12px 12px 20px;display:flex;flex-direction:column;gap:3px}
    .day{align-self:center;margin:14px 0 8px;font-size:12px;color:var(--text-3);font-weight:500}
    .sys{align-self:center;max-width:80%;margin:6px 0;font-size:12px;color:var(--text-3);text-align:center}
    .gap{align-self:center;margin:10px 0;font-size:12px;color:var(--warn)}
    .msg{display:flex;flex-direction:column;max-width:78%}
    .msg.in{align-self:flex-start} .msg.out{align-self:flex-end;align-items:flex-end}
    .sender{font-size:12px;color:var(--text-3);margin:8px 0 3px 12px}
    .bubble{padding:9px 13px;border-radius:var(--r-bubble);box-shadow:var(--shadow);white-space:pre-wrap;word-wrap:break-word;
      animation:pop .28s var(--ease)}
    .in .bubble{background:var(--in);color:var(--in-text);border-bottom-left-radius:6px}
    .out .bubble{background:var(--out);color:var(--out-text);border-bottom-right-radius:6px}
    .primary{font-size:16px}
    .secondary{font-size:13px;margin-top:4px;padding-top:4px;border-top:.5px solid currentColor;border-color:color-mix(in srgb,currentColor 18%,transparent)}
    .in .secondary{color:var(--in-text-2)} .out .secondary{color:var(--out-text-2)}
    .meta{font-size:11px;color:var(--text-3);margin:3px 8px 6px}
    .pending{opacity:.55;font-style:italic}
    @keyframes pop{from{opacity:0;transform:translateY(4px) scale(.98)}to{opacity:1;transform:none}}
    .composer{border-top:.5px solid var(--line);background:var(--surface);padding:10px 12px calc(env(safe-area-inset-bottom) + 10px)}
    .compose-row{display:flex;gap:8px;align-items:flex-end}
    textarea{flex:1;resize:none;border:0;border-radius:18px;padding:9px 14px;background:var(--surface-2);color:var(--text);font:inherit;font-size:16px;max-height:120px;outline:none}
    .btn{border-radius:18px;padding:9px 14px;background:var(--accent);color:var(--accent-text);font-weight:600;font-size:15px;flex:none}
    .btn.ghost{background:var(--surface-2);color:var(--text)}
    .btn:disabled{opacity:.4}
    .draft{margin-bottom:10px;padding:12px;border-radius:14px;background:var(--accent-soft)}
    .draft-ja{font-size:17px;white-space:pre-wrap}
    .draft-actions{display:flex;gap:8px;margin-top:10px}
    .hint{font-size:12px;color:var(--text-3);margin-top:6px}
    .pair{margin:auto;padding:32px 28px;text-align:center;max-width:420px}
    .pair h1{font-size:28px;letter-spacing:-.02em;margin:0 0 8px}
    .pair p{color:var(--text-2)}
    .settings{display:flex;gap:16px;align-items:center;justify-content:space-between;padding:12px 16px;font-size:15px}
    .switch{width:51px;height:31px;border-radius:16px;background:var(--surface-2);position:relative;transition:background .2s}
    .switch::after{content:"";position:absolute;top:2px;left:2px;width:27px;height:27px;border-radius:50%;background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.25);transition:transform .2s var(--ease)}
    .switch.on{background:var(--ok)} .switch.on::after{transform:translateX(20px)}
    .icon-btn{color:var(--accent);font-size:15px}
    @media (prefers-reduced-motion: reduce){*{animation:none!important;transition:none!important}}
    </style>
    </head>
    <body>
    <section class="view" id="inboxView">
      <header>
        <div class="row"><div class="status" id="status"><span class="dot"></span><span>Connecting…</span></div>
          <span style="flex:1"></span><button class="icon-btn" id="settingsBtn">Settings</button></div>
        <div class="large-title">Chats</div>
        <input class="search" id="search" type="search" placeholder="Search" autocomplete="off">
      </header>
      <div class="scroll" id="inbox"></div>
    </section>

    <section class="view" id="chatView">
      <header>
        <div class="nav"><button class="back" id="back">‹ Chats</button><div class="nav-title" id="chatTitle"></div></div>
      </header>
      <div class="scroll" id="chatScroll"><div class="messages" id="messages"></div></div>
      <div class="composer">
        <div id="draft"></div>
        <div class="compose-row">
          <textarea id="compose" rows="1" placeholder="Write in English…"></textarea>
          <button class="btn" id="translateBtn" disabled>Translate</button>
        </div>
      </div>
    </section>

    <script>
    (function(){
      "use strict";
      const $ = s => document.querySelector(s);
      const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;","'":"&#39;"}[c]));
      const store = {
        get(k){ try { return localStorage.getItem(k); } catch(e){ return null; } },
        set(k,v){ try { localStorage.setItem(k,v); } catch(e){} }
      };
      // The pairing token lives in the link (#token=…) so a Home Screen copy keeps it.
      const hashToken = new URLSearchParams(location.hash.slice(1)).get("token");
      if (hashToken) store.set("lm-token", hashToken);
      const token = hashToken || store.get("lm-token");
      let originalFirst = store.get("lm-original-first") === "1";
      let state = null, current = null, lastChatJSON = "", lastOk = 0, query = "", settingsOpen = false;

      async function api(path, opts){
        const r = await fetch(path, Object.assign({headers:{"X-Token":token||"","Content-Type":"application/json"}}, opts||{}));
        if (r.status === 401) { const e = new Error("unpaired"); e.unpaired = true; throw e; }
        const body = await r.json().catch(() => ({}));
        if (!r.ok && !body.status) throw new Error("HTTP " + r.status);
        return body;
      }

      function hue(s){ let h = 0; for (const c of s) h = (h * 31 + c.codePointAt(0)) % 360; return h; }
      function initials(s){ const t = s.trim(); if (!t) return "?"; const parts = t.split(/[\s,]+/).filter(Boolean);
        return (parts.length > 1 && /^[A-Za-z]/.test(t) ? parts[0][0] + parts[1][0] : [...t][0]).toUpperCase(); }
      function shortDate(label){
        if (!label) return "";
        const d = new Date(label); if (isNaN(d)) return label;
        const now = new Date();
        if (d.toDateString() === now.toDateString()) return "Today";
        const y = new Date(now); y.setDate(now.getDate() - 1);
        if (d.toDateString() === y.toDateString()) return "Yesterday";
        return d.toLocaleDateString(undefined, {month:"short", day:"numeric"});
      }
      function ago(ms){ const s = Math.round((Date.now() - ms) / 1000);
        return s < 5 ? "just now" : s < 60 ? s + "s ago" : Math.round(s/60) + " min ago"; }

      function showPairing(){
        $("#inbox").innerHTML = '<div class="pair"><h1>Pair with your Mac</h1><p>On your Mac, run <b>line-capture-spike serve</b> and scan the QR code it shows with your iPhone Camera.</p></div>';
        setStatus(false, "Not paired");
      }
      function setStatus(ok, text){
        $("#status").innerHTML = '<span class="dot ' + (ok ? "ok" : "bad") + '"></span><span>' + esc(text) + '</span>';
      }

      function renderInbox(){
        if (!state || settingsOpen) return;
        const q = query.toLowerCase();
        const chats = state.chats.filter(c => !q || (c.title + " " + c.preview + " " + (c.previewTranslation||"")).toLowerCase().includes(q));
        let html = "";
        if (!state.macOK) html += '<div class="notice">Your Mac can\'t read LINE right now (' + esc(state.macStatus) + '). Showing the last update.</div>';
        if (state.translationLeavesMac) html += '<div class="notice">Cloud translation is on: message text is sent to an online service.</div>';
        if (!chats.length) html += '<div class="empty">' + (q ? "No matches" : "No chats yet. Keep LINE open on your Mac.") + '</div>';
        for (const c of chats){
          const main = c.previewTranslation || c.preview;
          const orig = c.previewTranslation ? '<div class="orig">' + esc(c.preview) + '</div>' : "";
          html += '<button class="chat" data-id="' + esc(c.id) + '">'
            + '<div class="avatar" style="background:hsl(' + hue(c.title) + ' 42% 52%)">' + esc(initials(c.title)) + '</div>'
            + '<div class="chat-main"><div class="chat-top"><div class="chat-title">' + esc(c.title) + (c.memberCount ? ' <span class="chat-time">' + c.memberCount + '</span>' : "") + '</div>'
            + (c.isOpenOnMac ? '<span class="live">● LIVE</span>' : "")
            + '<span class="chat-time">' + esc(shortDate(c.dateLabel)) + '</span></div>'
            + '<div class="chat-bottom"><div class="chat-preview"><div>' + esc(main) + '</div>' + orig + '</div>'
            + (c.unread ? '<span class="badge">' + c.unread + '</span>' : "") + '</div></div></button>';
        }
        $("#inbox").innerHTML = html;
      }

      function bubbleText(m){
        const hasT = m.translation && m.translation !== m.text;
        const pending = m.translationStatus === "pending";
        let first = m.text, second = null;
        if (hasT) { first = originalFirst ? m.text : m.translation; second = originalFirst ? m.translation : m.text; }
        let html = '<div class="primary">' + esc(first) + '</div>';
        if (second) html += '<div class="secondary">' + esc(second) + '</div>';
        else if (pending) html += '<div class="secondary pending">Translating…</div>';
        return html;
      }

      function renderChat(chat){
        const json = JSON.stringify(chat) + originalFirst;
        if (json === lastChatJSON) return;
        lastChatJSON = json;
        const scroller = $("#chatScroll");
        const atBottom = scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 80;
        $("#chatTitle").textContent = chat.title;
        let html = "", lastDay = "", lastSender = null;
        if (!chat.messages.length){
          html = '<div class="empty">' + (chat.isOpenOnMac ? "Loading…" : "Open this chat in LINE on your Mac to mirror its messages here.<br><br>Until then you see its latest preview in the chat list.") + '</div>';
        }
        for (const m of chat.messages){
          const day = m.timestamp ? new Date(m.timestamp).toDateString() : "";
          if (day && day !== lastDay){ html += '<div class="day">' + esc(shortDate(m.timestamp)) + '</div>'; lastDay = day; lastSender = null; }
          if (m.gapBefore) html += '<div class="gap">Messages may be missing here</div>';
          if (m.direction === "system"){ html += '<div class="sys">' + esc(m.text) + '</div>'; lastSender = null; continue; }
          const dir = m.direction === "outgoing" ? "out" : "in";
          const showSender = chat.isGroup && dir === "in" && m.sender && m.sender !== lastSender;
          lastSender = dir === "in" ? m.sender : null;
          const meta = [m.time, dir === "out" && m.readCount ? (chat.isGroup ? "Read " + m.readCount : "Read") : null].filter(Boolean).join(" · ");
          html += '<div class="msg ' + dir + '">' + (showSender ? '<div class="sender">' + esc(m.sender) + '</div>' : "")
            + '<div class="bubble">' + bubbleText(m) + '</div>'
            + (meta ? '<div class="meta">' + esc(meta) + '</div>' : "") + '</div>';
        }
        $("#messages").innerHTML = html;
        if (atBottom) scroller.scrollTop = scroller.scrollHeight;
      }

      async function poll(){
        if (!token){ showPairing(); return; }
        try {
          state = await api("/api/state");
          lastOk = Date.now();
          renderInbox();
          if (current) renderChat(await api("/api/chat?id=" + encodeURIComponent(current)));
          setStatus(state.macOK, state.macOK ? "Mac connected" : state.macStatus);
        } catch(e){
          if (e.unpaired){ showPairing(); return; }
          setStatus(false, lastOk ? "Mac unreachable · last update " + ago(lastOk) : "Can't reach your Mac (same Wi-Fi?)");
        }
        setTimeout(poll, 2000);
      }

      function openChat(id){
        current = id; lastChatJSON = "";
        $("#messages").innerHTML = ""; $("#draft").innerHTML = "";
        document.body.classList.add("in-chat");
        api("/api/chat?id=" + encodeURIComponent(id)).then(c => { renderChat(c); $("#chatScroll").scrollTop = 1e9; }).catch(() => {});
      }
      $("#inbox").addEventListener("click", e => { const b = e.target.closest(".chat"); if (b) openChat(b.dataset.id); });
      $("#back").addEventListener("click", () => { document.body.classList.remove("in-chat"); current = null; });
      $("#search").addEventListener("input", e => { query = e.target.value; renderInbox(); });

      // Outgoing: English → Japanese, then copy and switch to LINE to send.
      const compose = $("#compose"), tBtn = $("#translateBtn");
      compose.addEventListener("input", () => {
        tBtn.disabled = !compose.value.trim();
        compose.style.height = "auto"; compose.style.height = Math.min(compose.scrollHeight, 120) + "px";
      });
      tBtn.addEventListener("click", async () => {
        const text = compose.value.trim(); if (!text) return;
        tBtn.disabled = true; tBtn.textContent = "…";
        try {
          const r = await api("/api/translate", {method:"POST", body: JSON.stringify({text, target:"ja"})});
          if (r.translation){
            $("#draft").innerHTML = '<div class="draft"><div class="draft-ja" id="draftJa">' + esc(r.translation) + '</div>'
              + '<div class="hint">' + esc(text) + (r.leftMac ? " · translated online" : " · translated on your Mac") + '</div>'
              + '<div class="draft-actions"><button class="btn" id="copyBtn">Copy</button><a class="btn ghost" href="line://" style="text-decoration:none">Open LINE</a></div></div>';
            $("#copyBtn").addEventListener("click", () => copy(r.translation));
          } else {
            $("#draft").innerHTML = '<div class="notice">' + esc(r.status === "notNeeded" ? "That's already Japanese." : (r.error || "Translation failed.")) + '</div>';
          }
        } catch(e){ $("#draft").innerHTML = '<div class="notice">Can\'t reach your Mac.</div>'; }
        tBtn.textContent = "Translate"; tBtn.disabled = !compose.value.trim();
      });
      function copy(text){
        const done = () => { const b = $("#copyBtn"); if (b){ b.textContent = "Copied ✓"; setTimeout(() => { if ($("#copyBtn")) $("#copyBtn").textContent = "Copy"; }, 1500); } };
        if (navigator.clipboard && window.isSecureContext){ navigator.clipboard.writeText(text).then(done, () => fallback()); return; }
        fallback();
        function fallback(){
          const t = document.createElement("textarea"); t.value = text; t.setAttribute("readonly", "");
          t.style.position = "fixed"; t.style.opacity = "0"; document.body.appendChild(t);
          t.focus(); t.setSelectionRange(0, text.length);
          try { document.execCommand("copy"); done(); } catch(e){}
          document.body.removeChild(t);
        }
      }

      // Settings: which language comes first.
      $("#settingsBtn").addEventListener("click", () => {
        settingsOpen = true;
        const on = originalFirst;
        $("#inbox").innerHTML = '<div class="settings"><span>Show Japanese first<br><span class="hint">Default: English translation first, original underneath</span></span>'
          + '<button class="switch' + (on ? " on" : "") + '" id="origSwitch" aria-label="Show Japanese first"></button></div>'
          + '<div class="settings"><span>Translation<br><span class="hint">' + esc(state ? state.translator : "") + '</span></span></div>'
          + '<div class="settings"><span class="hint">Messages are read by your Mac from LINE and translated there. Nothing is stored on this phone except this setting.</span></div>'
          + '<div class="settings"><button class="icon-btn" id="doneSettings">Done</button></div>';
        $("#origSwitch").addEventListener("click", () => { originalFirst = !originalFirst; store.set("lm-original-first", originalFirst ? "1" : "0"); $("#origSwitch").classList.toggle("on", originalFirst); lastChatJSON = ""; });
        $("#doneSettings").addEventListener("click", () => { settingsOpen = false; renderInbox(); });
      });

      poll();
    })();
    </script>
    </body>
    </html>
    """#
}
