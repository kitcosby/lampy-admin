(function () {
  "use strict";

  // Kept strictly in memory (never localStorage/sessionStorage).
  let sessionHeader = "";

  const identityEl = document.getElementById("identity-line");
  const bannerEl = document.getElementById("status-banner");
  const distroSelect = document.getElementById("distro-select");
  const refreshBtn = document.getElementById("refresh-btn");
  const checkedAtEl = document.getElementById("checked-at");
  const tcpBody = document.getElementById("tcp-body");
  const httpBody = document.getElementById("http-body");

  function showBanner(text, kind) {
    bannerEl.textContent = text;
    bannerEl.className = "banner " + (kind || "warn");
  }

  function clearBanner() {
    bannerEl.textContent = "";
    bannerEl.className = "banner hidden";
  }

  function parseAndClearFragmentToken() {
    const hash = window.location.hash || "";
    const match = hash.match(/token=([0-9a-fA-F]+)/);
    if (hash) {
      window.history.replaceState(null, "", window.location.pathname + window.location.search);
    }
    return match ? match[1] : "";
  }

  async function exchangeToken(bootstrapToken) {
    const res = await fetch("/api/session/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      credentials: "same-origin",
      body: JSON.stringify({ token: bootstrapToken })
    });
    if (!res.ok) {
      throw new Error("Session exchange failed (HTTP " + res.status + "). Relaunch via lampy-admin-win.ps1.");
    }
    const data = await res.json();
    sessionHeader = data.session_header || "";
  }

  async function loadIdentity() {
    const res = await fetch("/api/identity", { credentials: "same-origin" });
    if (!res.ok) throw new Error("Identity check failed (HTTP " + res.status + ")");
    const id = await res.json();
    identityEl.textContent = id.app_id + " " + id.version + " (nonce " + id.nonce.slice(0, 8) + ")";
  }

  function makeBadge(label, cls) {
    const span = document.createElement("span");
    span.className = "badge " + cls;
    span.textContent = label;
    return span;
  }

  function renderDistros(distros, selected) {
    distroSelect.innerHTML = "";
    if (!distros || distros.length === 0) {
      const opt = document.createElement("option");
      opt.value = "";
      opt.textContent = "(none found)";
      distroSelect.appendChild(opt);
      return;
    }
    distros.forEach(function (name) {
      const opt = document.createElement("option");
      opt.value = name;
      opt.textContent = name;
      if (name === selected) opt.selected = true;
      distroSelect.appendChild(opt);
    });
  }

  function renderOverview(data) {
    checkedAtEl.textContent = "Last checked: " + data.checked_at;
    renderDistros(data.distros, data.selected_distro);

    if (data.discovery_error) {
      showBanner("WSL discovery error: " + data.discovery_error, "error");
    } else if (data.forwarding_suspect) {
      showBanner("One or more ports respond inside WSL but not on Windows 127.0.0.1 (forwarding_broken).", "warn");
    } else {
      clearBanner();
    }

    tcpBody.innerHTML = "";
    (data.tcp || []).forEach(function (row) {
      const tr = document.createElement("tr");
      const badgeCls = row.status === "open" ? "ok" : (row.status === "forwarding_broken" ? "warn" : "error");
      tr.innerHTML =
        "<td>" + row.name + "</td>" +
        "<td>" + row.port + "</td>" +
        "<td>" + (row.windows_tcp ? "open" : "closed") + "</td>" +
        "<td>" + (row.wsl_tcp === null ? "n/a" : (row.wsl_tcp ? "open" : "closed")) + "</td>" +
        "<td></td>";
      tr.lastElementChild.appendChild(makeBadge(row.status, badgeCls));
      tcpBody.appendChild(tr);
    });

    httpBody.innerHTML = "";
    (data.http || []).forEach(function (row) {
      const tr = document.createElement("tr");
      const badgeCls = row.state === "ok" ? "ok" : (row.state === "mismatch" ? "warn" : "error");
      tr.innerHTML =
        "<td>" + row.name + "</td>" +
        "<td>" + row.url + "</td>" +
        "<td>" + row.expected_status + "</td>" +
        "<td>" + (row.actual_status === null ? "err" : row.actual_status) + "</td>" +
        "<td></td>";
      tr.lastElementChild.appendChild(makeBadge(row.state, badgeCls));
      httpBody.appendChild(tr);
    });
  }

  async function loadOverview() {
    const distro = distroSelect.value || "";
    const qs = distro ? "?distro=" + encodeURIComponent(distro) : "";
    const res = await fetch("/api/overview" + qs, {
      credentials: "same-origin",
      headers: { "X-Lampy-Session": sessionHeader }
    });
    if (!res.ok) {
      throw new Error("Overview failed (HTTP " + res.status + ")");
    }
    const data = await res.json();
    renderOverview(data);
  }

  async function init() {
    try {
      await loadIdentity();
      const token = parseAndClearFragmentToken();
      if (!token) {
        showBanner("Missing session bootstrap token in URL fragment. Launch via lampy-admin-win.ps1.", "error");
        return;
      }
      await exchangeToken(token);
      await loadOverview();
    } catch (err) {
      showBanner(err.message, "error");
    }
  }

  refreshBtn.addEventListener("click", function () {
    loadOverview().catch(function (err) { showBanner(err.message, "error"); });
  });
  distroSelect.addEventListener("change", function () {
    loadOverview().catch(function (err) { showBanner(err.message, "error"); });
  });

  init();
})();
