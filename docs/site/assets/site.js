/* Drel site interactions: copy-to-clipboard buttons and inline playgrounds. */
(function () {
  "use strict";

  /* ── Cloudflare Web Analytics ─────────────────────────────────────── */
  // The dashboard "automatic injection" is not applied to this Pages
  // project, so install the manual snippet once per document. Its token must
  // come from a Web Analytics site created as a "JS Snippet" site: the token
  // of a zone's "Automatic setup" site is refused by the cross-origin
  // endpoint a manually installed beacon reports to, so the site records
  // nothing (that was the case from 2026-10-27 to 2027-01-02).
  if (location.origin === "https://drel.app" && !document.querySelector("script[data-cf-beacon]")) {
    const analytics = document.createElement("script");
    analytics.defer = true;
    analytics.type = "module";
    analytics.src = "https://static.cloudflareinsights.com/beacon.min.js";
    analytics.setAttribute("data-cf-beacon", '{"token": "4b4a544ec6a5458c979e693cb02d6853"}');
    document.head.appendChild(analytics);
  }

  /* ── Copy buttons ─────────────────────────────────────────────────── */
  function fallbackCopy(text) {
    const field = document.createElement("textarea");
    field.value = text;
    field.setAttribute("readonly", "");
    field.style.position = "fixed";
    field.style.opacity = "0";
    document.body.appendChild(field);
    field.select();
    try {
      document.execCommand("copy");
    } finally {
      field.remove();
    }
  }

  async function copyText(text) {
    try {
      await navigator.clipboard.writeText(text);
    } catch (error) {
      fallbackCopy(text);
    }
  }

  function initCopyButtons() {
    document.querySelectorAll("[data-copy-command]").forEach(function (button) {
      button.addEventListener("click", async function () {
        const command = button.dataset.copyCommand;
        const status = button.nextElementSibling;
        const originalText = button.textContent;
        await copyText(command);
        button.textContent = "✓ Copied!";
        button.classList.add("copied");
        if (status) {
          status.textContent = "Copied to clipboard — paste it wherever you need.";
        }
        window.setTimeout(function () {
          button.textContent = originalText;
          button.classList.remove("copied");
          if (status) status.textContent = "";
        }, 2200);
      });
    });
  }

  /* ── Push playground ──────────────────────────────────────────────── */
  // A small client-side request builder. The device key never leaves the
  // page: the request is sent straight from the browser to the relay.
  //
  // Two ways to name a destination:
  //   * a key      — the official relay is assumed
  //   * an address — a full push address, self-hosted or not
  // Templates are grouped by what the sender is trying to do, so the right
  // one is obvious from its title and description rather than from a flat
  // list of eight equal chips.
  const TEMPLATE_GROUPS = [
    {
      title: "Just send a message",
      description: "A title and a body. Nothing opens when it is tapped.",
      templates: [
        {
          key: "plain",
          label: "Plain text",
          hint: "The simplest possible notification.",
          fields: { title: "Drel", body: "Your first notification!" },
        },
        {
          key: "badge",
          label: "With a badge and sound",
          hint: "Sets an app badge and a named notification sound.",
          fields: {
            title: "Unread messages",
            body: "You have 3 new messages",
            badge: 3,
            sound: "alarm.caf",
          },
        },
      ],
    },
    {
      title: "Open a web page",
      description: "Tapping the notification opens an exact HTTPS destination.",
      templates: [
        {
          key: "url",
          label: "Open a URL",
          hint: "The destination opens as a normal page.",
          fields: {
            title: "Build complete",
            body: "Open the release report",
            url: "https://tools.example/release/42",
          },
        },
        {
          key: "immersive",
          label: "Open fullscreen",
          hint: "The destination opens in the immersive container.",
          fields: {
            title: "Build complete",
            body: "Open the release report",
            url: "https://tools.example/release/42",
            display: "full",
          },
        },
        {
          key: "sheet",
          label: "Open as a sheet",
          hint: "The destination opens as a sheet instead of a full page.",
          fields: {
            title: "New order",
            body: "Order 1024 is ready",
            url: "https://tools.example/orders/1024",
            display: "sheet",
          },
        },
      ],
    },
    {
      title: "Open a screen inside an app",
      description: "Routes into a registered web app at an exact route.",
      templates: [
        {
          key: "route",
          label: "App route",
          hint: "The route must be listed in the app's signed manifest.",
          fields: {
            title: "New order",
            body: "Order 1024 is ready",
            appId: "com.example.orders",
            route: "/app/orders/1024",
          },
        },
      ],
    },
    {
      title: "Rich content",
      description: "Renders a structured card in the Inbox instead of plain text.",
      templates: [
        {
          key: "otp",
          label: "Verification code",
          hint: "Shows a copyable code card, with an optional expiry.",
          fields: {
            title: "Login code",
            body: "Code 482 901, valid for 5 minutes",
            contentType: "otp",
            verificationCode: "482 901",
            copy: "482901",
          },
        },
        {
          key: "markdown",
          label: "Markdown body",
          hint: "Renders formatted content in the message detail.",
          fields: {
            title: "Release notes",
            body: "**Build 98** is live\n\n- Offline packages\n- Native actions",
            contentType: "markdown",
          },
        },
        {
          key: "qr",
          label: "QR code",
          hint: "The host generates the QR image from the payload.",
          fields: {
            title: "Scan to sign in",
            body: "Open your camera and scan this code",
            contentType: "qr",
            qrPayload: "https://drel.app/signin?ticket=abc123",
          },
        },
      ],
    },
  ];

  // A flat lookup so the renderer does not have to walk the groups.
  const TEMPLATES = {};
  TEMPLATE_GROUPS.forEach(function (group) {
    group.templates.forEach(function (template) {
      TEMPLATES[template.key] = template;
    });
  });

  const DISPLAY_OPTIONS = [
    { value: "", label: "Default (normal page)" },
    { value: "full", label: "Fullscreen (immersive)" },
    { value: "sheet", label: "Sheet" },
  ];

  const FIELD_LABELS = {
    title: "Title",
    body: "Body",
    url: "Destination URL",
    appId: "App ID",
    route: "Route",
    contentType: "Content type",
    verificationCode: "Verification code",
    copy: "Copy value",
    badge: "Badge",
    sound: "Sound",
  };

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function buildPlayground(root) {
    const officialBase = root.dataset.official || "https://api.drel.app";

    const addressHost = el("div", "playground-address");
    const templateHost = el("div", "playground-fields");
    let chinese = /^zh/i.test(navigator.language);
    try {
      const preference = localStorage.getItem("drel-home-language");
      if (preference) chinese = preference === "zh";
    } catch { /* Storage is optional. */ }
    const t = (en, zh) => chinese ? zh : en;
    if (chinese) {
      root.parentElement.querySelector("h2").textContent = "试发通知";
      root.previousElementSibling.textContent = "从 Drel 复制推送地址。浏览器将直接向该地址发送消息，请勿分享地址。";
      root.lang = "zh-CN";
    }
    const templates = el("details");
    const summary = el("summary", "", t("More templates", "更多模板"));
    const sendLabel = t("Send test push", "发送测试通知");
    const picker = el("div", "playground-groups");

    let active = "plain";

    // -- The push address, first -----------------------------------------
    // One field covers every destination: the official relay and any
    // self-hosted relay use the same <base>/<key> shape, so pasting the
    // address the user copied out of Drel is always enough.
    const addressField = el("label", "playground-field");
    addressField.appendChild(el("span", "playground-field-label", t("Push address", "推送地址")));
    const addressInput = el("input", "playground-input playground-input-lg");
    addressInput.type = "text";
    addressInput.placeholder = "https://api.drel.app/YOUR_KEY";
    addressInput.autocomplete = "off";
    addressInput.spellcheck = false;
    addressField.appendChild(addressInput);
    addressHost.appendChild(addressField);
    // -- Template picker, grouped by intent -------------------------------
    function renderTemplateFields() {
      const template = TEMPLATES[active];
      templateHost.innerHTML = "";
      const labels = chinese ? { ...FIELD_LABELS, title: "标题", body: "内容" } : FIELD_LABELS;
      Object.keys(template.fields).forEach(function (key) {
        if (key === "display") return;
        const row = el("label", "playground-field");
        row.appendChild(el("span", "playground-field-label", labels[key] || key));
        const input = el("input", "playground-input");
        input.type = "text";
        input.name = key;
        input.value = template.fields[key];
        if (chinese && active === "plain" && key === "body") input.value = "你好，推送已送达！";
        row.appendChild(input);
        templateHost.appendChild(row);
      });

      if (!("url" in template.fields)) {
        if (active !== "plain") templateHost.appendChild(el("p", "playground-hint", template.hint));
        return;
      }
      const display = el("input", "playground-input");
      display.name = "display";
      display.type = "hidden";
      display.value = template.fields.display || "";
      templateHost.appendChild(display);
      // The display choice is a clickable segmented control, not a <select>.
      const displayRow = el("div", "playground-field");
      displayRow.appendChild(el("span", "playground-field-label", "Presentation"));
      const segment = el("div", "playground-segment");
      DISPLAY_OPTIONS.forEach(function (option) {
        const chip = el("button", "playground-chip", option.label);
        chip.type = "button";
        chip.dataset.value = option.value;
        if (String(template.fields.display || "") === option.value) {
          chip.classList.add("active");
        }
        chip.addEventListener("click", function () {
          segment.querySelectorAll(".playground-chip").forEach(function (node) {
            node.classList.remove("active");
          });
          chip.classList.add("active");
          display.value = option.value;
          updatePreview();
        });
        segment.appendChild(chip);
      });
      displayRow.appendChild(segment);
      templateHost.appendChild(displayRow);

      templateHost.appendChild(el("p", "playground-hint", template.hint));
    }

    TEMPLATE_GROUPS.forEach(function (group) {
      const groupEl = el("div", "playground-group");
      const heading = el("div", "playground-group-head");
      heading.appendChild(el("span", "playground-group-title", group.title));
      heading.appendChild(el("span", "playground-group-desc", group.description));
      groupEl.appendChild(heading);

      const chips = el("div", "playground-group-chips");
      group.templates.forEach(function (template) {
        const chip = el("button", "playground-chip", template.label);
        chip.type = "button";
        chip.dataset.template = template.key;
        chip.title = template.hint;
        if (template.key === active) chip.classList.add("active");
        chip.addEventListener("click", function () {
          active = template.key;
          summary.textContent = t("Template: ", "模板 · ") + template.label;
          templates.open = false;
          summary.focus();
          picker.querySelectorAll(".playground-chip").forEach(function (node) {
            node.classList.remove("active");
          });
          chip.classList.add("active");
          renderTemplateFields();
          updatePreview();
        });
        chips.appendChild(chip);
      });
      groupEl.appendChild(chips);
      picker.appendChild(groupEl);
    });

    // -- Request preview --------------------------------------------------
    const preview = el("pre", "playground-preview");
    const sendButton = el("button", "playground-send", sendLabel);
    sendButton.type = "button";
    const result = el("p", "playground-result");

    /* Resolve the pasted address into a request.
     *
     * The address already names the host, the path and the key, so the
     * request is built from it rather than from the key alone.
     */
    function resolveTarget() {
      const raw = addressInput.value.trim();
      if (!raw) {
        return { error: t("Paste the push address from Drel first.", "请先粘贴 Drel 中的推送地址。") };
      }
      let parsed;
      try {
        parsed = new URL(raw);
      } catch (error) {
        return { error: t("That is not a valid address.", "请输入完整的推送地址。") };
      }
      if (parsed.protocol !== "https:" && parsed.protocol !== "http:") {
        return { error: t("The address must use http or https.", "推送地址应以 http 或 https 开头。") };
      }
      const segments = parsed.pathname.split("/").filter(Boolean);
      if (!segments.length) {
        return { error: t("The address is missing a device key.", "地址缺少设备密钥。") };
      }
      const key = segments[segments.length - 1];
      const base = parsed.origin + "/" + segments.slice(0, -1).join("/");
      return {
        mode: "address",
        key: key,
        base: base.replace(/\/$/, ""),
        url: parsed.origin + parsed.pathname,
      };
    }

    function collectFields() {
      const fields = {};
      templateHost.querySelectorAll(".playground-input").forEach(function (input) {
        if (!input.value) return;
        let value = input.value;
        if (input.name === "badge") {
          const parsed = Number(value);
          value = Number.isNaN(parsed) ? value : parsed;
        }
        fields[input.name] = value;
      });
      return fields;
    }

    function buildUrl(target, fields) {
      const query = [];
      // Every documented field is accepted as a query parameter by both the
      // official relay and the self-hosted Go relay.
      const QUERY_FIELDS = [
        "url", "display", "mode", "appId", "route", "contentType",
        "verificationCode", "copy", "sound", "badge", "group", "threadId",
        "level", "id", "revision", "delete", "expiresAt", "ttl",
        "actionState", "requestId", "qrPayload", "statePath", "markdown",
        "isArchive", "autoCopy", "params",
      ];
      QUERY_FIELDS.forEach(function (name) {
        const value = fields[name];
        if (value === undefined || value === null || value === "") return;
        query.push(name + "=" + encodeURIComponent(value));
      });
      const title = fields.title ? "/" + encodeURIComponent(fields.title) : "";
      const body = fields.body ? "/" + encodeURIComponent(fields.body) : "";
      const suffix = query.length ? "?" + query.join("&") : "";
      return target.base + "/" + target.key + title + body + suffix;
    }

    function updatePreview() {
      const target = resolveTarget();
      if (target.error) {
        preview.textContent = target.error;
        return;
      }
      const url = buildUrl(target, collectFields());
      preview.textContent = "curl '" + url + "'";
    }

    sendButton.addEventListener("click", async function () {
      const target = resolveTarget();
      if (target.error) {
        result.textContent = target.error;
        result.className = "playground-result error";
        return;
      }
      const url = buildUrl(target, collectFields());

      sendButton.disabled = true;
      sendButton.textContent = t("Sending…", "发送中…");
      result.textContent = "";
      result.className = "playground-result";
      try {
        const response = await fetch(url, { method: "GET" });
        const text = await response.text();
        result.textContent = "HTTP " + response.status + " — " + text.slice(0, 400);
        result.className = response.ok
          ? "playground-result success"
          : "playground-result error";
      } catch (error) {
        result.textContent = "Request failed: " + error.message;
        result.className = "playground-result error";
        if (/Failed to fetch|NetworkError|Load failed/i.test(error.message || "")) {
          result.textContent +=
            " — the server may have blocked the request because it does not allow " +
            "cross-origin requests from this page. A self-hosted relay needs the " +
            "browser origin added to its CORS allowlist, or expand the cURL request below.";
        }
      } finally {
        sendButton.disabled = false;
        sendButton.textContent = sendLabel;
        updatePreview();
      }
    });

    addressInput.addEventListener("input", updatePreview);
    templateHost.addEventListener("input", updatePreview);

    result.setAttribute("role", "status");
    templates.append(summary, picker);
    const request = el("details");
    request.append(el("summary", "", t("View cURL request (contains your key)", "查看 cURL 请求（含密钥）")), preview);
    root.append(addressHost, templates, templateHost, sendButton, result, request);

    renderTemplateFields();
    updatePreview();
  }

  function initPlaygrounds() {
    document.querySelectorAll("[data-playground]").forEach(function (root) {
      buildPlayground(root);
    });
  }

  function init() {
    initCopyButtons();
    initPlaygrounds();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
