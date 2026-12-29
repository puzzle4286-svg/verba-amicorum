import { encryptLetter } from "/crypto.js";

const $ = (id) => document.getElementById(id);
const show = (id) => {
  for (const s of ["loading", "landing", "form", "full", "sent", "missing"]) $(s).hidden = s !== id;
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

async function main() {
  if (!mailboxId) return show("landing");

  if (!globalThis.crypto?.subtle) return fail("This browser can't encrypt letters. Try a recent one.");

  const res = await fetch(`/api/m/${mailboxId}`);
  if (res.status === 404) return show("missing");
  if (!res.ok) return fail("Something went wrong. Try again later.");
  const info = await res.json();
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
    $("error").hidden = true;
    try {
      const body = await encryptLetter(info.publicKey, message, $("name").value);
      const r = await fetch(`/api/m/${mailboxId}/letters`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(body),
      });
      if (r.status === 409) return showFull((await r.json()).resetsAt);
      if (!r.ok) throw new Error("send failed");
      show("sent");
    } catch (err) {
      console.error(err);
      fail("Could not send the letter. Try again.", true);
    } finally {
      $("send").disabled = false;
    }
  });
}

function fail(text, keepForm = false) {
  if (!keepForm) show("form");
  $("error").textContent = text;
  $("error").hidden = false;
}

main().catch((e) => {
  console.error(e);
  fail("Something went wrong. Try again later.");
});
