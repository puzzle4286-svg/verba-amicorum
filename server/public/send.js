import { encryptLetter } from "/crypto.js";

const $ = (id) => document.getElementById(id);
const SECTIONS = ["loading", "landing", "form", "full", "paused", "sent", "missing"];
const show = (id) => {
  for (const s of SECTIONS) $(s).hidden = s !== id;
};

/** Codes are typed by people: ignore case, dashes and spaces. */
const normalizeCode = (s) => s.toLowerCase().replace(/[^a-z0-9]/g, "");

const mailboxId = /^\/m\/([a-z0-9]{6,32})\/?$/.exec(location.pathname)?.[1];

function setError(text) {
  $("error").textContent = text ?? "";
  $("error").hidden = !text;
}

function showFull(info, resetsAt = info?.resetsAt) {
  $("fullMax").textContent = info?.capacity ?? 7;
  if (resetsAt) {
    $("resets").textContent = "on " + new Date(resetsAt).toLocaleDateString(undefined, {
      weekday: "long",
      month: "short",
      day: "numeric",
    });
  }
  show("full");
}

function setMeter(count, capacity) {
  $("countNow").textContent = count;
  $("countMax").textContent = capacity;
  $("barFill").style.width = `${Math.min(100, (count / capacity) * 100)}%`;
}

// ---- Home: enter a code ----------------------------------------------------
function landing() {
  show("landing");
  $("codeForm").addEventListener("submit", (e) => {
    e.preventDefault();
    const code = normalizeCode($("code").value);
    if (code.length < 6) {
      $("codeError").textContent = "That code looks too short.";
      $("codeError").hidden = false;
      return;
    }
    location.assign(`/m/${code}`);
  });
}

// ---- Human check (Cloudflare Turnstile) -------------------------------------
function loadTurnstile() {
  return new Promise((resolve, reject) => {
    if (globalThis.turnstile) return resolve(globalThis.turnstile);
    const s = document.createElement("script");
    s.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
    s.async = true;
    s.onload = () => resolve(globalThis.turnstile);
    s.onerror = () => reject(new Error("turnstile failed to load"));
    document.head.append(s);
  });
}

async function main() {
  if (!mailboxId) return landing();
  if (!globalThis.crypto?.subtle) {
    show("form");
    return setError("This browser can't encrypt letters. Try a recent one.");
  }

  const res = await fetch(`/api/m/${mailboxId}`);
  if (res.status === 404) return show("missing");
  if (res.status === 429) {
    show("missing");
    return;
  }
  if (!res.ok) throw new Error("info failed");
  const info = await res.json();
  if (info.paused) return show("paused");
  if (info.full) return showFull(info);

  setMeter(info.count, info.capacity);
  show("form");
  for (const [input, counter] of [["message", "messageCount"], ["name", "nameCount"]]) {
    const el = $(input);
    const update = () => ($(counter).textContent = [...el.value].length);
    el.addEventListener("input", update);
    update();
  }

  // The send button stays off until the human check passes.
  let token = null;
  let widget = null;
  const refresh = () => ($("send").disabled = !token);
  try {
    const turnstile = await loadTurnstile();
    widget = turnstile.render("#captcha", {
      sitekey: info.turnstileSiteKey,
      callback: (t) => {
        token = t;
        refresh();
      },
      "expired-callback": () => {
        token = null;
        refresh();
      },
      "error-callback": () => {
        token = null;
        refresh();
        setError("The human check didn't load. Reload the page.");
      },
    });
  } catch {
    setError("The human check didn't load. Check your connection and reload.");
  }

  $("form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const message = $("message").value.trim();
    if (!message || !token) return;
    $("send").disabled = true;
    $("working").hidden = false;
    setError();
    try {
      const body = { ...(await encryptLetter(info.publicKey, message, $("name").value)), captcha: token };
      const r = await fetch(`/api/m/${mailboxId}/letters`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(body),
      });
      if (r.ok) {
        const left = info.capacity - info.count - 1;
        $("sentLeft").textContent =
          left > 0 ? `This mailbox can take ${left} more ${left === 1 ? "letter" : "letters"} this week.` : "That was the last letter it takes this week.";
        return show("sent");
      }
      throw Object.assign(new Error("send failed"), { body: await r.json().catch(() => ({})) });
    } catch (err) {
      const code = err.body?.error;
      if (code === "mailbox_full") return showFull(info, err.body?.resetsAt);
      if (code === "mailbox_paused") return show("paused");
      if (code === "rate_limited") setError("You've sent a lot of letters in the last hour. Try again later.");
      else if (code === "bad_captcha") setError("The human check failed. Try again.");
      else {
        console.error(err);
        setError("Could not send the letter. Try again.");
      }
      // A token works once: get a fresh one.
      token = null;
      globalThis.turnstile?.reset(widget);
    } finally {
      $("working").hidden = true;
      refresh();
    }
  });
}

main().catch((e) => {
  console.error(e);
  show("form");
  setError("Something went wrong. Try again later.");
});
