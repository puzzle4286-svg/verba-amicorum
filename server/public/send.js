import { encryptLetter } from "/crypto.js";
import { getProof } from "/pow.js";

const $ = (id) => document.getElementById(id);
const SECTIONS = ["loading", "landing", "form", "full", "paused", "sent", "missing"];
const show = (id) => {
  for (const s of SECTIONS) $(s).hidden = s !== id;
};

const mailboxId = /^\/m\/([a-z0-9]{6,32})\/?$/.exec(location.pathname)?.[1];

function showFull(resetsAt) {
  if (resetsAt) {
    $("resets").textContent = "on " + new Date(resetsAt).toLocaleDateString(undefined, {
      weekday: "long",
      month: "short",
      day: "numeric",
    });
  }
  show("full");
}

function setError(text) {
  $("error").textContent = text ?? "";
  $("error").hidden = !text;
}

async function main() {
  if (!mailboxId) return show("landing");
  if (!globalThis.crypto?.subtle) {
    show("form");
    return setError("This browser can't encrypt letters. Try a recent one.");
  }

  const res = await fetch(`/api/m/${mailboxId}`);
  if (res.status === 404) return show("missing");
  if (!res.ok) throw new Error("info failed");
  const info = await res.json();
  if (info.paused) return show("paused");
  if (info.full) return showFull(info.resetsAt);

  show("form");
  for (const [input, counter] of [["message", "messageCount"], ["name", "nameCount"]]) {
    const el = $(input);
    const update = () => ($(counter).textContent = [...el.value].length);
    el.addEventListener("input", update);
    update();
  }

  $("form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const message = $("message").value.trim();
    if (!message) return;
    $("send").disabled = true;
    $("working").hidden = false;
    setError();
    try {
      const pow = await getProof("", mailboxId);
      const body = { ...(await encryptLetter(info.publicKey, message, $("name").value)), pow };
      const r = await fetch(`/api/m/${mailboxId}/letters`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(body),
      });
      if (r.ok) return show("sent");
      throw Object.assign(new Error("send failed"), { status: r.status, body: await r.json().catch(() => ({})) });
    } catch (err) {
      const code = err.body?.error ?? err.code;
      if (code === "mailbox_full") return showFull(err.body?.resetsAt);
      if (code === "mailbox_paused") return show("paused");
      if (code === "rate_limited") setError("You've sent a few letters already. Try again tomorrow.");
      else if (code === "bad_pow") setError("That took too long. Press send again.");
      else {
        console.error(err);
        setError("Could not send the letter. Try again.");
      }
    } finally {
      $("send").disabled = false;
      $("working").hidden = true;
    }
  });
}

main().catch((e) => {
  console.error(e);
  show("form");
  setError("Something went wrong. Try again later.");
});
